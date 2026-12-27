# frozen_string_literal: true

module Api
  # Entries from today's calendar date in earlier years (the phone's time zone on an app
  # request, otherwise the account's Email-tab zone),
  # using the same day ranges as the web sidebar's "years ago" list.
  module OnThisDay
    module_function

    def today_for(user)
      Time.current.in_time_zone(time_zone_for(user)).to_date
    end

    # The phone's zone when the app sent one (Current.time_zone), else the Email-tab zone.
    def time_zone_for(user)
      Current.time_zone || ActiveSupport::TimeZone[user.send_timezone.to_s] || Time.zone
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

    # The years with an entry on each of these entries' calendar days, newest first:
    # { "1223" => [2026, 2025] }.
    def years_by_day(user, entries)
      on_days_of(user, entries).pluck(DAY, Arel.sql("DATE_PART('year', date)::int"))
                               .group_by(&:first).transform_values { |days| days.map(&:last).uniq.sort.reverse }
    end

    # The entries themselves, the same way, without the emails they came in.
    def entries_by_day(user, entries)
      on_days_of(user, entries).select(Entry.column_names - %w[original_email original_email_body])
                               .reorder(date: :desc).group_by { |entry| entry.date.strftime("%m%d") }
    end

    DAY = Arel.sql("TO_CHAR(date, 'MMDD')")
    private_constant :DAY

    def on_days_of(user, entries)
      user.entries.unscope(:order).where(DAY.in(entries.map { |entry| entry.date.strftime("%m%d") }.uniq))
    end

    # A calendar day's date in the journal's other years, newest first: On This Day for a day
    # that may have no entry of its own (the app steps through days one at a time).
    # One day range per year of the journal (index-backed, as `entries` is); Feb 29 only in leap years.
    def other_years_on(user, date)
      days = other_year_days(user, date)
      return user.entries.none if days.empty?

      days.map { |range| user.entries.where(date: range) }.reduce(:or).reorder(date: :desc)
    end

    # The same month and day in each other year the journal spans, as day ranges.
    def other_year_days(user, date)
      first, last = user.entries.unscope(:order).pick(Arel.sql("MIN(date), MAX(date)"))
      return [] unless first && last

      (first.year..last.year).filter_map do |year|
        next if year == date.year || !Date.valid_date?(year, date.month, date.day)

        Date.new(year, date.month, date.day).all_day
      end
    end
  end
end
