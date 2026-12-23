# frozen_string_literal: true

require "zip"

# Extracts files from an uploaded ZIP with limits on the number of entries and
# on the bytes written, so a small archive that inflates to gigabytes cannot
# fill the worker's disk or memory. Sizes are counted while the data is
# written, not taken from the ZIP headers, which the uploader controls.
#
#   SafeZipExtractor.new(zip_path).extract(to: dir) do |entry|
#     File.join(dir, File.basename(entry.name)) # or nil to skip the entry
#   end
class SafeZipExtractor
  # Counts every entry in the archive, including ones the caller skips, so it
  # sits well above the file count of a large photo journal export.
  MAX_ENTRIES = 100_000
  MAX_ENTRY_BYTES = 200.megabytes
  # The total limit grows with the upload: photos barely compress, so a real
  # export inflates to about its own size, while a zip bomb inflates hundreds
  # of times. Small uploads still get MIN_TOTAL_BYTES.
  MIN_TOTAL_BYTES = 1.gigabyte
  TOTAL_BYTES_PER_UPLOAD_BYTE = 3
  CHUNK_BYTES = 64.kilobytes

  class LimitExceeded < StandardError; end

  def self.total_limit_for(zip_path)
    [MIN_TOTAL_BYTES, File.size(zip_path) * TOTAL_BYTES_PER_UPLOAD_BYTE].max
  end

  def initialize(zip_path, max_entries: MAX_ENTRIES, max_entry_bytes: MAX_ENTRY_BYTES, max_total_bytes: nil)
    @zip_path = zip_path
    @max_entries = max_entries
    @max_entry_bytes = max_entry_bytes
    @max_total_bytes = max_total_bytes || self.class.total_limit_for(zip_path)
  end

  # Yields each file entry (directories and entries with a ".." folder in the
  # path are skipped; "Well....html" is a fine name). The block returns the destination path, or nil to skip the entry.
  # A destination outside `to` is skipped. Returns the paths written.
  def extract(to:)
    root = File.expand_path(to)
    written = []
    total = 0

    Zip::File.open(@zip_path) do |zipfile|
      raise LimitExceeded, "The ZIP has more than #{@max_entries} files" if zipfile.size > @max_entries

      zipfile.each do |entry|
        next if entry.directory? || entry.name.b.split(%r{[/\\]}).include?("..")

        dest = yield(entry)
        next if dest.blank?

        dest = File.expand_path(dest)
        next unless dest.start_with?(root + File::SEPARATOR)

        total += write_entry(entry, dest, @max_total_bytes - total)
        written << dest
      end
    end

    written
  end

  private

  def write_entry(entry, dest, total_bytes_left)
    check_size!(entry, entry.size.to_i, total_bytes_left)

    FileUtils.mkdir_p(File.dirname(dest))
    bytes = 0
    File.open(dest, "wb") do |out|
      entry.get_input_stream do |input|
        while (chunk = input.read(CHUNK_BYTES))
          bytes += chunk.bytesize
          check_size!(entry, bytes, total_bytes_left)
          out.write(chunk)
        end
      end
    end
    bytes
  rescue Zip::EntrySizeError
    # rubyzip 3.9 stops reading once an entry inflates past the size its header gives.
    FileUtils.rm_f(dest)
    raise LimitExceeded, "#{File.basename(entry.name)} is larger than the ZIP says it is"
  rescue StandardError
    FileUtils.rm_f(dest)
    raise
  end

  def check_size!(entry, bytes, total_bytes_left)
    if bytes > @max_entry_bytes
      raise LimitExceeded, "#{File.basename(entry.name)} is larger than #{human(@max_entry_bytes)} uncompressed"
    end
    return unless bytes > total_bytes_left

    raise LimitExceeded, "The ZIP is larger than #{human(@max_total_bytes)} uncompressed"
  end

  def human(bytes)
    ActiveSupport::NumberHelper.number_to_human_size(bytes)
  end
end
