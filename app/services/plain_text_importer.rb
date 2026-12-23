# frozen_string_literal: true

# Imports plain text in which each entry starts with its date alone on a line:
#
#   2014-10-02
#
#   Here's my first entry!
#
# This is also how OhLife exported journals. A date inside a sentence doesn't
# start an entry. Markdown headings ("## 2014-10-02") count as date lines.
class PlainTextImporter < DatedEntriesImporter
  SOURCE = "Plain text"

  DATE_LINE = /^[ \t]*(?:\#{1,6}[ \t]+)?(\d{4}-\d{2}-\d{2})[ \t]*$/

  private

  def entries
    before, *parts = read_file.split(DATE_LINE)
    raise ArgumentError, "No dates found. Each entry needs its date on a line of its own, like 2014-10-02" if parts.empty?

    @errors << "Text before the first date was left out" if before.present?
    parts.each_slice(2).filter_map do |day, text|
      date = parse_date(day)
      @errors << "#{day} isn't a real date" unless date
      [date, text_to_html(text)] if date
    end
  end
end
