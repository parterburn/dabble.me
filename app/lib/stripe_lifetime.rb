# frozen_string_literal: true

# Dabble Me PRO Lifetime bought on dabble.me: one Stripe Checkout payment (mode "payment") for
# the price in STRIPE_LIFETIME_PRICE. That price is made in Stripe as a one-time price, tax
# behavior inclusive, like the subscriptions, so Stripe Tax takes Colorado's tax out of it.
#
# The success page and the checkout.session.completed webhook both call fulfill!, whichever
# comes first; the Payment is keyed by the session's invoice, so it's recorded once. The plan
# becomes "PRO Forever PayHere": "Forever" keeps it out of every expiry check and Stripe's
# subscription webhooks, and "PayHere" is how the rest of the app knows it's a Stripe customer
# (receipts in the billing portal).
#
# A Stripe subscription the account still has is set to end with its paid period (no refund,
# no further charge). An App Store subscription can't be cancelled from here: the success page
# and the app's Plan page ask the person to cancel it in iOS Settings.
#
# A Checkout Session stays "complete" and "paid" after its money goes back, so fulfill! also asks
# Stripe about the charge, and never grants Lifetime for one that was refunded or lost to a
# dispute. StripeLifetime::Returns does that check and handles the refund and dispute webhooks.
module StripeLifetime
  PLAN = "PRO Forever PayHere"
  METADATA_PLAN = "lifetime"

  module_function

  def price_id
    ENV["STRIPE_LIFETIME_PRICE"].to_s.strip.presence
  end

  # Sold on the web once the price is set and Stripe can say what it is.
  def available?
    display_price.present?
  end

  # "$99", "$149.50": the Stripe price's amount, so the pages follow whatever the price is set
  # to in Stripe. Cached for an hour; nil when unset or when Stripe can't be asked. A failure is
  # cached for a minute, so the homepage doesn't wait on Stripe for every visitor during an outage.
  def display_price
    return nil unless price_id

    cents = Rails.cache.fetch(["stripe_lifetime_price", price_id], expires_in: 1.hour) do |_key, options|
      Stripe::Price.retrieve(price_id, api_key: ENV.fetch("STRIPE_API_KEY", nil)).unit_amount
    rescue Stripe::StripeError => e
      Sentry.capture_exception(e, level: :warning, extra: { context: "StripeLifetime.display_price" })
      options.expires_in = 1.minute
      0
    end
    return nil unless cents.to_i.positive?

    dollars = cents.to_i / 100.0
    (cents.to_i % 100).zero? ? "$#{dollars.to_i}" : format("$%.2f", dollars)
  end

  # Stripe Checkout Session params for a one-time Lifetime payment.
  def checkout_params(user, base_url:, cancel_url:)
    params = {
      line_items: [{ price: price_id, quantity: 1 }],
      mode: "payment",
      client_reference_id: user.id,
      metadata: { dabble_id: user.id, dabble_plan: METADATA_PLAN },
      payment_intent_data: { metadata: { dabble_id: user.id, dabble_plan: METADATA_PLAN } },
      # A receipt with the tax on it, kept in the billing portal.
      invoice_creation: { enabled: true, invoice_data: { metadata: { dabble_id: user.id, dabble_plan: METADATA_PLAN } } },
      # Stripe Tax, as for the subscriptions (tax-inclusive price, so the total stays the same).
      automatic_tax: { enabled: true },
      billing_address_collection: "auto",
      success_url: "#{base_url}/success?session_id={CHECKOUT_SESSION_ID}",
      cancel_url: cancel_url
    }
    if user.stripe_id.present?
      params.merge(customer: user.stripe_id, customer_update: { address: "auto" })
    else
      # A payment-mode session only makes a Customer when asked to.
      params.merge(customer_email: user.email, customer_creation: "always")
    end
  end

  def lifetime_session?(session)
    session.respond_to?(:mode) && session.mode == "payment" &&
      session.respond_to?(:metadata) && session.metadata.respond_to?(:[]) &&
      session.metadata["dabble_plan"].to_s == METADATA_PLAN
  end

  # Grants Lifetime for a paid Lifetime Checkout Session. Returns the account, or nil when the
  # session isn't a paid Lifetime purchase or names no account. An account whose payment was
  # refunded in full or lost to a dispute is returned as it is: nothing is granted, so opening
  # an old success link again doesn't bring Lifetime back. A partial refund still grants when
  # this purchase was never recorded.
  def fulfill!(session)
    return nil unless paid_lifetime_session?(session)

    user = User.find_by(id: session.client_reference_id.to_s)
    return nil unless user

    was_free, bought_twice = settle(user, session)
    UserMailer.lifetime_bought_twice(user).deliver_later if bought_twice
    # Every paid Lifetime session (the success page, each webhook delivery) queues this, before
    # anything else can fail: a redelivery finishes what an earlier attempt didn't.
    end_subscriptions_later(user)
    return user if was_free.nil?

    # From Free, the email days a Free plan cut come back too; a subscriber's stay as they are.
    was_free ? user.send_upgrade_email! : UserMailer.thanks_for_paying(user).deliver_later
    user
  end

  # Records the payment and grants Lifetime unless the account already has it from the web.
  # Returns [was_free (nil when nothing was granted), whether Apple Lifetime was replaced].
  # Stripe is asked inside the lock, as in Returns.payment_changed!, so a refund handled while
  # this waited isn't overwritten with an older answer. If Stripe can't be asked this raises, and
  # the webhook is redelivered.
  def settle(user, session)
    user.with_lock do
      next [nil, false] unless Returns.grantable?(session)

      Ledger.record(user, session)
      # Lifetime bought in the app as well (say, with this checkout left open): the web purchase
      # takes over, since Apple can refund or revoke its own and that would end PRO.
      bought_twice = AppStore::Entitlement.apple_plan?(user) && user.lifetime_pro?
      next [nil, false] if user.lifetime_pro? && !bought_twice

      [grant(user, session), bought_twice]
    end
  end

  def end_subscriptions_later(user)
    EndStripeSubscriptionsJob.perform_later(user.id) if user.stripe_id.present? && user.lifetime_pro?
  end

  def paid_lifetime_session?(session)
    lifetime_session?(session) && session.status == "complete" && session.payment_status == "paid"
  end

  # Returns whether the account was Free. Call inside the account's lock.
  def grant(user, session)
    was_free = user.is_free?
    # Keep a customer the account already has (one this checkout didn't use: say, a subscription
    # checkout opened alongside and paid first), so its subscriptions are the ones ended.
    user.stripe_id = session.customer if user.stripe_id.blank? && session.customer.present?
    user.plan = PLAN
    # As AppStore::Entitlement.set_plan: an account with a legacy email that no longer
    # validates still gets what it paid for.
    user.save!(validate: false)
    was_free
  end

  # The ID of a Stripe reference, expanded or not.
  def stripe_id(reference)
    (reference.respond_to?(:id) ? reference.id : reference).to_s
  end

  # Ends the account's Stripe subscriptions now that it has Lifetime: a paid-up one at the end of
  # its period (no refund, no further charge), one that's behind on payment at once (so Stripe
  # stops retrying the charge). Lifetime bought on the web or in the app; run by
  # EndStripeSubscriptionsJob, which retries when Stripe fails (this raises).
  def end_subscriptions!(user)
    return if user.stripe_id.blank?

    Stripe::Subscription.list(customer: user.stripe_id, limit: 20).data.each do |subscription|
      case subscription.status
      when "active", "trialing"
        next if subscription.cancel_at_period_end

        Stripe::Subscription.update(subscription.id, cancel_at_period_end: true,
                                                     metadata: { ended_for: METADATA_PLAN })
      when "past_due", "unpaid", "incomplete"
        Stripe::Subscription.cancel(subscription.id)
      end
    end
  end
end
