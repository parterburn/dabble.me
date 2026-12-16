# frozen_string_literal: true

module Api
  module V1
    class SearchesController < BaseController
      before_action :require_pro!

      MAX_TERMS = 8

      # GET /api/v1/search?q=  (same query syntax as the web search: OR, "exact phrase")
      # Optional narrowing, all combined:
      #   all[]=  each must match (each uses the same syntax as q, so "beach OR ocean" is one term)
      #   from=YYYY-MM-DD, to=YYYY-MM-DD  entry dates, inclusive
      # The app sends all[] and dates when it read a question like "When did Sophie and I go to Hawaii?".
      def show
        term = params[:q].to_s.strip
        terms = Array(params[:all]).first(MAX_TERMS).map { |value| value.to_s.strip }.compact_blank
        from = date_param(:from)
        to = date_param(:to)
        return render_empty if term.blank? && terms.empty? && from.nil? && to.nil?

        render json: paginated(Search.new(term: term, all: terms, from: from, to: to, user: current_user).entries)
      rescue Date::Error
        render json: { error: "invalid_date", message: "Dates must be YYYY-MM-DD." }, status: :unprocessable_content
      end

      private

      def render_empty
        render json: { entries: [], page: 1, next_page: nil, total_count: 0 }
      end

      def date_param(name)
        value = params[name].to_s.strip
        Date.iso8601(value) if value.present?
      end
    end
  end
end
