# frozen_string_literal: true

# PRO subscription payments (monthly or yearly, bought on dabble.me) whose money goes back.
# StripeLifetime::Returns does the same for Lifetime.
#
# - Refunded in full: with a later payment that's still ours, nothing ends. Otherwise the
#   subscription that payment was for is cancelled and PRO ends.
# - Dispute lost: that subscription is cancelled either way, so it can't charge the same person
#   again. PRO ends too, unless another payment still covers today; then
#   UserDowngradeExpiredWorker ends it once that runs out.
#
# A partial refund, an open dispute and a won one change nothing. Where the money is now is asked
# of Stripe, not read from the event, so late or repeated events do no harm. Raises
# Stripe::StripeError when Stripe can't be asked, and the webhook is redelivered.
module StripeSubscriptionReturns
  module_function

  def payment_changed!(payment_intent)
    return if payment_intent.blank?

    invoice = invoice_for(StripeLifetime.stripe_id(payment_intent))
    subscription_id = invoice && subscription_id_of(invoice)
    return if subscription_id.blank?

    reason = returned_because(payment_intent)
    payment = reason && payment_for(invoice)
    return unless payment
    # A deleted account has only its Payment left to correct (DeleteUserJob cancelled its plan).
    return mark_returned(payment) unless payment.user

    settle!(payment.user, payment, subscription_id, reason)
  end

  # :refunded, :dispute_lost or nil.
  def returned_because(payment_intent)
    charge = Stripe::PaymentIntent.retrieve({ id: StripeLifetime.stripe_id(payment_intent), expand: ["latest_charge"] }).latest_charge
    return unless charge
    return :dispute_lost if charge.disputed && Stripe::Dispute.list(charge: charge.id).data.any? { |d| d.status == "lost" }

    :refunded if charge.refunded
  end

  def settle!(user, payment, subscription_id, reason)
    ended = user.with_lock do
      mark_returned(payment)
      next false if reason == :refunded && paid_since?(user, payment)

      cancel(subscription_id)
      end_pro(user)
    end
    # Not after a dispute: it offers PRO again.
    UserMailer.downgraded(user).deliver_later if ended && reason == :refunded && user.is_free?
  end

  # To $0, so it counts neither as revenue nor, in UserDowngradeExpiredWorker, as time paid for.
  def mark_returned(payment)
    return if StripeLifetime::Ledger.noted?(payment)

    payment.update!(amount: 0, comments: "#{payment.comments}#{StripeLifetime::Ledger::RETURNED_NOTE}")
  end

  def paid_since?(user, payment)
    user.payments.where("amount > 0")
        .exists?(["date > :date OR (date = :date AND id > :id)", { date: payment.date, id: payment.id }])
  end

  def cancel(subscription_id)
    return if %w[canceled incomplete_expired].include?(Stripe::Subscription.retrieve(subscription_id).status)

    Stripe::Subscription.cancel(subscription_id)
  end

  # Whether PRO ended. The account goes to whatever else it still has (an App Store purchase,
  # another Stripe subscription, a gift), else Free. Only a plan from a Stripe subscription ends
  # here: Lifetime, a gift and the rest have their own rules.
  def end_pro(user)
    return false unless user.is_pro? && user.plan_type_unlinked == "Stripe" && !user.lifetime_pro?
    return false if covered?(user)

    plan = StripeLifetime::Returns.plan_without_lifetime(user)
    return false if plan == user.plan

    user.plan = plan
    # A legacy email that no longer validates mustn't keep PRO on.
    user.save!(validate: false)
  end

  # Another payment that's still ours and whose month or year isn't over.
  def covered?(user)
    user.payments.where("amount > 0").where(apple_transaction_id: nil).any? do |payment|
      length = payment.comments.to_s.match?(/monthly/i) ? 1.month : 1.year
      payment.date.to_date + length > Date.current
    end
  end

  def invoice_for(payment_intent_id)
    paid = Stripe::InvoicePayment.list(payment: { type: "payment_intent", payment_intent: payment_intent_id }, limit: 1).data.first
    Stripe::Invoice.retrieve(StripeLifetime.stripe_id(paid.invoice)) if paid
  end

  # Nil for an invoice that isn't a subscription's, such as Lifetime's receipt.
  def subscription_id_of(invoice)
    StripeLifetime.stripe_id(invoice.parent.try(:subscription_details).try(:subscription)).presence
  end

  # Payments from before April 2026 don't say which invoice they were: the account's payment
  # recorded the day the invoice was paid (or the day after).
  def payment_for(invoice)
    Payment.find_by(stripe_invoice_id: invoice.id) || unlabeled_payment(invoice) || report_missing(invoice)
  end

  def unlabeled_payment(invoice)
    customer_id = StripeLifetime.stripe_id(invoice.customer)
    return if customer_id.blank?

    paid_on = Time.at(invoice.status_transitions&.paid_at || invoice.created).utc.to_date
    Payment.where(user: User.where(stripe_id: customer_id), stripe_invoice_id: nil, apple_transaction_id: nil)
           .order(:date).find_by(date: paid_on..(paid_on + 1.day))
  end

  def report_missing(invoice)
    Sentry.capture_message("Refunded or disputed payment isn't on record", level: :warning, extra: { invoice_id: invoice.id })
    nil
  end
end
