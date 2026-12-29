# frozen_string_literal: true

module Api
  module V1
    # The Journal tab's Stats view (PRO). GET /api/v1/stats: everything it opens with.
    class StatsController < BaseController
      before_action :require_pro!

      def show
        render json: JournalStats.new(current_user).as_json
      end

      # GET /api/v1/stats/days?year=2024 — one calendar year, for looking back through Stats: the
      # days with an entry, the year's hashtags, and its words and entries with a photo (the totals
      # GET /api/v1/stats has for the whole journal).
      # { year: 2024, days: ["2024-01-03", ...], top_hashtags: [{ tag:, count: }],
      #   photos: { "2024-01-03" => url }, total_words: 18250, photo_entries: 31 }
      def days
        stats = JournalStats.new(current_user)
        year = params[:year].to_s.match?(/\A\d{4}\z/) ? params[:year].to_i : stats.today.year
        first = Date.new(year, 1, 1)
        render json: { year: year, days: stats.writing_days_in(year),
                       top_hashtags: HashtagCounts.new(current_user, since: first, upto: first.end_of_year).top(10),
                       photos: photos_in(first), total_words: entries_in(first).sum(:word_count),
                       photo_entries: with_photo(entries_in(first)).count }
      end

      # GET /api/v1/stats/entries — every day with an entry (its words, whether it has a photo, its
      # hashtags; never its text), for the questions the app answers about Stats by counting them.
      def entries
        render json: StatsHistory.new(current_user).as_json
      end

      private

      # { "2024-03-02" => photo URL }: the year's days with a photo, for thumbnails in the grid.
      def photos_in(first)
        with_photo(entries_in(first)).each_with_object({}) do |entry, photos|
          url = entry.display_image_url
          photos[entry.date.to_date.iso8601] = url if url.present?
        end
      end

      # The entries of the calendar year that starts on `first`.
      def entries_in(first)
        current_user.entries.unscope(:order).where(date: first.beginning_of_day..first.end_of_year.end_of_day)
      end

      def with_photo(entries)
        entries.where("image IS NOT NULL AND image != ''")
      end
    end
  end
end
