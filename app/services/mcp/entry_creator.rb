# frozen_string_literal: true

require 'base64'
require 'image_processing/vips'
require 'uri'

module Mcp
  class EntryCreator
    MAX_IMAGE_BYTES = 20.megabytes
    BASE64_IMAGE_MAX_DIMENSION = 800
    MIME_TO_EXT = {
      'image/jpeg' => '.jpg',
      'image/jpg' => '.jpg',
      'image/png' => '.png',
      'image/gif' => '.gif',
      'image/webp' => '.webp',
      'image/heic' => '.heic',
      'image/heif' => '.heif'
    }.freeze

    BASE64_RESIZE_OUTPUT_TYPES = {
      'image/jpeg' => 'jpg',
      'image/jpg' => 'jpg',
      'image/png' => 'png',
      'image/gif' => 'gif',
      'image/webp' => 'webp',
      'image/heic' => 'heic',
      'image/heif' => 'heif'
    }.freeze

    def initialize(user:)
      @user = user
    end

    # Creates an entry for the given calendar day, or appends to that day's entry when
    # merge_with_existing is true (same behavior as the web "add to this day" flow).
    #
    # body_html: already-safe HTML to store instead of formatting body_text (the iOS app
    # builds it from a structured document via Api::EntryDocument). Never pass user HTML.
    #
    # uploaded_image_keys: up to CollageGenerator::MAX_IMAGES keys from presigned uploads
    # (the iOS app). Two or more — or any when merging into a day that already has a
    # photo — become a collage via ImageCollageJob, like multi-photo web/email entries.
    # The entry is marked uploading_image before the job is queued so clients can show
    # a "processing" placeholder right away.
    #
    # Optional image (only one):
    # - image_url: https URL to an image on an AI app's file host (Mcp::ImageUrlHosts), fetched server-side.
    # - uploaded_image_key: key returned by get_image_upload_url after the client uploads directly.
    # - image_base64: raw base64 or a data URL (data:image/png;base64,...). Callers should
    #   resize to fit within 800x800 before encoding; the server enforces that limit too.
    #   With raw base64, pass image_mime_type (e.g. image/png) or it defaults to image/jpeg.
    def create(date_string:, body_text:, body_html: nil, merge_with_existing: true, image_url: nil, image_base64: nil, image_mime_type: nil, uploaded_image_key: nil, uploaded_image_keys: nil)
      date = parse_date(date_string)
      return date if date.is_a?(Hash)

      photo_keys = Array(uploaded_image_keys).map { |key| key.to_s.strip }.compact_blank.uniq
      if photo_keys.any?
        if [image_url, image_base64, uploaded_image_key].any?(&:present?)
          return { success: false, errors: ['Provide uploaded_image_keys on its own, without another image option'] }
        end
        return { success: false, errors: ["Add up to #{CollageGenerator::MAX_IMAGES} photos per entry"] } if photo_keys.size > CollageGenerator::MAX_IMAGES
        unless photo_keys.all? { |key| Mcp::PresignedImageUpload.key_allowed_for_user?(@user, key) }
          return { success: false, errors: ['uploaded_image_keys has a key that is not valid for this account'] }
        end
      end

      uploaded_key = uploaded_image_key.to_s.strip.presence
      image_upload = resolve_image_upload(
        image_url: image_url,
        image_base64: image_base64,
        image_mime_type: image_mime_type,
        uploaded_image_key: uploaded_key
      )
      return image_upload if image_upload.is_a?(Hash) && image_upload[:success] == false

      plain = body_html.nil? ? body_text.to_s.strip : Rails::HTML5::FullSanitizer.new.sanitize(body_html).to_s.strip
      has_image_input = image_upload.present? || uploaded_key.present? || photo_keys.any?
      if plain.blank? && !has_image_input
        return { success: false, errors: ['Body cannot be blank unless an image is provided'] }
      end

      html_body = if plain.present?
        body_html || format_plain_body(plain)
      elsif has_image_input
        '<p></p>'
      else
        ''
      end
      existing = find_entry_on_calendar_day(date)

      if existing.present?
        if existing.image.present? && photo_keys.any?
          # The collage job folds the day's current photo in with the new ones.
          if photo_keys.size + 1 > CollageGenerator::MAX_IMAGES
            return {
              success: false,
              errors: ["This day already has a photo, so you can add up to #{CollageGenerator::MAX_IMAGES - 1} more."]
            }
          end
        elsif existing.image.present? && has_image_input
          return {
            success: false,
            errors: ['This day already has an image. Omit image_url / image_base64 / uploaded_image_key when merging, or use a day without a photo.']
          }
        end

        if merge_with_existing
          existing.body = plain.present? ? "#{existing.body}<hr>#{html_body}" : existing.body
          assign_entry_image!(existing, image_upload)
          return persist(existing, merged: true, uploaded_image_key: uploaded_key, photo_keys: photo_keys)
        end

        return {
          success: false,
          errors: [
            "An entry already exists for #{date.iso8601}. Pass merge_with_existing: true to append, or choose another date."
          ]
        }
      end

      entry = @user.entries.build(date: calendar_day_start(date), body: html_body)
      assign_entry_image!(entry, image_upload)
      persist(entry, merged: false, uploaded_image_key: uploaded_key, photo_keys: photo_keys)
    end

    private

    def assign_entry_image!(entry, image_upload)
      return if image_upload.blank?

      entry.image = image_upload
    end

    def resolve_image_upload(image_url:, image_base64:, image_mime_type:, uploaded_image_key:)
      url = image_url.to_s.strip.presence
      b64 = image_base64.to_s.strip.presence
      uploaded_key = uploaded_image_key.to_s.strip.presence

      if [url, b64, uploaded_key].compact.size > 1
        return { success: false, errors: ['Provide only one of image_url, image_base64, or uploaded_image_key'] }
      end

      if uploaded_key
        unless Mcp::PresignedImageUpload.key_allowed_for_user?(@user, uploaded_key)
          return { success: false, errors: ['uploaded_image_key is not valid for this account'] }
        end

        return nil
      end

      if url
        return fetch_image_upload_from_url(url)
      end

      return nil if b64.blank?

      decode_image_upload_from_base64(b64, image_mime_type)
    end

    def fetch_image_upload_from_url(url_string)
      downloaded = SafeRemoteFetch.fetch(
        url_string,
        https_only: Rails.env.production?,
        max_bytes: MAX_IMAGE_BYTES,
        allowed_host: ->(host) { Mcp::ImageUrlHosts.allowed?(host, hosts: allowed_hosts) }
      )
      unless downloaded.ok?
        return { success: false, errors: [image_url_error(downloaded.error)] }
      end

      content_type = infer_image_content_type(downloaded.body, downloaded.content_type)
      unless acceptable_image_content_type?(content_type)
        return {
          success: false,
          errors: ["URL did not return an allowed image type (got #{content_type.inspect})"]
        }
      end

      hint = filename_hint(downloaded.final_url)
      ext = extension_for(content_type, hint)
      build_upload(downloaded.body, "mcp-image#{ext}", content_type_for_store(content_type))
    rescue StandardError => e
      Rails.logger.warn("[Mcp::EntryCreator] image_url fetch failed: #{e.class}")
      { success: false, errors: ["Could not download image from URL"] }
    end

    def allowed_hosts
      @allowed_hosts ||= Mcp::ImageUrlHosts.allowed
    end

    def image_url_error(error)
      case error
      when :host_not_allowed
        "image_url host is not allowed: Dabble Me only fetches images hosted by an AI app's own file service (#{allowed_hosts.join(', ')}). " \
          'For any other image, call get_image_upload_url, PUT the bytes there, and pass uploaded_image_key.'
      when :https_required
        "image_url must use https in production"
      when :credentials
        "image_url may not contain embedded credentials"
      when :invalid_url
        "image_url is not a valid URL"
      when :too_large
        "Image from URL is too large (max #{MAX_IMAGE_BYTES / 1.megabyte} MB)"
      when :private_host, :unresolved_host
        "image_url host is not allowed (private or unresolved host)"
      else
        "Could not download image from URL"
      end
    end

    def filename_hint(url)
      File.basename(URI.parse(url.to_s).path.to_s)
    rescue URI::InvalidURIError
      nil
    end

    def decode_image_upload_from_base64(raw, mime_hint)
      parsed = parse_base64_image(raw, mime_hint)
      return parsed if parsed.is_a?(Hash)

      mime, bytes = parsed

      if bytes.blank?
        return { success: false, errors: ['image_base64 decoded to empty data'] }
      end

      if bytes.bytesize > MAX_IMAGE_BYTES
        return { success: false, errors: ["Image is too large (max #{MAX_IMAGE_BYTES / 1.megabyte} MB)"] }
      end

      unless acceptable_image_content_type?(mime)
        return { success: false, errors: ["image_mime_type #{mime.inspect} is not an allowed image type"] }
      end

      bytes, mime = resize_base64_image(bytes, mime)
      ext = extension_for(mime, nil)
      build_upload(bytes, "mcp-image#{ext}", content_type_for_store(mime))
    rescue ArgumentError, OpenSSL::SSL::SSLError => e
      { success: false, errors: ["Invalid image_base64: #{e.message}"] }
    end

    def parse_base64_image(value, mime_hint)
      s = value.to_s.strip
      return { success: false, errors: ['image_base64 is blank'] } if s.blank?

      if (m = s.match(/\Adata:([\w.+\/-]+);base64,(.*)\z/m))
        mime = m[1].downcase
        raw = Base64.decode64(m[2].gsub(/\s+/, ''))
        [mime, raw]
      else
        mime = mime_hint.to_s.strip.downcase.presence || 'image/jpeg'
        [mime, Base64.decode64(s.gsub(/\s+/, ''))]
      end
    end

    def build_upload(bytes, filename, content_type)
      tmp = Tempfile.new(['mcp-entry-image', File.extname(filename)])
      tmp.binmode
      tmp.write(bytes)
      tmp.rewind
      ActionDispatch::Http::UploadedFile.new(
        tempfile: tmp,
        filename: File.basename(filename),
        type: content_type
      )
    end

    def resize_base64_image(bytes, mime)
      input = Tempfile.new(['mcp-base64-image', extension_for(mime, nil)])
      input.binmode
      input.write(bytes)
      input.rewind

      content_type = content_type_for_store(mime)
      output_type = BASE64_RESIZE_OUTPUT_TYPES.fetch(content_type, 'jpg')
      output_content_type = content_type
      processed = ImageProcessing::Vips
                  .source(input)
                  .resize_to_limit(BASE64_IMAGE_MAX_DIMENSION, BASE64_IMAGE_MAX_DIMENSION)
                  .convert(output_type)
                  .saver(quality: ImageUploader::QUALITY)
                  .call
      processed.binmode
      processed.rewind
      [processed.read, output_content_type]
    rescue StandardError => e
      Rails.logger.warn("[Mcp::EntryCreator] image_base64 resize failed: #{e.class}: #{e.message}")
      raise ArgumentError, "could not resize image to #{BASE64_IMAGE_MAX_DIMENSION}x#{BASE64_IMAGE_MAX_DIMENSION}"
    ensure
      processed&.close
      processed&.unlink
      input&.close
      input&.unlink
    end

    def acceptable_image_content_type?(content_type)
      ct = content_type.to_s.downcase.strip
      return false if ct.blank? || ct == "application/octet-stream"

      Entry::ALLOWED_IMAGE_TYPES.any? { |allowed| ct == allowed.downcase }
    end

    def content_type_for_store(content_type)
      content_type.to_s.split(";").first.to_s.strip.downcase
    end

    def extension_for(content_type, filename_hint)
      ct = content_type.to_s.split(';').first&.strip.downcase
      if ct.present? && MIME_TO_EXT[ct]
        MIME_TO_EXT[ct]
      elsif filename_hint.present?
        ext = File.extname(filename_hint.to_s)
        return ext if ext.match?(/\A\.[a-z0-9]{2,5}\z/i)
      end

      '.jpg'
    end

    # Entry dates are midnight of the journal day in the app zone (UTC), as the web form and
    # email ingestion store them, so `entry.date.to_date` is the journal day everywhere.
    # (Storing midnight in the user's zone put entries a day early for users east of UTC.)
    def find_entry_on_calendar_day(date)
      @user.entries.where(date: date.all_day).first
    end

    def calendar_day_start(date)
      date.in_time_zone.beginning_of_day
    end

    def parse_date(value)
      Date.iso8601(value.to_s)
    rescue ArgumentError
      { success: false, errors: ["Invalid date #{value.inspect}. Use YYYY-MM-DD."] }
    end

    def format_plain_body(plain)
      escaped = ERB::Util.html_escape(plain)
      ActionController::Base.helpers.simple_format(escaped, {}, sanitize: false)
    end

    def persist(entry, merged:, uploaded_image_key: nil, photo_keys: [])
      collage = photo_keys.size > 1 || (photo_keys.any? && entry.image.present?)
      uploaded_image_key = photo_keys.first if photo_keys.any? && !collage
      entry.uploading_image = true if uploaded_image_key.present? || collage

      if entry.save
        # (Straight away, unless the caller saves this along with something else: a job that ran
        # before that was done wouldn't find the entry.)
        ActiveRecord.after_all_transactions_commit do
          if collage
            urls = photo_keys.map { |key| Mcp::PresignedImageUpload.public_url(key) }
            ImageCollageJob.perform_later(entry.id, urls: urls)
          elsif uploaded_image_key.present?
            ProcessEntryImageJob.perform_later(entry.id, uploaded_image_key)
          end
        end
        { success: true, merged: merged, entry: serialize(entry) }
      else
        { success: false, errors: entry.errors.full_messages }
      end
    end

    def infer_image_content_type(body, header_type)
      ct = header_type.to_s.split(";").first&.strip&.downcase
      ct = nil if ct.blank? || ct == "application/octet-stream"
      return ct if ct.present? && Entry::ALLOWED_IMAGE_TYPES.include?(ct)

      fast = FastImage.type(StringIO.new(body.to_s))
      mapped = { jpeg: "image/jpeg", png: "image/png", gif: "image/gif", webp: "image/webp" }[fast]
      mapped.to_s
    end

    def serialize(entry)
      {
        id: entry.id,
        date: entry.date.to_date.iso8601,
        url: Tools::Helpers.entry_public_url(entry),
        excerpt: Tools::Helpers.append_entry_extras(
          entry.text_body.to_s.squish.truncate(5000),
          entry.spotify_songs_text,
          entry.dated_tag_lines(Entry.dated_tag_dates_for(@user))
        ),
        hashtags: entry.hashtags,
        has_image: entry.image_stored?,
        image_processing: entry.uploading_image?
      }
    end
  end
end
