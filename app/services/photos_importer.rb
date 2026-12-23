# frozen_string_literal: true

require "zip"

# Adds a ZIP of photos to entries already in the journal, matched by the date in
# each file name ("img_2014-10-22-0.jpg", "2014-10-22 beach.heic"). An entry
# holds one photo, so a day takes its first by name, and a day whose entry has a
# photo keeps it.
class PhotosImporter < JournalImporter
  SOURCE = "Photos"

  DATE = /(?<!\d)(?:19|20)\d{2}-\d{2}-\d{2}(?!\d)/
  IMAGE_FILENAME = /\A(?!\.).*#{DATE}.*\.(?:jpe?g|gif|png|heic|heif|webp)\z/i

  def import!
    Dir.mktmpdir("photos_import") do |tmpdir|
      paths = SafeZipExtractor.new(@path).extract(to: tmpdir) do |entry|
        name = File.basename(entry.name).force_encoding(Encoding::UTF_8).scrub
        File.join(tmpdir, name) if name.match?(IMAGE_FILENAME)
      end
      raise ArgumentError, "No photos with a date like 2014-10-22 in their file names" if paths.empty?

      paths.uniq.sort.each { |path| import_photo(path) }
    end

    result
  end

  private

  def import_photo(path)
    name = File.basename(path)
    entry = @user.existing_entry(name[DATE])
    if entry.nil?
      @skipped << "#{name} (no entry that day)"
    elsif entry.image.present?
      @skipped << "#{name} (that day has a photo)"
    else
      attach_photos!(entry, [path])
      entry.save ? @imported += 1 : @errors << "#{name}: #{entry.errors.full_messages.to_sentence}"
    end
  rescue StandardError => e
    @errors << "#{name}: couldn't be added"
    Sentry.capture_exception(e, extra: { user_id: @user.id })
  end
end
