# frozen_string_literal: true

module Api
  # Every day with an entry, for the iOS app's questions about Stats ("how many entries do I write
  # a year?"): the app counts the answers itself from these rows. Counts and hashtags only, never
  # entry text. Two entries on one day are one row: their words added, a photo if either has one,
  # their hashtags together, and `entries: 2` (left out for the usual one) so entry counts match
  # JournalStats and the web Rewind.
  class StatsHistory
    def initialize(user, today: OnThisDay.today_for(user))
      @user = user
      @today = today
    end

    # { today: "2026-12-02", days: [{ date: "2011-06-03", words: 245, photo: true, tags: ["Silas"] }] }
    # (photo and tags are left out when there are none, entries when it's 1), oldest first.
    def as_json(*)
      { today: today.iso8601, days: days.map { |date, day| row(date, day) } }
    end

    private

    attr_reader :user, :today

    def days
      days = Hash.new { |hash, date| hash[date] = { entries: 0, words: 0, photo: false, tags: [] } }
      user.entries.unscope(:order).where.not(date: nil).in_batches(of: 1000) do |batch|
        batch.pluck(:date, :word_count, :image, :body).each do |date, words, image, body|
          day = days[date.to_date]
          day[:entries] += 1
          day[:words] += words.to_i
          day[:photo] ||= image.present?
          day[:tags] |= Array(Entry.hashtags_in(body))
        end
      end
      days.sort_by(&:first)
    end

    def row(date, day)
      tags = day[:tags].uniq(&:downcase)
      { date: date.iso8601, words: day[:words] }.tap do |row|
        row[:photo] = true if day[:photo]
        row[:tags] = tags if tags.any?
        row[:entries] = day[:entries] if day[:entries] > 1
      end
    end
  end
end
