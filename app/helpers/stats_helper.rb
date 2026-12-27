# Stats, and the year's card beside Today.
module StatsHelper
  # The books a year's words are measured against, from short to long. Word counts are approximate.
  Book = Data.define(:title, :words, :image, :url)
  BOOKS = [
    Book.new("The Velveteen Rabbit", 3_877, "velveteen-rabbit.png", nil),
    Book.new("Alice in Wonderland", 26_435, "alice.png", nil),
    Book.new("The Great Gatsby", 47_094, "great-gatsby.png", nil),
    Book.new("Born a Crime", 87_625, "born-a-crime.jpg", "https://amzn.to/2VwvaBe"),
    Book.new("The 5 Types of Wealth", 97_000, "five-types-of-wealth.jpg", "https://amzn.to/44THtN1"),
    Book.new("Caste", 124_000, "caste.jpg", "https://amzn.to/34JoS7j"),
    Book.new("War and Peace", 587_287, "war-and-peace.png", nil)
  ].freeze
  BOOKS_SHOWN = 5

  # Five books around where the words have got to: the last two written past, then the ones ahead.
  def book_shelf(word_count)
    passed = BOOKS.count { |book| word_count >= book.words }
    BOOKS[(passed - 2).clamp(0, BOOKS.size - BOOKS_SHOWN), BOOKS_SHOWN]
  end

  # "You've written more than Caste. Next up: War and Peace, 455,900 words away."
  def book_progress(word_count)
    passed, ahead = BOOKS.partition { |book| word_count >= book.words }
    if ahead.empty?
      times = number_with_precision(word_count.fdiv(passed.last.words), precision: 1)
      return safe_join(["That's #{times} times as long as ", tag.em(passed.last.title), "."])
    end

    left = ahead.first.words - word_count
    left = left.round(-2) if left >= 1_000
    next_up = [passed.any? ? "Next up: " : "First up: ", tag.em(ahead.first.title), ", #{number_with_delimiter(left)} #{'word'.pluralize(left)} away."]
    safe_join(passed.any? ? ["You've written more than ", tag.em(passed.last.title), ". ", *next_up] : next_up)
  end

  # The days of a year for entries/_contribution_graph. streak: how many days in a row had an entry
  # when this one did.
  def contribution_calendar_data(entries, year)
    written = entries.pluck(:date).to_set(&:to_date)
    days = (Date.new(year.to_i, 1, 1)..Date.new(year.to_i, 12, 31)).to_a
    days.chunk_while { |day, next_day| written.include?(day) == written.include?(next_day) }.flat_map do |run|
      has_entry = written.include?(run.first)
      run.map { |date| { date: date, has_entry: has_entry, day: date.yday, streak: has_entry ? run.size : 0 } }
    end
  end

  # The five dots on Today in words, given which of the days have an entry: how many or, with none, when
  # the last entry was. After a month that's the month, as a big count of days reads like a scolding.
  def last_five_days_in_words(written)
    @last_five_days_in_words ||= begin
      last = current_user.entries.where(date: ..@user_today.end_of_day).maximum(:date)&.to_date if written.empty?
      if last.nil?
        "You wrote on #{written.size} of the last 5 days"
      elsif last >= @user_today.to_date - 30
        "You last wrote #{(@user_today.to_date - last).to_i} days ago"
      else
        "You last wrote in #{last.strftime(last.year == @user_today.year ? '%B' : '%B %Y')}"
      end
    end
  end

  # A number in large type, with what it counts under it, for a <dl> (Stats).
  def stat(number, label)
    tag.div(class: "flex min-w-16 flex-1 flex-col-reverse justify-end") do
      tag.dt(label, class: "text-sm font-normal text-subtle") + tag.dd(number, class: "font-serif text-[32px]/tight")
    end
  end
end
