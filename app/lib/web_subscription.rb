# frozen_string_literal: true

# When a PRO plan bought on dabble.me renews, or ends, for the app's Plan page
# (GET /api/v1/plan). Only Stripe knows, so only Stripe plans have one: Gumroad and PayPal bill
# on their own, and Lifetime (PRO Forever) doesn't renew. Stripe's answer is cached for CACHE_FOR; a
# change made in Stripe's billing portal shows up once it runs out.
module WebSubscription
  CACHE_FOR = 6.hours
  # No subscription found, or Stripe couldn't be asked: not asked again on every visit.
  MISS_CACHE_FOR = 10.minutes

  module_function

  # { provider: "Stripe", expires_at:, will_renew: } or nil.
  def for(user)
    return nil unless user.is_pro? && user.plan_type_unlinked == "Stripe" && user.stripe_id.present?
    # Lifetime doesn't renew or end; a subscription it replaced may still be winding down.
    return nil if user.lifetime_pro?

    key = ["web_subscription", user.id, user.stripe_id, user.plan]
    cached = Rails.cache.read(key)
    return cached.presence if cached

    found = from_stripe(user.stripe_id)
    Rails.cache.write(key, found || {}, expires_in: found ? CACHE_FOR : MISS_CACHE_FOR)
    found
  end

  def from_stripe(customer_id)
    subscription = Stripe::Subscription.list(customer: customer_id, limit: 10).data
                                       .select { |s| %w[active trialing past_due].include?(s.status) }
                                       .max_by { |s| period_end(s).to_i }
    ends = subscription && period_end(subscription)
    return nil unless ends

    # Cancelled in the billing portal: it runs to the end of the period, then stops.
    will_renew = !subscription.cancel_at_period_end && subscription.cancel_at.blank?
    { provider: "Stripe", expires_at: Time.at(subscription.cancel_at || ends).utc, will_renew: will_renew }
  rescue Stripe::StripeError => e
    Sentry.capture_exception(e, level: :warning, extra: { stripe_customer: customer_id })
    nil
  end

  # "month" or "year": the subscription's billing interval (on its first item's price, or the
  # older plan alias).
  def interval(subscription)
    item = subscription.try(:items)&.data&.first
    return nil unless item

    item.try(:price).try(:recurring).try(:interval) || item.try(:plan).try(:interval)
  end

  # Newer Stripe API versions keep the period on the subscription's items.
  def period_end(subscription)
    item = subscription.respond_to?(:items) && subscription.items&.data&.first
    (item.respond_to?(:current_period_end) && item.current_period_end) ||
      (subscription.respond_to?(:current_period_end) && subscription.current_period_end) || nil
  end

  # When Apple Lifetime is refunded on an account whose Stripe subscription it had taken over
  # (set to end with its paid period): that subscription's plan, while it's still paid for.
  # Nil when there's none, or Stripe can't be asked.
  def paid_plan(user)
    return nil if user.stripe_id.blank?

    subscription = Stripe::Subscription.list(customer: user.stripe_id, limit: 20).data
                                       .find { |s| %w[active trialing].include?(s.status) }
    return nil unless subscription

    interval(subscription) == "month" ? "PRO Monthly PayHere" : "PRO Yearly PayHere"
  rescue Stripe::StripeError => e
    Sentry.capture_exception(e, extra: { user_id: user.id, context: "WebSubscription.paid_plan" })
    nil
  end
end
