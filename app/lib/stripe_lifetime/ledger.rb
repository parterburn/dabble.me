# frozen_string_literal: true

module StripeLifetime
  # The Payment row of each Lifetime purchase, keyed by the Checkout Session's invoice.
  module Ledger
    COMMENT = "Stripe Lifetime from "
    # Ends the comment of a Payment whose money went back (its amount is then 0).
    RETURNED_NOTE = " (refunded or disputed)"

    module_function

    # Records the purchase, once. Only called while the money is ours, so a payment marked
    # returned (a dispute that was then won) gets its amount back.
    def record(user, session)
      payment = find_or_create(user, session)
      return unless noted?(payment)

      payment.update!(amount: dollars(session), comments: payment.comments.delete_suffix(RETURNED_NOTE))
    end

    # Drops the purchase's Payment to $0. One that was never recorded (disputed before the
    # checkout was fulfilled) is recorded that way, so winning the dispute still grants Lifetime.
    # A deleted account (user nil) gets no new row.
    def mark_returned(user, session)
      payment = user ? find_or_create(user, session) : find(session)
      return if payment.nil? || noted?(payment)

      payment.update!(amount: 0, comments: "#{payment.comments}#{RETURNED_NOTE}")
    end

    def find_or_create(user, session)
      Payment.create_or_find_by!(stripe_invoice_id: key(session)) do |p|
        p.user = user
        p.amount = dollars(session)
        p.date = Time.current
        p.comments = "#{COMMENT}#{session.customer_details&.email.presence || user.email}"
      end
    end

    def find(session)
      Payment.find_by(stripe_invoice_id: key(session))
    end

    def dollars(session)
      session.amount_total.to_i / 100.0
    end

    # Whether the account has a Lifetime payment whose money is still ours.
    def paid?(user)
      user.payments.where("amount > 0 AND comments LIKE ?", "#{COMMENT}%").exists?
    end

    # Whether the session's payment was marked returned.
    def returned?(session)
      noted?(find(session))
    end

    def noted?(payment)
      payment&.comments.to_s.end_with?(RETURNED_NOTE)
    end

    def key(session)
      StripeLifetime.stripe_id(session.invoice.presence || session.payment_intent.presence || session.id)
    end
  end
end
