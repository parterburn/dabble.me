# frozen_string_literal: true

# Hands an import upload from the web server to the job that reads it. The two
# run on different machines with no shared disk, so the file goes through the
# private storage exports use, under a server-generated name. It sits below
# exports/ so the storage rule that expires exports also catches a leftover.
class ImportUploadStore
  PREFIX = "#{ExportStore::PREFIX}/imports".freeze

  # Cloudflare refuses bigger requests before they reach the app. The import
  # page checks this first, so people get an explanation and not a bare 413.
  MAX_UPLOAD_BYTES = 100_000_000

  ZIP_CONTENT_TYPES = %w[
    application/zip
    application/x-zip-compressed
    application/octet-stream
  ].freeze

  ZIP = { extensions: %w[.zip].freeze, content_types: ZIP_CONTENT_TYPES }.freeze

  TEXT = {
    extensions: %w[.txt .text .md .markdown].freeze,
    content_types: %w[text/plain text/markdown text/x-markdown application/octet-stream].freeze
  }.freeze

  JSON_FILE = {
    extensions: %w[.json].freeze,
    content_types: %w[
      application/json
      text/json
      text/plain
      application/octet-stream
    ].freeze
  }.freeze

  # What each kind of import accepts. More than one means any of them.
  ALLOWED = {
    "day_one" => [ZIP],
    "apple_journal" => [ZIP],
    "diarium" => [JSON_FILE, ZIP],
    "750words" => [TEXT, ZIP],
    "photos" => [ZIP],
    "text" => [TEXT],
    "json" => [JSON_FILE]
  }.freeze

  class Error < StandardError; end

  # Storage couldn't be read just now. The file is still there to try again.
  class Unavailable < StandardError; end

  # Checks the upload and stores it. Returns the key to give the job.
  def self.store!(uploaded_file:, kind:)
    new(uploaded_file: uploaded_file, kind: kind).store!
  end

  # Stores pasted text the way an uploaded text file is.
  def self.store_text!(text)
    raise Error, "Nothing to import. Choose a file or paste your entries." if text.blank?

    Tempfile.create("import_text") do |file|
      file.write(text)
      file.close
      upload = ActionDispatch::Http::UploadedFile.new(filename: "pasted.txt", type: "text/plain", tempfile: file)
      store!(uploaded_file: upload, kind: "text")
    end
  end

  # Yields the path of a local copy, then deletes the copy and the stored file.
  # A job stopped by a deploy (Sidekiq raises an Interrupt) runs again, so then
  # the stored file stays. It also stays when it couldn't be downloaded.
  def self.open(key)
    raise ArgumentError, "Not an import upload" unless key.to_s.start_with?("#{PREFIX}/")

    keep = false
    begin
      Dir.mktmpdir("import_upload") do |dir|
        path = File.join(dir, "upload#{File.extname(key)}")
        fetch(key, path)
        yield path
      end
    rescue Interrupt, Unavailable
      keep = true
      raise
    ensure
      delete(key) unless keep
    end
  end

  def self.fetch(key, path)
    ExportStore.new.download(key, path)
  rescue Excon::Error::NotFound
    raise
  rescue Excon::Error => e
    raise Unavailable, "Storage is unavailable: #{e.class}"
  end
  private_class_method :fetch

  def self.delete(key)
    ExportStore.new.delete(key)
  rescue StandardError => e
    Sentry.capture_exception(e, extra: { key: key })
  end
  private_class_method :delete

  def initialize(uploaded_file:, kind:)
    @uploaded_file = uploaded_file
    @kind = kind.to_s
  end

  def store!
    raise Error, "No file uploaded" unless @uploaded_file.respond_to?(:original_filename)
    raise Error, "Invalid import kind" unless ALLOWED.key?(@kind)

    ext = File.extname(@uploaded_file.original_filename.to_s).downcase
    allowed = ALLOWED[@kind]
    type = allowed.find { |candidate| candidate[:extensions].include?(ext) }
    raise Error, "Only #{allowed.flat_map { |candidate| candidate[:extensions] }.join(', ')} files are allowed" unless type

    content_type = @uploaded_file.content_type.to_s.downcase
    unless content_type.blank? || type[:content_types].include?(content_type)
      raise Error, "Invalid file type"
    end

    upload(ext)
  end

  private

  def upload(ext)
    environment = Rails.env.production? ? nil : Rails.env
    key = [PREFIX, environment, @kind, "#{SecureRandom.uuid}#{ext}"].compact.join("/")
    ExportStore.new.upload(key, @uploaded_file.tempfile.path)
    key
  rescue Excon::Error => e
    Sentry.capture_exception(e, extra: { kind: @kind })
    raise Error, "We couldn't save your upload. Please try again in a few minutes."
  end
end
