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

  def read_file(path = @path)
    File.binread(path).force_encoding(Encoding::UTF_8).scrub.delete_prefix("\uFEFF").gsub(/\r\n?/, "\n")
  end

  # The text of the upload or, when it's a ZIP, of each file in it with one of
  # the extensions, in name order.
  def read_files(extensions)
    return [read_file] unless File.extname(@path).casecmp?(".zip")

    Dir.mktmpdir("dated_entries_import") do |tmpdir|
      names = {}
      SafeZipExtractor.new(@path).extract(to: tmpdir) do |entry|
        name = entry.name.dup.force_encoding(Encoding::UTF_8).scrub
        next unless zipped_file?(name, extensions)

        # Numbered, so two folders can hold files with the same name.
        File.join(tmpdir, names.size.to_s).tap { |path| names[path] = name }
      end
      names.sort_by(&:last).map { |path, _name| read_file(path) }
    end
  end

  def zipped_file?(name, extensions)
    return false if name.include?("__MACOSX/") || File.basename(name).start_with?(".")

    extensions.include?(File.extname(name).downcase)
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
