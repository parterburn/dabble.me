# frozen_string_literal: true

module Api
  module V1
    # GET /api/v1/hashtags?days=365&limit=40 — hashtag counts for the Search tab's tags (PRO,
    # like search, which the app gates) and the vocabulary for on-device hashtag suggestions, which
    # free accounts use too. Counts only, never entry text. Search asks for order=last_used: every
    # tag in the journal, the one used last first, with its count.
    class HashtagsController < BaseController
      def index
        return render json: { hashtags: HashtagCounts.new(current_user, since: nil).last_used } if params[:order] == "last_used"

        days = params[:days].to_s.match?(/\A\d+\z/) ? params[:days].to_i.clamp(1, 3650) : 365
        since = OnThisDay.today_for(current_user) - days
        limit = params[:limit].to_s.match?(/\A\d+\z/) ? params[:limit].to_i.clamp(1, 200) : 40
        counts = HashtagCounts.new(current_user, since: since)
        # order=recent: most recently used first (the composer's hashtag bar); otherwise most used.
        render json: { hashtags: params[:order] == 'recent' ? counts.recent(limit) : counts.top(limit) }
      end
    end
  end
end
