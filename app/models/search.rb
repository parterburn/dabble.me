class Search
  include ActiveModel::Model

  attr_accessor :user, :term, :all, :from, :to

  # Supports three query styles, shared by the search page and exports:
  #   foo OR bar   -> body contains any term (case-insensitive)
  #   "exact word" -> whole-word phrase match (case-insensitive)
  #   anything     -> body contains the substring (case-insensitive)
  # `all` (optional) is a list of terms in the same styles that must every one
  # match; `from`/`to` (optional dates) narrow by entry date. Matching runs in
  # Ruby (Entry::Matcher), never in SQL, so user input is always compared
  # literally.
  def entries
    relation = dated(user.entries)
    return relation if matchers.empty? && (from || to)
    return user.entries.none if matchers.empty? || matchers.any?(&:nil?)

    Entry::Matcher.every(matchers).filter(relation)
  end

  # What to mark in the entries it found, or nil.
  def pattern
    found = matchers.compact
    Entry::Matcher.every(found).to_regexp if found.any?
  end

  private

  def matchers
    @matchers ||= [term, *Array(all)].compact_blank.map { |value| Entry::Matcher.parse(value) }
  end

  def dated(relation)
    relation = relation.where("date >= ?", from) if from
    relation = relation.where("date <= ?", to.end_of_day) if to
    relation
  end
end
