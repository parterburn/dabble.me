# frozen_string_literal: true

module StripeLifetime
  # Lifetime payments whose money goes back: a full refund or a chargeback ends the Lifetime it
  # bought, and a dispute that's won gives it back.
  module Returns
    # Disputes that leave the money with us: won ones, and inquiries that aren't chargebacks (yet).
    HARMLESS_DISPUTES = %w[won warning_needs_response warning_under_review warning_closed].freeze

    module_function

    # Where a paid session's money is now: :kept, :partly_refunded or :returned (refunded in full,
    # or held or taken back by a dispute). Raises Stripe::StripeError when Stripe can't be asked.
    def payment_state(session)
      # Nothing was charged (say, a 100% off coupon), so there's nothing to give back.
      return :kept if session.payment_intent.blank?

      charge = Stripe::PaymentIntent.retrieve({ id: StripeLifetime.stripe_id(session.payment_intent), expand: ["latest_charge"] }).latest_charge
      return :returned if charge.refunded || lost_to_dispute?(charge)

      charge.amount_refunded.to_i.positive? ? :partly_refunded : :kept
    end

    # A charge stays "disputed" after the dispute is won, so the disputes themselves are checked.
    def lost_to_dispute?(charge)
      charge.disputed && Stripe::Dispute.list(charge: charge.id).data.any? { |d| HARMLESS_DISPUTES.exclude?(d.status) }
    end

    # Whether a paid session may (still) grant Lifetime. A kept payment always may. A partial
    # refund may grant when this purchase was never recorded, or when a dispute that ended
    # Lifetime was then won (the ledger row is marked returned). After Lifetime was granted, a
    # partial refund does not put it back if the plan was later changed by hand.
    def grantable?(session)
      case payment_state(session)
      when :kept then true
      when :partly_refunded
        payment = Ledger.find(session)
        payment.nil? || Ledger.noted?(payment)
      else
        false
      end
    end

    # A refund or dispute webhook for any payment on the Stripe account. For a Lifetime payment,
    # brings the account in line with where the money is now (asked of Stripe, not read from the
    # event, so late or repeated events do no harm): Lifetime ends once the money is gone, stays
    # after a partial refund, and comes back when the dispute that ended it is won. Any other
    # payment goes to StripeSubscriptionReturns.
    def payment_changed!(payment_intent)
      session = lifetime_session(payment_intent)
      return StripeSubscriptionReturns.payment_changed!(payment_intent) unless session

      user = User.find_by(id: session.client_reference_id.to_s)
      return reconcile!(user, session) if user

      # A deleted account has only its Payment left to correct.
      Ledger.mark_returned(nil, session) if payment_state(session) == :returned
    end

    # The paid Lifetime Checkout Session a payment came from, or nil for any other payment.
    def lifetime_session(payment_intent)
      return nil if payment_intent.blank?

      Stripe::Checkout::Session.list(payment_intent: StripeLifetime.stripe_id(payment_intent), limit: 1).data
                               .find { |session| StripeLifetime.paid_lifetime_session?(session) }
    end

    # Stripe is asked inside the lock (see StripeLifetime.settle); if it can't be, this raises and
    # the webhook is redelivered.
    def reconcile!(user, session)
      returned, revoked = user.with_lock do
        payment_state(session) == :returned ? [true, revoke(user, session)] : [false, false]
      end
      UserMailer.downgraded(user, lifetime: true).deliver_later if revoked && user.is_free?
      # A dispute that was won puts Lifetime back. A partial refund before the checkout was
      # fulfilled still grants it: most of the money is ours, and nothing else will retry.
      StripeLifetime.fulfill!(session) if !returned && (Ledger.returned?(session) || Ledger.find(session).nil?)
    end

    # Takes back the Lifetime a returned payment bought; returns whether it did. The account goes
    # to whatever else it still has (an App Store purchase, a Stripe subscription Lifetime had set
    # to end, a gift), else Free. Its Payment drops to $0, so it counts neither as revenue
    # nor, in UserDowngradeExpiredWorker, as a recent payment for that older subscription. Call
    # inside the account's lock.
    def revoke(user, session)
      Ledger.mark_returned(user, session)
      # Not when it was paid for twice and only one payment went back.
      return false if user.plan != PLAN || Ledger.paid?(user)

      user.plan = plan_without_lifetime(user)
      user.save!(validate: false)
    end

    def plan_without_lifetime(user)
      AppStore::Entitlement.active_subscription(user)&.plan_name || WebSubscription.paid_plan(user) ||
        AppStore::Entitlement.unexpired_gift_plan(user) || "Free"
    end
  end
end
