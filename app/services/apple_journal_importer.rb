# frozen_string_literal: true

require "zip"

# Imports the ZIP that Apple's Journal app exports into Dabble Me entries.
#
# Apple doesn't document the layout. As of iOS 26 it is:
#   AppleJournalEntries/index.html                    # links to every entry
#   AppleJournalEntries/Entries/2025-12-15_Title.html # one page per entry
#   AppleJournalEntries/Resources/<id>.heic           # photos, videos, maps…
#
# Several entries on one day become one Dabble Me entry, in the order they
# were written. Days already written in Dabble Me are skipped. Photos and Live
# Photos come across, up to CollageGenerator::MAX_IMAGES a day as one collage,
# then drawings if there's room. Videos, audio, maps and the other attachments
# are never extracted or read. Nor are voice memo transcripts, which are in
# Resources/<id>.json: Apple writes them with no spaces between the words.
class AppleJournalImporter < JournalImporter
  SOURCE = "Apple Journal"

  PHOTO_EXTENSIONS = %w[.jpeg .jpg .png .gif .heic .heif .webp].freeze
  PAGE_EXTENSIONS = %w[.html .htm].freeze
  PHOTO_ASSETS = %w[assettype_photo assettype_livephoto].freeze
  DRAWING_ASSETS = %w[assettype_drawing].freeze

  Page = Struct.new(:date, :body, :photo_paths, keyword_init: true)

  def import!
    Dir.mktmpdir("apple_journal_import") do |tmpdir|
      @files = extract_zip(tmpdir).to_set
      pages = entry_paths.filter_map { |path| read_page(path) }
      raise ArgumentError, "No Apple Journal entries found in the ZIP" if pages.empty? && @errors.empty?

      pages.group_by(&:date).sort.each { |date, day_pages| import_day(date, day_pages) }
    end

    result
  end

  private

  def extract_zip(tmpdir)
    SafeZipExtractor.new(@path).extract(to: tmpdir) do |entry|
      name = utf8(entry.name)
      File.join(tmpdir, name) if extract_entry?(name)
    end
  end

  def extract_entry?(name)
    return false if name.include?("__MACOSX/") || File.basename(name).start_with?("._")

    (PAGE_EXTENSIONS + PHOTO_EXTENSIONS).include?(File.extname(name).downcase)
  end

  # Entry pages, oldest first. File names carry only the day, so entries that
  # share one are put in order by the index page, which lists them all.
  def entry_paths
    pages = @files.select { |path| PAGE_EXTENSIONS.include?(File.extname(path).downcase) }
    indexes, entries = pages.partition { |path| File.basename(path, ".*").casecmp?("index") }
    order = indexes.flat_map { |path| index_order(path) }.each_with_index.to_h
    entries.sort_by { |path| [filename_date(path).to_s, order.fetch(path, order.size), path] }
  end

  # The entries an index page links to, oldest first. Apple lists the newest
  # first; the dates say so, in case that setting is ever flipped.
  def index_order(path)
    links = parse(path).css("a[href]").filter_map { |link| linked_file(path, link["href"]) }.uniq
    dates = links.filter_map { |link| filename_date(link) }
    dates.size > 1 && dates.first < dates.last ? links : links.reverse
  rescue StandardError => e
    Sentry.capture_exception(e, extra: { user_id: @user.id })
    []
  end

  def read_page(path)
    doc = parse(path)
    header = doc.at_css(".pageHeader")
    return if header.nil? && doc.at_css(".bodyText").nil?

    date = AppleJournalDate.parse(header&.text, filename_date(path))
    if date.nil?
      @errors << "#{File.basename(path)}: couldn't read its date"
      return
    end

    Page.new(date: date, body: AppleJournalPage.new(doc).to_html, photo_paths: photo_paths(doc, path))
  rescue StandardError => e
    @errors << "#{File.basename(path)}: couldn't be read"
    Sentry.capture_exception(e, extra: { user_id: @user.id })
    nil
  end

  def import_day(date, pages)
    if @user.existing_entry(date).present?
      @skipped << "Entry already exists for #{date}"
      return
    end

    body = pages.filter_map { |page| page.body.presence }.join("<hr>")
    photos = pages.flat_map(&:photo_paths).uniq
    if body.blank? && photos.empty?
      @skipped << "No text or photos for #{date}"
      return
    end

    save_day(date, body, photos.first(CollageGenerator::MAX_IMAGES))
  end

  def assets(doc, types)
    doc.css(".gridItem").select { |item| item["class"].downcase.split.intersect?(types) }
  end

  def photo_paths(doc, page_path)
    [*assets(doc, PHOTO_ASSETS), *assets(doc, DRAWING_ASSETS)].filter_map do |item|
      path = linked_file(page_path, item.at_css("img[src]")&.[]("src"))
      path if path && PHOTO_EXTENSIONS.include?(File.extname(path).downcase)
    end
  end

  # The extracted file a page's relative link points to. Only files this import
  # extracted count, so a crafted link can't reach anything else on the server.
  def linked_file(page_path, href)
    return if href.blank?

    path = File.expand_path(utf8(URI::DEFAULT_PARSER.unescape(href)), File.dirname(page_path))
    path if @files.include?(path)
  rescue ArgumentError
    nil
  end

  def filename_date(path)
    Date.iso8601(File.basename(path)[/\A\d{4}-\d{2}-\d{2}/].to_s)
  rescue Date::Error
    nil
  end

  def parse(path)
    Nokogiri::HTML5(utf8(File.binread(path)))
  end

  def utf8(string)
    string.dup.force_encoding(Encoding::UTF_8).scrub
  end
end
