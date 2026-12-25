class SearchesController < ApplicationController
  before_action :authenticate_user!

  def show
    @search = Search.new(search_params)
    # A Free account sees how many entries match, not the entries.
    if current_user.is_free?
      @entries_found = @search.entries.count if @search.term.present?
    else
      @entries = @search.entries
    end

    # The writer's tags and how many entries have each, the most used first.
    @tag_counts = current_user.used_hashtags(current_user.entries, false).tally.sort_by { |tag, count| [-count, tag] } if @search.term.blank?
    # Tags with a date, for the entries found (entries/_entry_content).
    @hashtags = current_user.original_hashtags.index_by { |hashtag| hashtag.tag&.downcase }
  end

  private

  def search_params
    {term: permitted_term}.merge(user: current_user)
  end

  def permitted_term
    params.permit(search: :term).try(:[], 'search').try(:[], 'term')
  end
end
