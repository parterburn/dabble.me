# frozen_string_literal: true

# Imports the text files 750 Words exports, a month at a time, or a ZIP of
# several. Each entry has a divider and a few lines about it above the writing:
#
#   ------ ENTRY ------
#   Date:    2012-04-08
#   Words:   771
#   Minutes: 13
#
#   Slept badly. Coffee first…
class SevenFiftyWordsImporter < DatedEntriesImporter
  SOURCE = "750 Words"

  DIVIDER = /^[ \t]*-{3,}[ \t]*ENTRY[ \t]*-{3,}[ \t]*$/i
  DETAILS = /\A\s*((?:(?:Date|Words|Minutes):.*(?:\n|\z))+)/i

  private

  def entries
    found = read_files(%w[.txt .text .md]).flat_map { |text| text.split(DIVIDER).drop(1) }
    raise ArgumentError, "No 750 Words entries found" if found.empty?

    found.each_with_index.filter_map do |entry, index|
      details = entry[DETAILS, 1].to_s
      date = entry_date(details)
      @errors << "Entry #{index + 1} has no date" unless date
      [date, text_to_html(entry.sub(DETAILS, ""))] if date
    end
  end

  def entry_date(details)
    value = details[/^Date:(.*)$/i, 1].to_s
    parse_date(value) || Date.strptime(value.strip, "%B %d, %Y")
  rescue Date::Error
    nil
  end
end
