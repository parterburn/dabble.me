class ImageUploader < CarrierWave::Uploader::Base
  include CarrierWave::Vips

  # The largest photo we store, in pixels. Width is what a page or phone screen runs out of first,
  # so it sets the size. The height limit is only for very long pictures, and clears any collage of
  # two rows (CollageGenerator), which would otherwise be shrunk again here, below MAX_WIDTH.
  MAX_WIDTH = 1800
  MAX_HEIGHT = 3700
  # For every save on the way to storage. Saving a JPEG again at the same size and quality loses
  # almost nothing, so a photo that is converted or put in a collage first stays as sharp.
  QUALITY = 92

  storage :fog

  version :jpeg, if: :heic_image? do
    process :safe_convert_to_jpg
  end

  # Add rescue block around resize operation
  process :safe_resize, if: :web_image?

  def safe_convert_to_jpg
    begin
      vips! { |builder| builder.convert(:jpg).saver(quality: QUALITY) }
    rescue => e
      Rails.logger.error "HEIC to JPEG conversion failed: #{e.message}"
      Sentry.capture_exception(e, extra: { type: "HEIC to JPEG conversion failed" })
      # Continue without conversion rather than failing entirely
    end
  end

  def safe_resize(*)
    begin
      resize_to_limit(MAX_WIDTH, MAX_HEIGHT, combine_options: { saver: { quality: QUALITY } })
    rescue => e
      Sentry.capture_exception(e, extra: { type: "Image resize failed" })
      # Continue without resizing rather than failing entirely
    end
  end

  def url(*args)
    if version_active?(:jpeg) && jpeg_stored?
      jpeg.url(*args)
    else
      super
    end
  end

  # Asking costs an S3 request, and a page can show a month of HEIC photos, so a yes is remembered.
  # A no isn't, as the JPEG may be on its way. The key is hashed because the path holds the user's image key.
  def jpeg_stored?
    key = "jpeg_version_stored/#{Digest::SHA256.hexdigest(jpeg.path.to_s)}"
    Rails.cache.fetch(key, expires_in: 30.days, skip_nil: true) { jpeg.file.exists? || nil }
  end

  def content_type_allowlist
    [%r{\Aimage/(?:png|jpe?g|gif|webp|heic|heif)(?:-sequence)?\z}]
  end

  # CarrierWave remote downloads are limited to objects this app stored.
  # Browser and email URLs are not fetched through this setter.
  def download!(uri, remote_headers = {})
    unless self.class.application_upload_url?(uri)
      raise CarrierWave::DownloadError, "remote image host is not an application upload"
    end

    super
  end

  def self.application_upload_url?(url)
    uri = URI.parse(url.to_s)
    return false unless uri.is_a?(URI::HTTP)

    host = uri.host.to_s.downcase
    return false if host.blank?
    return true if host == "d10r8m94hrfowu.cloudfront.net"

    bucket = fog_directory.to_s.downcase
    return false if bucket.blank?
    return true if host == "#{bucket}.s3.amazonaws.com"
    return true if host.match?(/\A#{Regexp.escape(bucket)}\.s3[.-][a-z0-9.-]*amazonaws\.com\z/)

    path = uri.path.to_s.delete_prefix("/")
    s3_host = host == "s3.amazonaws.com" || host.match?(/\As3[.-][a-z0-9.-]*amazonaws\.com\z/)
    s3_host && path.start_with?("#{bucket}/")
  rescue URI::InvalidURIError
    false
  end

  def web_image?(file)
    (
      !!(file.content_type =~ /^image\/(png|jpe?g|webp|gif|heic|heif)$/i) ||
      !!(file.filename =~ /\.(png|jpe?g|webp|gif|heic|heif)$/i)
    )
  end

  def heic_image?(new_file)
    # Detect HEIC/HEIF by MIME type or file extension on the original filename.
    # Avoid ActiveSupport blank? on Fog files — that calls exists? and HEADs S3.
    return false if new_file.nil?

    # A stored file's content type costs an S3 HEAD request, and this runs
    # every time a stored image's URL is built. Stored HEIC originals keep
    # their .heic/.heif name, so the extension below is enough for them.
    content_type = begin
      if new_file.is_a?(CarrierWave::Storage::Fog::File)
        ''
      elsif new_file.respond_to?(:content_type)
        new_file.content_type.to_s
      else
        ''
      end
    rescue StandardError
      ''
    end
    original_name = begin
      if new_file.respond_to?(:filename)
        new_file.filename.to_s
      elsif new_file.respond_to?(:path)
        File.basename(new_file.path.to_s)
      else
        ''
      end
    rescue StandardError
      ''
    end
    ext = File.extname(original_name).downcase
    content_type.in?(%w[image/heic image/heif]) || ext.in?(%w[.heic .heif])
  end

  # New uploads get 8 random characters in front of the original name
  # (k3x9q2mf-IMG_8880.jpeg), so one leaked photo URL doesn't make the user's
  # other photos guessable from the date and camera numbering. Stored photos
  # keep their names, since the image column already holds each one. The
  # prefix lives on the model for the whole upload, so the jpeg version
  # (jpeg_<filename>) gets the same one.
  def filename
    name = super
    return name if name.blank?

    "#{upload_prefix}-#{name}"
  end

  def store_dir
    store_dir_for(model.date)
  end

  # CarrierWave store paths include the entry date. When that date changes,
  # URLs point at a new key while the object remains under the old key unless
  # we move it. Call this before the new date is persisted.
  def relocate_between_dates!(from_date, to_date)
    return if from_date.blank? || to_date.blank?
    return if from_date.to_date == to_date.to_date

    filename = model.read_attribute(mounted_as).presence
    return if filename.blank?

    old_dir = store_dir_for(from_date)
    new_dir = store_dir_for(to_date)

    filenames_to_move(filename).each do |name|
      move_stored_key!("#{old_dir}/#{name}", "#{new_dir}/#{name}")
    end
  end

  def store_dir_for(date)
    add_dev = "/development" unless Rails.env.production?
    "uploads#{add_dev}/#{model.user.image_key}/#{date.strftime('%Y-%m-%d')}"
  end

  private

  def upload_prefix
    ivar = :"@#{mounted_as}_upload_prefix"
    model.instance_variable_get(ivar) ||
      model.instance_variable_set(ivar, SecureRandom.alphanumeric(8, chars: User::KEY_CHARACTERS))
  end

  def filenames_to_move(filename)
    names = [filename]
    # CarrierWave stores versions as "#{version_name}_#{parent_filename}" in the
    # same directory (e.g. jpeg_photo.heic for HEIC conversions).
    versions.each_key do |version_name|
      names << "#{version_name}_#{filename}"
    end
    names.uniq
  end

  def move_stored_key!(old_key, new_key)
    return if old_key == new_key

    storage = CarrierWave::Storage::Fog.new(self)
    old_file = CarrierWave::Storage::Fog::File.new(self, storage, old_key)
    return unless old_file.exists?

    old_file.copy_to(new_key)
    old_file.delete
  rescue => e
    Rails.logger.error("Failed to relocate image from #{old_key} to #{new_key}: #{e.message}")
    Sentry.capture_exception(e, extra: { type: "Image relocate failed", old_key: old_key, new_key: new_key, entry_id: model.id })
    raise
  end
end
