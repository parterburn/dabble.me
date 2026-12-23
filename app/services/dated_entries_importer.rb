# frozen_string_literal: true

# Imports files that are just dated entries, for journals from apps with no
# importer of their own. A subclass's #entries returns [date, html] pairs in the
# order written. Entries that share a day become one, and days already written
# in Dabble Me are skipped, so importing a file twice adds nothing.
class DatedEntriesImporter < JournalImporter
  def import!
    entries.group_by(&:first).each do |date, day|
      body = day.filter_map { |_date, html| html.presence }.join("<hr>")
      if body.blank?
        @skipped << "Empty entry for #{date}"
      elsif @user.existing_entry(date).present?
        @skipped << "Entry already exists for #{date}"
      else
        save_day(date, body, [])
      end
    end

    result
  end

  private

  def read_file
    File.binread(@path).force_encoding(Encoding::UTF_8).scrub.delete_prefix("\uFEFF").gsub(/\r\n?/, "\n")
  end

  def text_to_html(text)
    return if text.blank?

    ActionController::Base.helpers.simple_format(ERB::Util.html_escape(text.strip), {}, sanitize: false)
  end

  # Entry dates start in 1900 (Entry validates it); this only reads them.
  def parse_date(string)
    Date.iso8601(string.to_s[/\A\s*\d{4}-\d{2}-\d{2}/].to_s.strip)
  rescue Date::Error
    nil
  end
end
