# frozen_string_literal: true

module AppStore
  # Turns an account's Apple subscriptions into its plan ("PRO Monthly Apple" / "PRO Yearly
  # Apple", or "PRO Forever Apple" for Lifetime). It only ever takes away PRO that Apple gave:
  # an account that's PRO through Stripe,
  # Gumroad, PayPal or Forever keeps its plan whatever Apple says, and a Free account whose
  # Apple subscription is active becomes PRO. So does a Stripe plan whose Stripe subscription
  # has already ended but that the expiry check (UserDowngradeExpiredWorker) hasn't caught up
  # with yet: Stripe is asked. Gumroad and PayPal can't be, so those wait for the expiry check.
  #
  # Lifetime bought in the app wins over any subscription plan, web or Apple: the plan becomes
  # "PRO Forever Apple" at once, and a Stripe subscription is set to end with its paid period
  # (EndStripeSubscriptionsJob). An account that already has Lifetime (bought on the web,
  # or set by hand) keeps it. An App Store subscription can't be cancelled from here: the app
  # asks the person to (status_json's apple_subscription_to_cancel).
  module Entitlement
    APPLE_PLAN = /apple/i

    module_function

    def apple_plan?(user)
      user.plan.to_s.match?(APPLE_PLAN)
    end

    # The purchase that gives PRO now: Lifetime over yearly over monthly.
    def active_subscription(user)
      user.apple_subscriptions.select(&:entitles_pro?).max_by { |s| [rank(s), s.expires_at || Time.at(0)] }
    end

    def rank(subscription)
      return 2 if subscription.lifetime?

      subscription.yearly? ? 1 : 0
    end

    # A still-renewing App Store subscription on an account that has Lifetime: it keeps
    # charging until the person cancels it in iOS Settings.
    def subscription_to_cancel(user)
      return nil unless user.lifetime_pro?

      user.apple_subscriptions.select { |s| s.entitles_pro? && s.renewing? }.max_by { |s| s.expires_at || Time.at(0) }
    end

    def sync!(user)
      return unless user

      # Asked before the lock: Stripe is a network call.
      lapsed = !apple_plan?(user) && user.is_pro? && active_subscription(user) && lapsed_stripe_plan?(user)
      fallback = refunded_lifetime_fallback(user)
      change = nil
      user.with_lock do
        change = next_plan(user, active_subscription(user), lapsed: lapsed, fallback: fallback)
        set_plan(user, change[:plan]) if change
      end
      # Whenever Apple Lifetime holds, not only when it first took over: a cancellation that
      # couldn't be queued then is queued again by the next purchase report, notification or
      # nightly check. (The job leaves subscriptions already set to end alone.)
      StripeLifetime.end_subscriptions_later(user) if apple_plan?(user) && active_subscription(user)&.lifetime?
      return unless change

      # As a Stripe upgrade does: the email days a Free plan cut come back, and a thank-you.
      user.send_upgrade_email! if change[:upgraded]
      # After a gift or trial the email days are the person's own (maybe paused): only thanks.
      UserMailer.thanks_for_paying(user).deliver_later if change[:replaced]
      UserMailer.downgraded(user).deliver_later if change[:plan] == "Free"
    end

    # The plan the account should move to ({plan:, upgraded:, replaced:}), or nil to
    # leave it. Call inside the account's lock.
    def next_plan(user, active, lapsed:, fallback:)
      # Lifetime from the web, a lifetime gift (or set by hand) stays, whatever Apple says.
      return nil if user.lifetime_pro? && !apple_plan?(user)
      return { plan: fallback || "Free" } if active.nil? && apple_plan?(user)
      return nil unless active

      # Apple Lifetime replaces whatever subscription plan there was, web or Apple. A gift or
      # trial (complimentary_pro?) is nobody's subscription, so any purchase replaces it.
      takes_over = active.lifetime? || apple_plan?(user) || user.is_free? || user.complimentary_pro? ||
                   (lapsed && user.plan_type_unlinked == "Stripe")
      { plan: active.plan_name, upgraded: user.is_free?, replaced: user.complimentary_pro? } if takes_over
    end

    # Apple Lifetime refunded: a Stripe subscription it took over may still be paid for, and
    # then that plan comes back rather than Free. When Stripe can't be asked, nothing changes and
    # a TransientError is raised: the App Store notification is redelivered and the refresh job
    # retried, because once the plan is Free nothing would look for that subscription again.
    def refunded_lifetime_fallback(user)
      return nil unless apple_plan?(user) && user.lifetime_pro? && active_subscription(user).nil?

      WebSubscription.paid_plan(user) || unexpired_gift_plan(user)
    rescue Stripe::StripeError => e
      Sentry.capture_exception(e, level: :warning, extra: { user_id: user.id, context: "AppStore::Entitlement.refunded_lifetime_fallback" })
      raise TransientError, "Stripe couldn't be asked for a subscription to fall back to (#{e.class})"
    end

    # A gifted year that Lifetime replaced and that hasn't run out: it comes back.
    def unexpired_gift_plan(user)
      expires_at = user.gift_redemption&.expires_at
      Gift::PLAN if expires_at && expires_at > Time.current
    end

    # A Stripe plan with a Stripe customer but no active or trialing Stripe subscription. Not
    # when Stripe can't be asked: the web plan stays, and the expiry check still applies.
    def lapsed_stripe_plan?(user)
      return false unless user.plan_type_unlinked == "Stripe" && user.stripe_id.present?
      return false if user.lifetime_pro?

      user.has_active_stripe_subscription? == false
    rescue Stripe::StripeError => e
      Sentry.capture_exception(e, extra: { user_id: user.id, context: "AppStore::Entitlement.lapsed_stripe_plan?" })
      false
    end

    # Saved without validations: an account with, say, a legacy email that no longer passes
    # them must still get what it paid for. Callbacks still run (a downgrade revokes MCP tokens
    # and cuts the email days, as for Stripe).
    def set_plan(user, plan)
      return if user.plan == plan

      user.plan = plan
      user.save!(validate: false)
    end
  end
end
