class Entry < ActiveRecord::Base
  include ActionView::Helpers::DateHelper
  include ActionView::Helpers::NumberHelper
  include ActiveModel::Validations
  include ApplicationHelper
  include Entry::AiAssistant
  mount_uploader :image, ImageUploader

  # Sentiment tagging was removed. Drop the column in a follow-up migration once
  # no running code still writes it.
  self.ignored_columns += %w[sentiment]

  # A #tag: letters, digits and underscores that don't start with a digit-only
  # run (so "#1" isn't a tag but "#1st" is).
  HASHTAG_PATTERN = /#([0-9]+[a-zA-Z_]+\w*|[a-zA-Z_]+\w*)/

  # A URL written out in text ("https://…", "www.…"), up to the next space.
  # Rinku links these when an entry is shown, and a # inside one starts its
  # fragment, not a tag. Schemes are capped in length so a long run of
  # letters and dots can't make the scan slow.
  TEXT_URL_PATTERN = %r{\b(?:[a-z][a-z0-9+.\-]{0,31}://|www\.)[^[:space:]]*}i

  # Scanning for either consumes a URL whole, so the #fragment in it is never
  # read as a tag. Group 1 is the tag.
  HASHTAG_OR_URL_PATTERN = /#{TEXT_URL_PATTERN}|#{HASHTAG_PATTERN}/

  ALLOWED_IMAGE_TYPES = %w[image/jpg image/jpeg image/png image/gif image/webp image/heic image/heif image/heic-sequence image/heif-sequence]
  # Characters of an entry shown before "Read more" (entries/_blurb).
  BLURB_LENGTH = 240

  CDN_HOST = "d10r8m94hrfowu.cloudfront.net"

  # Placeholder image shown in the UI while an entry's image is being processed
  # asynchronously (see `uploading_image?`).
  UPLOADING_PLACEHOLDER_URL = 'https://d10r8m94hrfowu.cloudfront.net/uploading.png'

  # Entries whose image job was started more than this long ago are treated as
  # "no longer uploading" even if `uploading_image_at` was never cleared (e.g.
  # crashed worker). Keeps a stale flag from pinning the placeholder forever.
  UPLOADING_IMAGE_TIMEOUT = 30.minutes

  WORDS_NOT_TO_COUNT = ['s', 'amp', '-', 'p', 'br', 'div', 'img', 'span', 'hr', '<', '>']
  COMMON_WORDS = WORDS_NOT_TO_COUNT + ['has', 'did', "you're", 'your', 'we', 'i', "it's", 'like', 'these', 'you', 'so', 'went', 'while', 's', 'amp', '-', 'p', 'br', 'div', 'img', 'span', 'the', 'of', 'and', 'a', 'to', 'in', 'is', 'that', 'it', 'was', 'for', 'on', 'are', 'as', 'with', 'at', 'be', 'this', 'have', 'from', 'or', 'had', 'by', 'but', 'not', 'what', 'all', 'were', 'when', 'can', 'said', 'there', 'use', 'an', 'each', 'which', 'do', 'how', 'if']

  # Journal text is encrypted in the database. Nothing may read these columns
  # in SQL; match text in Ruby (Entry::Matcher).
  encrypts :body, :original_email_body, :original_email

  # Another photo was saved to the entry while a new one was being prepared from the old.
  class PhotoChanged < StandardError; end

  belongs_to :user
  belongs_to :inspiration, optional: true

  validates :date, presence: true, valid_date: true
  # One entry per day: every screen shows a day's entry, never two. Each way in (web, email, app,
  # MCP, imports) adds to the day's entry instead; this catches any that doesn't.
  validate :one_entry_per_day, if: -> { user_id.present? && date.present? && (new_record? || will_save_change_to_date?) }
  validate :date_from_1900, if: -> { date.present? && (new_record? || will_save_change_to_date?) }
  validates :image, file_size: { less_than_or_equal_to: 20.megabytes },
                    file_content_type: { allow: ALLOWED_IMAGE_TYPES }

  alias_attribute :entry, :body

  default_scope { order('date DESC') }

  scope :only_images, -> { where("image IS NOT null AND image != ''").order('date DESC') }
  scope :only_ohlife, -> { includes(:inspiration).where("inspirations.category = 'OhLife'").references(:inspiration).order('date DESC') }
  scope :only_email, -> { where("original_email_body IS NOT null").order('date DESC') }
  scope :only_spotify, -> { where("songs::text NOT IN ('[]', '{}')").order('date DESC') }

  before_save :associate_inspiration
  before_save :strip_out_base64
  before_save :find_songs
  before_save :set_word_count
  before_update :relocate_image_on_date_change

  def date_format_long
    # Friday, Feb 3, 2014
    self.date.present? ? self.date.strftime("%A, %b %-d, %Y") : ""
  end

  def date_format_short
    # February 3, 2014
    self.date.present? ? self.date.strftime("%B %-d, %Y") : "July 3, 1985"
  end

  def date_day
    # Saturday
    self.date.present? ? self.date.strftime("%A") : "Noday?"
  end

  def spotify_embed
    embeds = []
    self.songs.each do |song|
      embeds << "<p class='spotify'><iframe src='https://open.spotify.com/embed?uri=spotify:track:#{song['spotify_id']}' width='100%' height='80' frameborder='0' allowtransparency='true'></iframe></p>"
    end
    embeds.join.html_safe
  end

  def spotify_track_names
    embeds = []
    self.songs.each do |song|
      embeds << "<a href=\"https://open.spotify.com/track/#{song['spotify_id']}\">#{song['artists'].to_sentence} - #{song['title']}</a>&nbsp;"
    end
    if embeds.present?
      "<p><i>🎶 Songs: #{embeds.to_sentence}</i></p>".html_safe
    end
  end

  # Plain-text form of the songs on this entry, for readers that cannot render
  # the embed (the MCP excerpt). Nil when the entry has none.
  def spotify_songs_text
    lines = Array(songs).filter_map { |song| spotify_song_label(song) }
    return if lines.empty?

    lines.join("\n")
  end

  # Dated tags on this entry, one per line: "#Leo (9 years, 2 days)".
  # dates_by_tag is the account's dated tags, downcased tag => date, loaded once per request.
  def dated_tag_lines(dates_by_tag)
    return if dates_by_tag.blank?

    lines = Array(hashtags).filter_map do |tag|
      tag_date = dates_by_tag[tag.to_s.downcase]
      next unless tag_date

      "##{tag} (#{self.class.dated_tag_age(tag_date, date)})"
    end
    lines.join("\n").presence
  end

  def self.dated_tag_dates_for(user)
    user.original_hashtags.where.not(date: nil).each_with_object({}) do |hashtag, dates|
      tag = hashtag.tag.to_s.strip
      next if tag.blank? || hashtag.date.blank?

      dates[tag.downcase] = hashtag.date.to_date
    end
  end

  # Age of a dated tag on an entry day, by the calendar: the two largest units, comma-separated
  # ("9 years, 2 days", "3 years", "2 months, 1 week"), "in …" when the tag's date comes after
  # the entry, "today" on the day. Calendar years and months, so a birthday reads "9 years"
  # however many leap days fall between.
  def self.dated_tag_age(tag_date, entry_date)
    tag_date = tag_date.to_date
    entry_date = entry_date.to_date
    return 'today' if tag_date == entry_date

    from, to = [tag_date, entry_date].sort
    months = ((to.year * 12) + to.month) - ((from.year * 12) + from.month)
    months -= 1 if (from >> months) > to
    days = (to - (from >> months)).to_i
    units = [[months / 12, 'year'], [months % 12, 'month'], [days / 7, 'week'], [days % 7, 'day']]
    phrase = units.reject { |count, _| count.zero? }.first(2).map { |count, unit| "#{count} #{unit.pluralize(count)}" }.join(', ')
    tag_date > entry_date ? "in #{phrase}" : phrase
  end

  # How the daily email for send_day introduces this entry: "On this day
  # 3 years ago" on the same calendar day in an earlier year, otherwise
  # "Rewind 31 days" (whole days under 60, then e.g. "3 months and 1 week").
  def look_back_label(send_day)
    from = date.to_date
    to = send_day.to_date
    years = to.year - from.year
    days = (to - from).to_i

    if years.positive? && from.month == to.month && from.day == to.day
      "On this day #{years} #{'year'.pluralize(years)} ago"
    elsif days.positive? && days < 60
      "Rewind #{days} #{'day'.pluralize(days)}"
    elsif days.positive?
      "Rewind #{distance_of_time_in_words(from, to)}"
    else
      "From your journal"
    end
  end

  def formatted_body
    return nil unless body.present?
    @formatted_body ||= begin
      formatted = ensure_utf8(body)
      fix_encoding(formatted)
    end
  end

  def text_body
    Nokogiri::HTML.parse(ReverseMarkdown.convert(formatted_body&.strip, unknown_tags: :bypass)).text
  end

  def sanitized_body
    safe_list_sanitizer = Rails::HTML5::SafeListSanitizer.new
    body_sanitized = safe_list_sanitizer.sanitize(self.body, tags: %w(br p))
    body_sanitized.gsub!(/\A(\n\n)/,"") if body_sanitized
    body_sanitized.gsub!(/(\<\n\n>)\z/,"") if body_sanitized
    return nil if body_sanitized.blank?

    fix_encoding(ensure_utf8(body_sanitized))
  end

  # Whether an image is stored for this entry, read from the image column.
  # Asking the uploader instead (image.present?) makes CarrierWave send S3 a
  # HEAD request to check the file exists: about 0.3s per photo, one after
  # another, on every page that lists entries.
  def image_stored?
    self[:image].present?
  end

  # Saves a new photo, but only if the stored one is still +replacing+ (the image column when
  # the new photo was prepared, nil for none), so photos added close together can't overwrite
  # each other. A block runs in the same transaction once the photo is saved.
  def save_photo(file, replacing:)
    with_lock do
      raise PhotoChanged, "The entry's photo changed in the meantime" if self[:image].presence != replacing.presence

      self.image = file
      saved = save
      yield if saved && block_given?
      saved
    end
  end

  # This entry's words are now part of +other+, another day's entry. Its photo follows in
  # ImageCollageJob, with any new ones. Until it's saved there, it stays here on its own day.
  def finish_merge_into(other, new_photo_urls: [], keep_photo: true)
    if keep_photo && image_stored?
      update!(body: "<p></p>", original_email_body: nil, original_email: nil, inspiration: nil)
      ImageCollageJob.perform_later(other.id, urls: new_photo_urls, moved_entry_id: id)
    else
      ImageCollageJob.perform_later(other.id, urls: new_photo_urls) if new_photo_urls.any?
      destroy!
    end
  end

  # The photo is safe on the entry it moved to. Words or a photo added here since then stay.
  # Called in the transaction that saves the photo there, so raising undoes both.
  def photo_moved!
    moved = self[:image]
    lock!
    raise PhotoChanged, "The moved photo changed in the meantime" if self[:image] != moved

    if Rails::HTML5::FullSanitizer.new.sanitize(body.to_s).strip.blank?
      destroy!
    else
      update!(remove_image: true)
    end
  end

  # expires: how long the link lasts once photo links are signed (PhotoLink).
  def image_url_cdn(cloudflare: true, expires: :app)
    # Cloudflare only resizes images from the production bucket (error 9401 for the dev one).
    cloudflare &&= !Rails.env.development?
    if image_stored?
      url = image.url.gsub("dabble-me.s3.amazonaws.com/uploads", CDN_HOST)
      url = PhotoLink.sign(url, expires: expires) if url.start_with?("https://#{CDN_HOST}/")
      "#{'https://dabble.me/cdn-cgi/image/quality=100/' if cloudflare}#{url}"
    elsif uploading_image?
      UPLOADING_PLACEHOLDER_URL
    end
  end

  # URL to render in the UI for this entry's image.
  #
  # Prefers the "uploading" placeholder while a job is processing a new or
  # replacement upload, so users see a spinner instead of the stale previous
  # image. Backend consumers (outbound email HTML, AI vision input, data
  # exports) should keep calling `image_url_cdn` — they need the real CDN URL
  # and shouldn't leak the placeholder into emails or to third parties.
  def display_image_url(cloudflare: true)
    return UPLOADING_PLACEHOLDER_URL if uploading_image?

    image_url_cdn(cloudflare: cloudflare)
  end

  # Whether this entry is currently waiting for its image to finish processing.
  # Stale flags (older than UPLOADING_IMAGE_TIMEOUT) are treated as cleared so a
  # crashed worker can't leave the placeholder pinned indefinitely.
  def uploading_image?
    uploading_image_at.present? && uploading_image_at > UPLOADING_IMAGE_TIMEOUT.ago
  end

  # Virtual boolean setter mapped to the `uploading_image_at` timestamp:
  #   entry.uploading_image = true    # stamps now
  #   entry.uploading_image = false   # clears
  #   entry.update(uploading_image: true)
  def uploading_image=(flag)
    self.uploading_image_at = flag ? Time.current : nil
  end

  def exactly_past_years(user, today = nil)
    if user.present? && self.date.present?
      today ||= Time.now.in_time_zone(user.send_timezone)
      today.month == self.date.month &&
        today.day == self.date.day &&
        today.year != self.date.year
    end
  end

  def next
    @next_entry ||= user.entries.unscope(:order).where('date > ?', date).order(date: :asc).first
  end

  def previous
    @previous_entry ||= user.entries.unscope(:order).where('date < ?', date).order(date: :desc).first
  end

  def hashtags
    @hashtags_memo ||= self.class.hashtags_in(body)
  end

  # The #hashtags in a body, or nil when it has no text. A class method so
  # callers that only need tags can pluck bodies instead of loading entries.
  # A # in a link or a URL is not a tag (see .each_hashtag_node).
  def self.hashtags_in(body)
    return nil unless body.present?
    return [] unless body.include?('#')

    fragment = html_fragment(body)
    return nil if fragment.content.blank?

    tags = []
    each_hashtag_node(fragment) { |_node, matches| tags.concat(matches.map { |match| match[1] }) }
    tags.uniq
  end

  # Entry HTML parsed the way Rails' sanitizer parses it, so a stray "<" in
  # prose is escaped first (config/initializers/html_sanitizer.rb) instead of
  # raising.
  def self.html_fragment(html)
    Rails::HTML5::FullSanitizer.new.parse_fragment(html)
  end

  # Yields each text node that holds a #tag, with its tag matches (group 1 is
  # the tag). Text inside a link is skipped, since it's usually the URL, and so
  # is a # inside a URL written out in text. EntriesHelper#link_hashtags uses
  # this too, so the tags under an entry are the ones linked in its body.
  def self.each_hashtag_node(fragment)
    # Not ".//text()[...]": on a fragment that form drops text outside any
    # element, like a plain-text body.
    fragment.xpath('descendant::text()[not(ancestor::a)]').each do |node|
      text = node.content
      next unless text.include?('#')

      matches = []
      text.scan(HASHTAG_OR_URL_PATTERN) { matches << Regexp.last_match if Regexp.last_match(1) }
      yield node, matches if matches.any?
    end
  end

  # Words in a body: tags and HTML entities become spaces, then
  # whitespace-separated runs count. Stored in word_count on save so stats can
  # sum it without reading entry text in SQL.
  def self.count_words(body)
    stripped = body.to_s.gsub(/<[^>]*>/, ' ').gsub(/&[#a-zA-Z0-9]+;/, ' ').strip
    stripped.empty? ? 0 : stripped.split(/[[:space:]]+/).size
  end

  private

  # ImageUploader#store_dir includes the entry date. Changing the date without
  # moving the stored object makes image URLs 404. Relocate on S3 when keeping
  # the photo; skip when the user checked "Remove Photo".
  def relocate_image_on_date_change
    return if read_attribute(:image).blank?
    return unless will_save_change_to_date?
    return if remove_image?

    old_date = attribute_in_database('date')
    new_date = date
    return if old_date.blank? || new_date.blank?
    return if old_date.to_date == new_date.to_date

    image.relocate_between_dates!(old_date, new_date)
  end

  def associate_inspiration
    return if inspiration.blank?
    # Keep import/source tags (OhLife, Day One, etc.) so importers can label origin.
    return if inspiration.category.in?(Inspiration::IMPORT_CATEGORIES)

    self.inspiration = nil unless inspiration.in?(Inspiration.without_imports_or_email_or_tips)
  end

  def strip_out_base64
    if self.body.present?
      self.body = self.body.gsub("<a href=\"https://#{ENV['MAIN_DOMAIN']}/search?search%5Bterm%5D=\"></a>", "")
      self.body = self.body.gsub(/src=\"data\:image\/(jpeg|png)\;base64\,.*\"/, "src=\"\"")
      self.body = self.body.gsub(/url\(data\:image\/(jpeg|png)\;base64\,.*\)/, "url()")
    end
    if self.original_email_body.present?
      self.original_email_body = self.original_email_body.gsub(/src=\"data\:image\/(jpeg|png)\;base64\,.*\"/, "src=\"\"")
      self.original_email_body = self.original_email_body.gsub(/url\(data\:image\/(jpeg|png)\;base64\,.*\)/, "url()")
    end
  end

  def set_word_count
    self.word_count = self.class.count_words(body)
  end

  def spotify_song_label(song)
    data = song.respond_to?(:to_h) ? song.to_h.stringify_keys : {}
    id = data['spotify_id'].to_s.strip
    return if id.blank?

    artists = Array(data['artists']).map { |name| name.to_s.strip }.compact_blank
    title = data['title'].to_s.strip
    label = [artists.to_sentence.presence, title.presence].compact.join(' - ')
    label = 'Spotify track' if label.blank?
    "🎶 [#{label.gsub(']', '\\]')}](https://open.spotify.com/track/#{id})"
  end

  def find_songs
    self.songs = []
    if self.body.present?
      matches = self.body.scan(/open\.spotify\.com\/track\/(\w+)/)
      matches.uniq.each do |match|
        if (spotify_name = get_spotify_info_from_track_id(match.first)).present?
          self.songs << { spotify_id: match.first, artists: spotify_name.first, title: spotify_name.last }
        end
      end
    end
  end

  def get_spotify_info_from_track_id(track_id)
    grant = Base64.strict_encode64("#{ENV['SPOTIFY_API_CLIENT']}:#{ENV['SPOTIFY_API_SECRET']}")
    resp = RestClient.post("https://accounts.spotify.com/api/token", { grant_type: "client_credentials" }, { "Authorization": "Basic #{grant}" })
    oath_token = JSON.parse(resp.body)["access_token"]
    resp_song = RestClient.get("https://api.spotify.com/v1/tracks/#{track_id}", { "Authorization": "Bearer #{oath_token}" })
    song_data = JSON.parse(resp_song.body)
    unless song_data['error'].present?
      [song_data['artists'].map { |a| a['name'] }, song_data['name']]
    else
      nil
    end
  rescue RestClient::ExceptionWithResponse
    nil
  end

  # Skip CharlockHolmes when the string is already valid UTF-8 — the common
  # case for journal bodies, and much cheaper on the entries index.
  def ensure_utf8(string)
    return string if string.encoding == Encoding::UTF_8 && string.valid_encoding?

    detection = CharlockHolmes::EncodingDetector.detect(string)
    if detection && detection[:confidence].to_i > 95 && detection[:encoding].present?
      CharlockHolmes::Converter.convert(string, detection[:encoding].gsub('IBM424_ltr', 'UTF-8'), 'UTF-8')
    else
      string
    end
  rescue StandardError
    string
  end

  def fix_encoding(string)
    return string unless string&.scan(/\\u[0-9a-zA-Z]{4}/)&.any?

    begin
      string&.encode('ISO-8859-1')&.force_encoding('UTF-8')
    rescue Encoding::UndefinedConversionError
      string
    end
  end

  def one_entry_per_day
    taken = Entry.unscoped.where(user_id: user_id, date: date.to_date.all_day).where.not(id: id).exists?
    errors.add(:date, "already has an entry. Add to that day's entry instead.") if taken
  end

  # A mistyped year ("0024", "-0006", "1018") once saved, leaving the entry on a day no page can show.
  def date_from_1900
    errors.add(:date, "must be in 1900 or later") if date.year < 1900
  end
end
