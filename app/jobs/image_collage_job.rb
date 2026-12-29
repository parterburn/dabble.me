require Rails.root.join("lib/sentry_sensitive_scrubber")

class ImageCollageJob < ActiveJob::Base
  class MailgunStoredEventNotFound < StandardError
    attr_reader :message_id, :lookup_log

    def initialize(message_id, lookup_log: [])
      @message_id = message_id
      @lookup_log = lookup_log
      super("No last message found for message ID #{message_id}")
    end
  end

  queue_as :default

  # Mailgun often needs a minute before inbound `stored` events are searchable.
  MAILGUN_INDEX_DELAY = 60.seconds
  MAILGUN_LOOKUP_JOB_ATTEMPTS = 10
  MAILGUN_LOOKUP_ROUNDS = 3
  KEPT_PHOTO_MESSAGE = "We couldn't load the photo already on this entry, so we left it alone and didn't add the new one. " \
                       "Please try adding it again. If that doesn't work, remove the old photo first.".freeze
  PHOTO_CHANGED_MESSAGE = "This entry's photo kept changing while we added yours, so yours wasn't added. Please try adding it again.".freeze

  # Sidekiq will retry unhandled exceptions by default. We make timeouts explicit here
  # so we can control retry timing and attempts for transient network issues.
  retry_on Net::ReadTimeout,
           Faraday::TimeoutError,
           wait: :polynomially_longer,
           attempts: 6

  retry_on MailgunStoredEventNotFound,
           wait: :polynomially_longer,
           attempts: MAILGUN_LOOKUP_JOB_ATTEMPTS do |job, error|
    record_mailgun_lookup_failure(job, error)
  end

  # Start over with the photo the entry has now, or keep trying to load it.
  retry_on CollageGenerator::KeptPhotoUnavailable, Entry::PhotoChanged,
           wait: :polynomially_longer,
           attempts: 6 do |job, error|
    entry = Entry.find_by(id: job.arguments.first)
    options = job.arguments.last.is_a?(Hash) ? job.arguments.last : {}
    message = error.is_a?(Entry::PhotoChanged) ? PHOTO_CHANGED_MESSAGE : KEPT_PHOTO_MESSAGE
    record_not_added(entry, message, urls: options[:urls], moved_photo: options[:moved_photo]) if entry
  end

  # None of the photos were added. A moved one goes back to its own day, so it isn't lost.
  def self.record_not_added(entry, message, urls: nil, moved_photo: nil, extra: {})
    if moved_photo
      photo = MovedPhoto.new(user: entry.user, **moved_photo)
      day = photo.date.strftime("%B %-d, %Y")
      message = if photo.restore
        "We moved your words here, but couldn't move the photo. It's back on your #{day} entry."
      else
        "We moved your words here from #{day}, but couldn't move the photo. Please add it again."
      end
      message += " The new photos weren't added either." if urls.present?
    end
    record_image_failure(entry, entry.user, [message], extra)
  end

  def self.skipped_message(count)
    return "We couldn't read one of the photos you added, so we left it out." if count == 1

    "We couldn't read #{count} of the photos you added, so we left them out."
  end

  # recipient_key is the posting address EmailProcessor accepted the email on.
  # Passing it keeps a queued collage working if the user resets their
  # address before the job runs.
  def self.perform_later_for_mailgun(entry_id, message_id:, recipient_key: nil)
    args = { message_id: message_id }
    args[:recipient_key] = recipient_key if recipient_key.present?
    set(wait: MAILGUN_INDEX_DELAY).perform_later(entry_id, **args)
  end

  def self.record_mailgun_lookup_failure(job, error)
    entry_id = job.arguments.first
    entry = Entry.find_by(id: entry_id)
    return unless entry.present?

    user = entry.user
    Sentry.set_user(id: user.id, email: user.email)
    Sentry.capture_message(
      'Mailgun events lookup failed for collage attachments',
      level: :warning,
      extra: {
        entry_id: entry_id,
        entry_user_id: user.id,
        message_id: error.message_id,
        smtp_domain: ENV['SMTP_DOMAIN'],
        lookup_attempts: error.lookup_log,
        job_executions: job.executions
      }
    )
    record_image_failure(
      entry,
      user,
      [error.message],
      entry_id: entry_id,
      mailgun_lookup_attempts: error.lookup_log,
      message_id: error.message_id
    )
  end

  def self.record_image_failure(entry, user, error_messages, sentry_extra = {})
    Sentry.set_user(id: user.id, email: user.email)
    Sentry.capture_message(
      'Error updating collage image',
      level: :info,
      extra: sentry_extra.merge(entry_id: entry.id, error_messages: error_messages)
    )
    entry.update(image_error: error_messages.to_sentence.presence, uploading_image: false)
    cache_key = "image_collage_error_email_sent:#{entry.id}"
    unless Rails.cache.read(cache_key)
      EntryMailer.image_error(user, entry, 'collage', error_messages).deliver_later
      Rails.cache.write(cache_key, true, expires_in: 1.hour)
    end
  end

  # moved_photo: the date and image of an entry merged into this one (see MovedPhoto).
  def perform(entry_id, urls: nil, message_id: nil, recipient_key: nil, moved_photo: nil)
    entry = Entry.where(id: entry_id).first
    @error = nil
    @skipped = 0
    return nil unless entry.present?

    @message_id = message_id
    @recipient_key = recipient_key
    @user = entry.user
    @moved_photo = MovedPhoto.new(user: @user, **moved_photo) if moved_photo

    replacing = entry[:image]
    @kept_urls = [(entry.image_url_cdn(cloudflare: false) if entry.image.present?), @moved_photo&.url].compact
    entry.update(uploading_image: true)
    # Checked before the new photos are fetched and uploaded, so a retry doesn't repeat that work.
    if @kept_urls.any? { |url| CollageGenerator.fetch(url).nil? }
      raise CollageGenerator::KeptPhotoUnavailable, "A photo that has to be kept couldn't be loaded"
    end

    collage_url = if @message_id.present?
      collage_from_mailgun_attachments
    else
      collage_from_urls(urls, keep: @kept_urls)
    end

    saved = collage_url.present? && save_collage(entry, collage_url, replacing: replacing)
    @moved_photo&.delete_file if saved
    entry.reload

    if !saved && (collage_url.present? || @collage_failed || (entry.image.blank? && @skipped.zero?))
      message = @error.presence || 'The images could not be generated or saved after several attempts. Please try uploading again via the web interface.'
      self.class.record_not_added(entry, message, urls: urls, moved_photo: moved_photo, extra: failure_extra)
    elsif @skipped.positive?
      self.class.record_image_failure(entry, @user, [self.class.skipped_message(@skipped)], failure_extra)
    elsif entry.image_error.present?
      # Success — clear any leftover banner from a prior failed attempt so the
      # user isn't shown a stale error over their new collage.
      entry.update(image_error: nil)
    end
    entry.update(uploading_image: false) if entry.uploading_image?
  end

  # Fetches the finished collage ourselves so CarrierWave never downloads a URL.
  # Returns the entry once it has the collage, or nil.
  def save_collage(entry, collage_url, replacing:)
    entry.reload
    5.times do |attempt|
      tempfile = fetch_collage_image(collage_url)
      if tempfile
        return entry if entry.save_photo(tempfile, replacing: replacing)

        @error = entry.errors.full_messages.to_sentence
        entry.reload
      end
      sleep 5 unless attempt == 4
    ensure
      tempfile&.close
      tempfile&.unlink
    end
    nil
  end

  # No addresses: Sentry shouldn't hold a way to open someone's photo.
  def failure_extra
    extra = { photos_skipped: @skipped }
    extra[:mailgun_lookup_attempts] = @mailgun_event_lookup_log if @mailgun_event_lookup_log.present?
    extra[:message_id] = @message_id if @message_id.present?
    extra
  end

  # Download the collage URL into a Tempfile. The URL is one this app stored
  # (or a public image already checked). SafeRemoteFetch pins the connection
  # to the resolved address and refuses a redirect onto a private host.
  # Returns a Tempfile on success (caller must close/unlink after use), nil on failure.
  def fetch_collage_image(url)
    return nil if url.blank?

    fetched = SafeRemoteFetch.fetch(url, open_timeout: 15, read_timeout: 45)
    return nil unless fetched.ok?

    tempfile = Tempfile.new(['collage', '.jpg'])
    tempfile.binmode
    tempfile.write(fetched.body)
    tempfile.rewind
    tempfile
  rescue URI::InvalidURIError, StandardError => e
    Sentry.capture_exception(e, extra: { url: sanitize_url(url) })
    nil
  end

  # The stored message must belong to this user. Besides the account email,
  # accept the posting address the email was accepted on (recipient_key) and
  # the current one, so a reset between ingestion and this job doesn't drop it.
  def message_from_user?(message)
    recipients = message["recipients"].to_s.downcase
    keys = [@recipient_key, @user.user_key].compact_blank
    keys.any? { |key| recipients.include?(key.downcase) } || message["from"].to_s.include?(@user.email)
  end

  def collage_from_mailgun_attachments
    @error = "No message ID found" unless @message_id.present?
    return unless @message_id.present?

    last_message, @mailgun_event_lookup_log = fetch_mailgun_stored_event
    unless last_message.present?
      raise MailgunStoredEventNotFound.new(@message_id, lookup_log: @mailgun_event_lookup_log)
    end

    message = fetch_stored_mailgun_message(last_message.dig("storage", "url"))
    @error = "No message found" unless message.present?
    @error = "Message not from user" unless message.present? && message_from_user?(message)
    @collage_failed = @error.present?
    return if @collage_failed

    # The same per-user skips EmailProcessor applied when it counted these.
    ignored_images = IgnoredEmailImage.matcher_for(@user)
    owned_urls = message["attachments"].filter_map do |att|
      next unless mailgun_image_attachment?(att)
      next if ignored_images.ignore?(name: att["name"]) { nil }

      downloaded = MailgunStorageClient.get(att["url"])
      next skip_photo unless downloaded&.ok?
      next if ignored_images.ignore?(name: att["name"]) { ImageFingerprint.from_bytes(downloaded.body) }

      own_url_for_mailgun_attachment(att, downloaded.body) || skip_photo
    end

    @error = "No attachments found" unless owned_urls.any?
    return nil unless owned_urls.any?

    collage_from_urls(owned_urls, keep: @kept_urls)
  end

  def fetch_stored_mailgun_message(storage_url)
    return nil if storage_url.blank?

    5.times do |attempt|
      downloaded = MailgunStorageClient.get(storage_url)
      if downloaded&.ok?
        message = JSON.parse(downloaded.body)
        return message if message.is_a?(Hash)
      end
      sleep(10 * (2**attempt)) if attempt < 4
    rescue JSON::ParserError
      sleep(10 * (2**attempt)) if attempt < 4
    end
    nil
  end

  def mailgun_image_attachment?(att)
    return false unless att["size"].to_i > 20_000

    type = att["content-type"].to_s.downcase.split(";").first.to_s.strip
    name = att["name"].to_s.downcase
    return true if Entry::ALLOWED_IMAGE_TYPES.include?(type)

    type == "application/octet-stream" && name.match?(/\.(png|jpe?g|gif|webp|heic|heif)\z/)
  end

  # Publish bytes onto our bucket. HEIC is converted first. A body that is
  # not an image is dropped so it is never stored on the public bucket.
  def own_url_for_mailgun_attachment(att, body)
    name = att["name"].to_s
    tempfile = nil
    if heic_attachment?(att, name)
      ext = name.downcase.end_with?(".heif") ? ".heif" : ".heic"
      tempfile = Tempfile.new(["attachment", ext])
      tempfile.binmode
      tempfile.write(body)
      tempfile.rewind
      ImageConverter.new(tempfile: tempfile, width: 1200, user: @user).tmp_s3_url
    else
      return nil unless FastImage.type(StringIO.new(body)).in?([:jpeg, :png, :gif, :webp])

      publish_bytes(body, name)
    end
  ensure
    tempfile&.close
    tempfile&.unlink
  end

  def heic_attachment?(att, name)
    type = att["content-type"].to_s.downcase
    type.include?("heic") || type.include?("heif") || name.downcase.end_with?(".heic", ".heif")
  end

  def publish_bytes(body, filename)
    ext = File.extname(filename.to_s)
    ext = ".jpg" if ext.blank?
    add_dev = "/development" unless Rails.env.production?
    file_key = "uploads#{add_dev}/tmp/#{@user.id}/mailgun/#{Date.today.strftime('%Y-%m-%d')}/#{SecureRandom.uuid}#{ext}"
    UploadToS3.new(file_key: file_key, body: body).call.public_url
  end

  # keep: photos already on an entry. Raises CollageGenerator::KeptPhotoUnavailable rather than
  # build a collage without one. Returns nil when there's nothing to add to the entry's own photo.
  def collage_from_urls(urls, keep: [])
    urls = Array(urls).reject { |url| url.blank? || url.to_s.include?("googleusercontent.com/mail-sig/") }
    urls = urls.filter_map { |url| without_heic(url) || skip_photo }
    keep = Array(keep).compact_blank.map do |url|
      without_heic(url) || raise(CollageGenerator::KeptPhotoUnavailable, "A photo that has to be kept couldn't be converted")
    end
    return nil if urls.empty? && @moved_photo.nil?

    all = urls + keep
    return all.first if all.one? && all.first.starts_with?("http")

    generator = CollageGenerator.new(urls: urls, keep: keep, user: @user)
    collage_url = generator.tmp_s3_url
    @skipped = @skipped.to_i + generator.skipped
    @collage_failed = collage_url.nil?
    collage_url unless generator.skipped == urls.size && @moved_photo.nil?
  end

  def skip_photo
    @skipped = @skipped.to_i + 1
    nil
  end

  # The URL itself, or for HEIC the URL of a converted copy (nil if that fails).
  def without_heic(url)
    return url unless heic_like_url?(url)

    fetched = SafeRemoteFetch.fetch(url, open_timeout: 120, read_timeout: 120)
    return nil unless fetched.ok?

    tempfile = Tempfile.new(['attachment', heic_temp_extension(url)])
    tempfile.binmode
    tempfile.write(fetched.body)
    tempfile.rewind
    ImageConverter.new(tempfile: tempfile, width: 1200, user: @user).tmp_s3_url
  rescue StandardError => e
    Sentry.capture_exception(e)
    nil
  ensure
    tempfile&.close
    tempfile&.unlink
  end

  private

  # Inbound multi-attachment emails are indexed as `stored` events; `accepted` is
  # primarily outbound. Try both (and unfiltered) with/without angle brackets.
  def fetch_mailgun_stored_event
    lookup_log = []

    MAILGUN_LOOKUP_ROUNDS.times do |attempt|
      mailgun_message_id_variants.each do |message_id|
        %w[stored accepted].each do |event|
          item, resp = mailgun_events_lookup(message_id: message_id, event: event)
          lookup_log << mailgun_lookup_attempt(attempt, message_id, event, resp, item)
          return [item, lookup_log] if item.present?
        end

        item, resp = mailgun_events_lookup(message_id: message_id)
        lookup_log << mailgun_lookup_attempt(attempt, message_id, nil, resp, item)
        return [item, lookup_log] if item.present?
      end

      sleep(10 * (2**attempt)) if attempt < MAILGUN_LOOKUP_ROUNDS - 1
    end

    [nil, lookup_log]
  end

  def mailgun_message_id_variants
    [@message_id, "<#{@message_id}>"].uniq
  end

  def mailgun_events_connection
    @mailgun_events_connection ||= Faraday.new(url: "https://api.mailgun.net") do |f|
      f.request :json
      f.response :json
      f.request :authorization, :basic, 'api', ENV['MAILGUN_API_KEY']
      f.options.timeout = 120
      f.options.open_timeout = 120
    end
  end

  def mailgun_events_lookup(message_id:, event: nil)
    params = {
      pretty: 'yes',
      ascending: 'no',
      limit: 1,
      'message-id': message_id
    }
    params[:event] = event if event.present?
    query = params.map { |key, value| "#{key}=#{URI.encode_www_form_component(value)}" }.join('&')
    resp = mailgun_events_connection.get("/v3/#{ENV['SMTP_DOMAIN']}/events?#{query}")
    item = resp.body&.dig('items', 0) if resp.success?
    [item, resp]
  end

  def mailgun_lookup_attempt(attempt, message_id, event, resp, item)
    {
      attempt: attempt,
      message_id: message_id,
      event: event,
      status: resp.status,
      items_count: resp.body.is_a?(Hash) ? resp.body['items']&.size : nil,
      error: resp.body.is_a?(Hash) ? resp.body['error'] : nil,
      found_storage_url: item&.dig('storage', 'url').present?
    }
  end

  # Mailgun URLs may look like `.../storage/abc?name=IMG.heic` (see `?#{att["name"]}`).
  def heic_like_url?(url)
    u = PhotoLink.unsigned(url).downcase
    return true if u.end_with?('.heic', '.heif')

    q = u.split('?', 2)[1]
    q.present? && (q.end_with?('.heic', '.heif'))
  end

  def heic_temp_extension(url)
    base = PhotoLink.unsigned(url).downcase.split('?', 2).last
    base.end_with?('.heif') ? '.heif' : '.heic'
  end

  def sanitize_url(url)
    return nil if url.blank?

    SentrySensitiveScrubber.scrub_string(url.to_s)
  end
end
