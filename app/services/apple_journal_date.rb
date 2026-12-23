# frozen_string_literal: true

# The day an exported Apple Journal entry was written.
#
# The page header has the right day, but in words and in the phone's language
# ("Friday, January 30, 2026", "miércoles, 15 de enero de 2020"). The file name
# has a plain date, but often the day after for an evening entry. So the header
# is read as English or as year-month-day numbers when it can be, and otherwise
# its day number picks between the file name's date and the days either side.
module AppleJournalDate
  ENGLISH_MONTHS = Date::MONTHNAMES.compact.map(&:downcase).freeze

  module_function

  def parse(header, filename_date)
    text = header.to_s.unicode_normalize(:nfkc).downcase
    from_english(text) || from_year_first(text) || from_day_number(text, filename_date) || filename_date
  end

  # "january 30, 2026" and "30 january 2026"
  def from_english(text)
    month = ENGLISH_MONTHS.index { |name| text.match?(/\b#{name}\b/) }
    year = text[/\b\d{4}\b/]
    day = text[/(?<!\d)\d{1,2}(?!\d)/]
    build(year, month + 1, day) if month && year && day
  end

  # "2026年1月30日" and "2026. 1. 30."
  def from_year_first(text)
    year, month, day = text.match(/(?<!\d)(\d{4})\D{1,3}(\d{1,2})\D{1,3}(\d{1,2})(?!\d)/)&.captures
    build(year, month, day) if day
  end

  def from_day_number(text, filename_date)
    return unless filename_date

    numbers = text.gsub(/\p{Nd}/) { |digit| digit.unpack1("U*").then { |code| digit_value(code) } }
                  .scan(/(?<!\d)\d{1,2}(?!\d)/).map(&:to_i)
    matches = [filename_date, filename_date - 1, filename_date + 1].select { |date| numbers.include?(date.day) }
    matches.first
  end

  # Arabic, Persian and Devanagari digits, which some phones write dates in.
  def digit_value(code)
    zero = [0x30, 0x660, 0x6F0, 0x966].find { |start| code.between?(start, start + 9) }
    zero ? (code - zero).to_s : "x"
  end

  def build(year, month, day)
    Date.new(year.to_i, month.to_i, day.to_i)
  rescue Date::Error
    nil
  end
end
