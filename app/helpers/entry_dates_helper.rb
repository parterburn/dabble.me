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

  # "3 years and 2 months ago • October 2023", over an entry from the past on Today.
  def look_back_line(entry, today)
    with_quiet_dot(day_from_today(entry.date, today), entry.date.strftime("%B %Y"))
  end

  # "December 2023 • 3 years ago", over an entry from the same day in another year. From today, as
  # everywhere else, not from the entry it's under.
  def other_year_line(entry, today)
    with_quiet_dot(entry.date.strftime("%B %Y"), day_from_today(entry.date, today))
  end

  private

  # Two halves of an olive heading, with a grayer dot between them to tell them apart.
  def with_quiet_dot(first, last)
    safe_join([first, tag.span("•", class: "text-(--field-border)"), last], " ")
  end
end
