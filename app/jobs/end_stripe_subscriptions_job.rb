# frozen_string_literal: true

# Ends a Lifetime account's Stripe subscriptions (StripeLifetime.end_subscriptions!). A job of
# its own so a Stripe failure is retried (Sidekiq's retries) instead of leaving a subscriber
# billed after buying Lifetime. Safe to run any number of times: a subscription already set to
# end is left alone.
class EndStripeSubscriptionsJob < ActiveJob::Base
  queue_as :default

  def perform(user_id)
    user = User.find_by(id: user_id)
    return unless user&.lifetime_pro?

    StripeLifetime.end_subscriptions!(user)
  end
end
