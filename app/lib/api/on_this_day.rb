# frozen_string_literal: true

module Api
  # Entries from today's calendar date in earlier years (the user's journal time zone),
  # using the same day ranges as the web sidebar's "years ago" list.
  module OnThisDay
    module_function

    def today_for(user)
      Time.current.in_time_zone(user.send_timezone).to_date
    end

    def entries(user, today: today_for(user))
      first_year = user.entries.minimum(:date)&.year || today.year
      day_ranges = (1..(today.year - first_year)).map { |years| (today - years.years).all_day }
      scope = day_ranges.map { |range| user.entries.where(date: range) }.reduce(:or)
      scope ? scope.to_a : []
    end

    # An entry's calendar day in the journal's other years, earlier and later, newest first.
    def other_years(entry)
      entry.user.entries
           .where("DATE_PART('month', date) = ? AND DATE_PART('day', date) = ?", entry.date.month, entry.date.day)
           .where.not(id: entry.id)
           .reorder(date: :desc)
    end

    # A calendar day's date in the journal's other years, newest first: On This Day for a day
    # that may have no entry of its own (the app steps through days one at a time).
    def other_years_on(user, date)
      user.entries
          .where("DATE_PART('month', date) = ? AND DATE_PART('day', date) = ?", date.month, date.day)
          .where.not("DATE_PART('year', date) = ?", date.year)
          .reorder(date: :desc)
    end
  end
end
