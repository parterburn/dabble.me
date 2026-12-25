# How long ago an entry was, in words.
module EntryDatesHelper
  # "March 1, 2024 • 2 years and 8 months ago", for a photo's tooltip.
  def photo_tooltip(entry, today)
    "#{entry.date_format_short} • #{day_from_today(entry.date, today)}"
  end

  # "Today", "2 years and 8 months ago" or "in 3 days".
  def day_from_today(date, today)
    date = date.to_date
    today = today.to_date
    return "Today" if date == today
    return "Yesterday" if date == today - 1
    return "#{pluralize(today.year - date.year, 'year')} ago" if date < today && [date.month, date.day] == [today.month, today.day]

    date > today ? "in #{distance_of_time_in_words(today, date)}" : "#{distance_of_time_in_words(date, today)} ago"
  end

  # "3 years and 2 months ago · October 2023", over an entry from the past on Today.
  def look_back_line(entry, today)
    "#{day_from_today(entry.date, today)} · #{entry.date.strftime('%B %Y')}"
  end

  # "1 year earlier · December 2025", over an entry from the same day in another year.
  def other_year_line(entry, year)
    years = entry.date.year - year
    "#{pluralize(years.abs, 'year')} #{years.negative? ? 'earlier' : 'later'} · #{entry.date.strftime('%B %Y')}"
  end
end
