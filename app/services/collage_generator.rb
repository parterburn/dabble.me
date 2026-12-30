require "net/http"
require "uri"

# Builds a JPEG collage from a list of image URLs using libvips.
#
# Layout: a "justified rows" gallery (the Flickr / Google Photos approach). A
# per-count "row plan" (see ROW_PLANS + `row_plan`) decides how many tiles land
# in each row, then every tile in a row keeps its EXACT aspect ratio while the
# whole row is scaled to one shared HEIGHT chosen so the row fills the canvas
# width edge-to-edge. Because the height is solved from the photos' real aspect
# ratios — height = available_width / sum(aspect_ratios) — there is no cropping
# and no letterbox padding inside a row: a portrait sitting next to a landscape
# simply renders narrower at the same height instead of being matted with big
# white margins. Rows can differ in height (that's the organic, gap-free look),
# and canvas WIDTH stays fixed at @size while HEIGHT floats with the content.
# For fixed row plans (e.g. eight photos → two rows of four), input order is
# re-sorted by aspect ratio so each row groups similar orientations. White SHIM
# separates tiles, and nothing goes around them: a white edge would set the photo
# in from the words beside it, and frame it on a dark screen. A pathologically
# tall row (e.g. a lone portrait) is capped via MAX_ROW_HEIGHT_RATIO and then
# centered. Duplicate URLs are collapsed.
class CollageGenerator
  # The photo an entry already has couldn't be read. A collage without it would replace it for good.
  class KeptPhotoUnavailable < StandardError; end

  MAX_IMAGES = 8
  DEFAULT_SIZE = ImageUploader::MAX_WIDTH
  JPEG_QUALITY = ImageUploader::QUALITY
  HTTP_OPEN_TIMEOUT = 15
  HTTP_READ_TIMEOUT = 60
  MAX_REDIRECTS = 5
  # One refetch is enough to absorb the typical failure mode — S3 just-PUT
  # consistency lag or a flaky proxy truncating the body. More than one is
  # mostly wasted work on genuinely corrupt objects.
  MAX_TRUNCATION_RETRIES = 1
  TRUNCATION_RETRY_DELAY = 1 # seconds

  # Gutter (px) between tiles, at DEFAULT_SIZE. White.
  SHIM = 12
  BACKGROUND = [255, 255, 255].freeze

  # Hand-tuned row breakdowns that fill the grid completely (no empty cells).
  # Each entry is the list of tiles-per-row. N=2 and N=3 are picked dynamically
  # based on input orientation (see `row_plan`). For N > 9 we fall back to a
  # square-ish auto grid.
  ROW_PLANS = {
    1 => [1],
    4 => [2, 2],
    5 => [2, 3],
    6 => [3, 3],
    7 => [3, 4],
    8 => [4, 4],
    9 => [3, 3, 3]
  }.freeze

  # Upper bound on a justified row's height, as a multiple of the canvas
  # width. A row of mostly-portrait photos (small aspect-ratio sum) would
  # otherwise solve to an enormous height; we cap it and center the row instead.
  # We only ever cap DOWN — capping a height up would widen tiles past the
  # canvas and reintroduce cropping, which we never want.
  MAX_ROW_HEIGHT_RATIO = 1.0

  # Largest source image we'll touch, by the width x height in its header.
  # A tiny file can declare enormous dimensions (an 804-byte JPEG claiming
  # 30000x30000 needs 2.7 GB to decode in full), so we check the header before
  # decoding any pixels. 100 MP clears every phone's default output (48 MP
  # iPhone, 50 MP Pixel) with room to spare.
  MAX_SOURCE_PIXELS = 100_000_000

  # Downloads one image with the collage's safety checks: public hosts only,
  # bounded redirects. Returns the bytes, or nil.
  def self.fetch(url)
    new(urls: []).send(:fetch_bytes, url)
  end

  # New photos the last #tempfile left out because they couldn't be read.
  attr_reader :skipped

  # keep: photos that must not be lost, such as the one already on the entry, which the
  # collage will replace. They are added on top of MAX_IMAGES, and #tempfile raises if
  # one can't be read.
  def initialize(urls:, keep: nil, size: DEFAULT_SIZE, user: nil, allow_local_paths: false)
    @keep = Array(keep).compact_blank.uniq
    @urls = (Array(urls).compact_blank.uniq - @keep).first(MAX_IMAGES) + @keep
    @skipped = 0
    @size = size
    @user = user
    @allow_local_paths = allow_local_paths
  end

  # Builds the collage and returns a Tempfile. Caller must close/unlink.
  # Returns nil if no usable source images. Raises KeptPhotoUnavailable (see #initialize).
  def tempfile
    return nil if @urls.empty?

    images = @urls.filter_map { |url| load_image(url) || skip(url) }
    return nil if images.empty?

    grid = build_grid(images)

    tf = Tempfile.new(["collage", ".jpg"])
    tf.binmode
    grid.jpegsave(tf.path, Q: JPEG_QUALITY, strip: true)
    tf.rewind
    tf
  rescue KeptPhotoUnavailable
    raise
  rescue StandardError => e
    Sentry.capture_exception(e, extra: { url_count: @urls.size })
    nil
  end

  # Builds the collage, uploads the JPEG under uploads/tmp/ on S3, and returns
  # its public URL. Callers must copy the image elsewhere; tmp objects expire.
  # Returns nil on failure. Raises KeptPhotoUnavailable (see #initialize).
  def tmp_s3_url
    tf = tempfile
    return nil unless tf

    add_dev = "/development" unless Rails.env.production?
    user_segment = @user ? "#{@user.id}/" : ""
    folder = "uploads#{add_dev}/tmp/#{user_segment}collages/#{Date.today.strftime('%Y-%m-%d')}/"
    file_key = "#{folder}#{SecureRandom.uuid}.jpg"
    UploadToS3.new(file_key: file_key, body: File.binread(tf.path)).call.public_url
  ensure
    tf&.close
    begin
      tf&.unlink
    rescue StandardError
      nil
    end
  end

  private

  def skip(url)
    raise KeptPhotoUnavailable, "A photo that has to be kept couldn't be loaded" if @keep.include?(url)

    @skipped += 1
    nil
  end

  def build_grid(images)
    plan = row_plan(images)
    images = reorder_images_for_aspect_rows(images, plan)

    idx = 0
    rows = plan.map do |cols|
      row_imgs = images[idx, cols]
      idx += cols
      build_justified_row(row_imgs, @size)
    end

    # Rounding leaves the full rows a pixel or two apart. Trim them to the narrowest for straight edges.
    full = rows.map(&:width).select { |width| width > @size - SHIM }.min
    rows.map! { |row| full && row.width > full ? row.crop(0, 0, full, row.height) : row }

    # Stack rows vertically, centering any capped (narrower-than-canvas) row.
    join_images(rows, :vertical)
  end

  # One justified row: every tile keeps its true aspect ratio and the row is
  # scaled to a single shared height so its tiles + inter-tile shims fill
  # `width` exactly. Solving the row height this way is what removes both the
  # cropping and the letterbox whitespace of the old per-cell layout.
  #
  #   total_w = Σ(aspect_i · h) + (cols - 1)·SHIM = width
  #   ⇒ h = (width - (cols - 1)·SHIM) / Σ(aspect_i)
  #
  # We only cap the height DOWN (MAX_ROW_HEIGHT_RATIO): capping up would push
  # tile widths past the canvas edge and force a crop. A capped row is narrower
  # than the canvas and gets centered when the rows are joined.
  def build_justified_row(images, width)
    cols = images.size
    avail_w = width - ((cols - 1) * SHIM)
    sum_aspect = images.sum { |img| aspect_ratio(img) }
    sum_aspect = 1.0 if sum_aspect <= 0

    row_h = (avail_w / sum_aspect).round
    row_h = [row_h, (width * MAX_ROW_HEIGHT_RATIO).round].min
    row_h = [row_h, 1].max

    tiles = images.map { |img| scale_to_height(img, row_h) }
    join_images(tiles, :horizontal)
  end

  # Join images edge-to-edge with a white SHIM gutter between them. We use
  # pairwise `join` rather than `arrayjoin` on purpose: arrayjoin sizes every
  # cell to the largest image (re-introducing pillarbox whitespace around a
  # narrow portrait), whereas `join` honors each tile's real width/height.
  # `align: :centre` keeps tiles centered on the cross axis; with `expand` the
  # shorter image is padded with `background` rather than cropped.
  def join_images(images, direction)
    images.reduce do |acc, img|
      acc.join(img, direction, expand: true, shim: SHIM, background: BACKGROUND, align: :centre)
    end
  end

  def aspect_ratio(image)
    return 1.0 if image.width < 1 || image.height < 1

    image.width.to_f / image.height
  end

  # How many tiles each row should contain, summing to `images.size`.
  #
  # N=2 and N=3 are orientation-aware because those are the common counts
  # where a naive plan produces dramatic blank padding on our fixed-width,
  # adaptive-height canvas:
  #   - 2 landscapes  → stacked [1, 1]       (two rows of 1 full-width landscape)
  #   - 2 portraits   → side-by-side [2]     (one row of two half-width portraits)
  #   - 3 landscapes  → hero + pair [1, 2]   (near-square: 1 big on top, 2 below)
  #   - 3 portraits   → row-of-three [3]     (already near-square at adaptive height)
  # For N > 9 we fall back to a square-ish auto grid.
  def row_plan(images)
    n = images.size

    if n == 2
      return [1, 1] if images.all? { |img| img.width > img.height }
      return [2]
    end

    if n == 3
      return [1, 2] if images.all? { |img| img.width > img.height }
      return [3]
    end

    return ROW_PLANS[n] if ROW_PLANS.key?(n)

    cols = Math.sqrt(n).ceil
    rows = (n.to_f / cols).ceil
    per_row = Array.new(rows, cols)
    remainder = (cols * rows) - n
    per_row[-1] -= remainder if remainder.positive?
    per_row
  end

  # Sort by width/height (landscape-heavy → portrait-heavy) then assign
  # consecutive runs to each row in `plan`. That way a [4,4] collage with four
  # of each orientation tends to get one landscape row and one portrait row
  # instead of four mixed cells per row sharing a single compromised height.
  def reorder_images_for_aspect_rows(images, plan)
    return images if images.size <= 1 || plan.blank?

    sorted = images.sort_by { |img| -(img.width.to_f / img.height) }
    out = []
    idx = 0
    plan.each do |cols|
      slice = sorted[idx, cols]
      out.concat(slice) if slice
      idx += cols
    end
    out
  end

  # Resize the image to an exact target height, preserving aspect ratio. No
  # cropping and no padding: width simply follows from the height. Because the
  # scale factor is height/ih, every tile in a row lands on the same integer
  # height, so they line up cleanly when joined across.
  def scale_to_height(image, target_h)
    iw = image.width
    ih = image.height
    raise Vips::Error, 'zero-sized collage source' if iw < 1 || ih < 1

    scaled = image.resize(target_h.to_f / ih)

    # Composite alpha before any joins — libvips requires background vectors to
    # match band count (HEIC often decodes as RGBA; joining with [255,255,255]
    # errors as "linear: vector must have 1 or 4 elements"). CMYK etc. must be
    # sRGB too.
    scaled = scaled.flatten(background: BACKGROUND) if scaled.has_alpha?
    scaled.colourspace(:srgb).cast(:uchar)
  end

  def load_image(url)
    data = fetch_bytes(url)
    return nil unless data
    return nil if oversized?(data, url)

    img = decode_image(data)
    # `thumbnail_buffer` can succeed lazily then fail mid-pipeline (truncated
    # HEIC, seek errors). Materialize while we still know the URL for logging.
    # This is cheap now: the image is already no bigger than the canvas.
    img.copy_memory
  rescue Vips::Error => e
    Sentry.capture_exception(e, extra: { url: sanitize_url(url) })
    nil
  end

  # Reads only the header (libvips opens lazily) and refuses images whose
  # declared pixel count is over MAX_SOURCE_PIXELS.
  def oversized?(data, url)
    header = Vips::Image.new_from_buffer(data, "")
    pixels = header.width.to_i * header.height.to_i
    return false if pixels <= MAX_SOURCE_PIXELS

    Rails.logger.warn("[CollageGenerator] skipping #{header.width}x#{header.height} source: #{sanitize_url(url)}")
    true
  end

  # Decode straight to canvas size. No tile is ever wider or taller than
  # @size, so nothing is lost, and libvips shrinks on load (JPEG, WebP, HEIC)
  # instead of materializing every source pixel. Up to eight full-resolution
  # phone photos used to sit in memory at once here.
  #
  # `thumbnail` also applies EXIF orientation (phone photos often store pixels
  # on their side), so the result is upright.
  #
  # fail_on=none tolerates truncated or partly corrupt scans rather than
  # blowing up the whole collage. A single bad tile in one source image was
  # killing the entire pipeline in production, e.g.
  #   (process:xxx): VIPS-WARNING **: error in tile 0 x 4448
  # which happens when an S3 tmp upload hasn't fully propagated or a proxy cut
  # the body short. libvips returns the decoded portion instead.
  def decode_image(data)
    Vips::Image.thumbnail_buffer(data, @size, height: @size, size: :down, option_string: "fail_on=none")
  end

  # Local paths are Day One imports. Everything else goes through
  # SafeRemoteFetch, which refuses private hosts and re-checks every redirect.
  # URLs with embedded credentials are refused.
  #
  # When the server sends a Content-Length header and the received body is
  # shorter, we treat the response as truncated and retry once after a short
  # delay — this is the common S3 read-after-write race when a browser has
  # only just finished PUTting the tmp object. Without this, we hand a
  # half-baked JPEG to libvips and it errors mid-decode.
  def fetch_bytes(url, _redirects_left = MAX_REDIRECTS, truncation_retries_left = MAX_TRUNCATION_RETRIES)
    return nil if url.blank?

    local_path = local_image_path(url)
    if local_path
      return nil unless @allow_local_paths

      return File.binread(local_path) if File.file?(local_path)

      return nil
    end

    # Malformed strings (e.g. internal sentinels like "mailgun_collage:…") are
    # a caller-contract problem. Skip the tile instead of paging Sentry.
    return nil unless SafeRemoteFetch.parse_http_uri(url)

    result = SafeRemoteFetch.fetch(
      url,
      open_timeout: HTTP_OPEN_TIMEOUT,
      read_timeout: HTTP_READ_TIMEOUT,
      redirects_left: MAX_REDIRECTS
    )
    return nil unless result.ok?

    body = result.body
    expected = result.content_length
    if expected && expected.positive? && body.to_s.bytesize != expected
      if truncation_retries_left.positive?
        sleep TRUNCATION_RETRY_DELAY
        return fetch_bytes(url, MAX_REDIRECTS, truncation_retries_left - 1)
      end
      Sentry.capture_message(
        "Truncated response in CollageGenerator#fetch_bytes",
        level: :warning,
        extra: { url: sanitize_url(url), expected: expected, received: body.to_s.bytesize }
      )
      return nil
    end
    body
  rescue StandardError => e
    Sentry.capture_exception(e, extra: { url: sanitize_url(url) })
    nil
  end

  def local_image_path(url)
    path = url.to_s
    if path.start_with?("file://")
      path = path.delete_prefix("file://")
    end
    return nil unless path.start_with?("/")
    return nil if path.include?("\0")

    path
  end

  def sanitize_url(url)
    url.to_s.gsub(%r{//[^/@]+@}, "//***@")[0, 200]
  end

  def safe_remote_uri?(uri)
    SafeRemoteFetch.public_host?(uri)
  end
end
