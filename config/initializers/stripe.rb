Stripe.api_key = ENV["STRIPE_API_KEY"]
StripeEvent.signing_secret = ENV["STRIPE_SIGNING_SECRET"]

# Each event subscribed to below must also be turned on for the endpoint (/stripe_events) in
# Stripe: Developers > Webhooks. Stripe sends only the events selected there.
StripeEvent.configure do |events|
  events.subscribe "checkout.session.completed" do |event|
    session = event.data.object
    if session.client_reference_id.present?
      user = User.where(id: session.client_reference_id).first
      if user.present? && !StripeLifetime.lifetime_session?(session)
        # Under the account lock, like Lifetime's fulfillment, so the Lifetime check below sees
        # a Lifetime purchase that committed while this webhook ran.
        user.with_lock { user.update(stripe_id: session.customer) }
        # A subscription checkout left open and finished after buying Lifetime: end it too.
        StripeLifetime.end_subscriptions_later(user)
      end
    end
    # Lifetime: the plan and the payment (also done by the success page; whichever is first).
    StripeLifetime.fulfill!(session)
  end

  # Lifetime paid by a method that clears after checkout.
  events.subscribe "checkout.session.async_payment_succeeded" do |event|
    StripeLifetime.fulfill!(event.data.object)
  end

  # Lifetime ends when its payment is refunded in full or disputed, and comes back if the dispute
  # is won. (An inquiry sends dispute.created but takes no money; funds_withdrawn follows if it
  # turns into a chargeback.) A subscription's payment goes on to StripeSubscriptionReturns.
  %w[charge.refunded charge.dispute.created charge.dispute.funds_withdrawn charge.dispute.closed].each do |type|
    events.subscribe(type) { |event| StripeLifetime::Returns.payment_changed!(event.data.object.payment_intent) }
  end

  events.subscribe "invoice.payment_succeeded" do |event|
    invoice = event.data.object
    stripe_customer_id = invoice.customer
    line_item = event.data.object.lines.data.first
    # A one-time invoice (Lifetime's receipt) has no plan: StripeLifetime records that payment.
    next if line_item.nil? || line_item.try(:plan).nil?

    paid = invoice.amount_paid.to_f / 100
    frequency = line_item.plan.interval == "month" ? "Monthly" : "Yearly"

    if stripe_customer_id.present?
      user = User.where(stripe_id: stripe_customer_id).first
      unless user
        user_id = line_item.metadata.dabble_id # look up user by dabble_id passed in during payment
        user ||= User.where(id: user_id).first
      end
      user ||= User.where(email: invoice.customer_email.downcase).first

      if user
        # Idempotent per invoice — same-day proration + subscription update are separate invoices.
        begin
          payment = user.payments.find_or_initialize_by(stripe_invoice_id: invoice.id)
          if payment.new_record?
            payment.assign_attributes(
              comments: "Stripe #{frequency} from #{invoice.customer_email}",
              date: Time.now.strftime('%Y-%m-%d').to_s,
              amount: paid
            )
            payment.save!
          end
        rescue ActiveRecord::RecordNotUnique
          # Concurrent duplicate webhook delivery
        end

        # A subscription invoice on a Lifetime account (one that renewed before it was ended)
        # is recorded, but Lifetime stays.
        # Checked under the account's lock (as Lifetime is granted), so a Lifetime purchase
        # committed meanwhile is seen.
        user.with_lock { user.update(plan: "PRO #{frequency} PayHere") unless user.lifetime_pro? }

        previous_plan = user.plan_previous_change&.first
        FailedPayment.paid!(user, invoice)
        # From Free, or from a gift or trial (Gift, ProTrial) that nobody paid for. Only Free
        # cut the email days; after a gift or trial the schedule is the person's own (possibly
        # paused), so it stays as it is.
        if previous_plan == "Free" || previous_plan.to_s.match?(/gift|trial/i)
          begin # upgrade happened, set frequency back + send thanks
            user.update(frequency: user.previous_frequency) if previous_plan == "Free" && user.previous_frequency.any?
            UserMailer.thanks_for_paying(user).deliver_later
          rescue StandardError => e
            Sentry.set_user(id: user.id, email: user.email)
            Sentry.set_tags(plan: user.plan)
            Sentry.capture_exception(e)
          end
        end
      else
        UserMailer.no_user_here(invoice).deliver_later
      end
    end
  end

  events.subscribe "invoice.payment_failed" do |event|
    invoice = event.data.object
    stripe_customer_id = invoice.customer
    user = User.where(stripe_id: stripe_customer_id).first
    if user.present?
      Sentry.set_user(id: user.id, email: user.email)
      Sentry.set_tags(plan: user.plan)
      # Emails them, and puts a notice on the site and in the daily email.
      FailedPayment.record!(user, invoice)
    end
    Sentry.capture_message("Failed payment", level: :info, extra: { invoice: invoice })
  end

  # Update user.plan to match the current Stripe subscription's billing
  # interval. Fires on any subscription mutation — plan swap, trial end,
  # status change, cancel toggled, etc. — so we don't try to diff
  # `previous_attributes` (Stripe only delta-encodes what changed at the
  # root, and plan swaps rarely surface the old interval there). Instead
  # we read the current interval and set user.plan to match. Idempotent.
  events.subscribe "customer.subscription.updated" do |event|
    begin
      subscription = event.data.object
      stripe_customer_id = subscription.customer
      next if stripe_customer_id.blank?

      user = User.where(stripe_id: stripe_customer_id).first
      next unless user

      WebSubscription.forget(user) # its renewal date, or whether it renews, may have changed

      # Lifetime outlasts any subscription the customer still has (StripeLifetime.end_subscriptions).
      next if user.lifetime_pro?

      Sentry.set_user(id: user.id, email: user.email)
      Sentry.set_tags(plan: user.plan)

      if subscription.cancel_at_period_end
        # Only the transition is a new cancellation. Later subscription.updated
        # events (tax, invoices) still have cancel_at_period_end set. Stripe
        # includes the old value here only when that field changed. [] returns
        # nil when the key is absent, so a missing previous_attributes does not raise.
        previous = event.data["previous_attributes"]
        if previous && previous["cancel_at_period_end"] == false
          Sentry.capture_message(
            "Customer set subscription to cancel at period end",
            level: :info,
            extra: { total_payments: user.payments.sum(:amount).to_f, subscription: subscription }
          )
        end
        next
      end

      # Prefer the modern `items.data[0].price.recurring.interval` path (Stripe
      # API 2020-08-27+); fall back to the legacy `subscription.plan.interval`
      # alias for older API versions or back-compat objects.
      item = subscription.items&.data&.first
      interval = item&.price&.recurring&.interval ||
                 item&.plan&.interval ||
                 subscription.try(:plan)&.interval
      next if interval.blank?

      desired_plan =
        case interval.to_s.downcase
        when "year"  then "PRO Yearly PayHere"
        when "month" then "PRO Monthly PayHere"
        end

      # Under the lock, so a Lifetime purchase committed since the check above still wins.
      user.with_lock { user.update(plan: desired_plan) if desired_plan && user.plan != desired_plan && !user.lifetime_pro? }
    rescue StandardError => e
      Sentry.capture_exception(e, extra: { event_id: event.id, subscription_id: subscription&.id })
    end
  end

  # Alert of cancellations
  events.subscribe "customer.subscription.deleted" do |event|
    subscription = event.data.object
    stripe_customer_id = subscription.customer
    if stripe_customer_id.present?
      user = User.where(stripe_id: stripe_customer_id).first
      # Over, whatever the reason: there's nothing left to pay for.
      FailedPayment.ended!(user, subscription) if user.present?
      if user.present? && !user.has_active_stripe_subscription?
        if subscription.cancellation_details&.reason == "payment_failed"
          # Under the account's lock (as Lifetime is granted), so a Lifetime purchase committed
          # since this account was loaded is seen and kept.
          downgraded = user.with_lock { !user.lifetime_pro? && user.update(plan: "Free") }
          # An App Store subscription still paid for takes over (User#resume_apple_subscription).
          UserMailer.payment_failed_downgrade(user).deliver_now if downgraded && user.reload.is_free?
        end

        Sentry.set_user(id: user.id, email: user.email)
        Sentry.set_tags(plan: user.plan)
        Sentry.capture_message("Subscription deleted", level: :info, extra: { total_payments: user.payments.sum(:amount).to_f, subscription: subscription })
      end
    end
  end
end
