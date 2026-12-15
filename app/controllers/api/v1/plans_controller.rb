# frozen_string_literal: true

module Api
  module V1
    # GET /api/v1/plan: the app's Plan page. What /api/v1/me says about the plan, and when a
    # plan bought on dabble.me renews (WebSubscription). Kept out of /me, which the app loads
    # at every launch, because it may ask Stripe.
    class PlansController < BaseController
      def show
        web = AppleSubscriptionsController.pro_source(current_user) == 'web' &&
              (complimentary(current_user) || WebSubscription.for(current_user))
        render json: AppleSubscriptionsController.status_json(current_user).merge(
          web_subscription: web.presence && {
            provider: web[:provider],
            expires_at: web[:expires_at].iso8601,
            will_renew: web[:will_renew]
          }
        )
      end

      private

      # A gift or trial (Gift, ProTrial) ends on its date and doesn't renew: the Plan page
      # shows "Ends <date>".
      def complimentary(user)
        ends_at = user.trial_pro? ? user.pro_trial_ends_at : user.gift_expires_at
        return unless ends_at

        { provider: user.trial_pro? ? "Trial" : "Gift", expires_at: ends_at, will_renew: false }
      end
    end
  end
end
