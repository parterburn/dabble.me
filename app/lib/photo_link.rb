# frozen_string_literal: true

require "openssl"

# Puts an expiry on the address of a stored photo: a CloudFront signed URL (canned policy).
# Until PHOTO_LINK_KEY_ID and PHOTO_LINK_PRIVATE_KEY are both set, links are left as they are.
#
#   PhotoLink.sign("https://….cloudfront.net/key/2026-01-02/lake.jpg", expires: :email)
module PhotoLink
  # How long a link lasts once its calendar month has ended. Web, app and email photos are
  # resized by Cloudflare, which counts (and caps) each different source address once a calendar
  # month, so a photo keeps one address per kind of link for the whole month.
  AFTER_MONTH_END = { app: 7.days, email: 3.months }.freeze
  # Links handed to a connected AI app aren't resized, so these just run from now.
  FROM_NOW = { ai: 1.hour }.freeze

  class << self
    def configured?
      key_id.present? && private_key.present?
    end

    # An RSA (PKCS #1) signature is the same each time, which keeps the address the same too.
    def sign(url, expires: :app)
      return url if url.blank? || !configured?

      at = expires_at(expires).to_i
      policy = %({"Statement":[{"Resource":"#{url}","Condition":{"DateLessThan":{"AWS:EpochTime":#{at}}}}]})
      signature = Base64.strict_encode64(private_key.sign("SHA1", policy)).tr("+=/", "-_~")
      "#{url}?Expires=#{at}&Signature=#{signature}&Key-Pair-Id=#{key_id}"
    end

    # A signed address as it was before signing, for keeping.
    def unsigned(url)
      url.to_s.sub(/\?Expires=\d+&Signature=[^&]+&Key-Pair-Id=\w+\z/, "")
    end

    def expires_at(kind)
      return FROM_NOW[kind].from_now if FROM_NOW.key?(kind)

      Time.current.utc.beginning_of_month.next_month + AFTER_MONTH_END.fetch(kind)
    end

    # For the cache key of any fragment that holds a photo link: changes when the links do.
    def cache_stamp
      "#{key_id}-#{expires_at(:app).to_i}" if configured?
    end

    private

    def key_id
      ENV["PHOTO_LINK_KEY_ID"].to_s.strip.presence
    end

    # The RSA key as a PEM (its line breaks may be written "\n"), or as one line of Base64 (easier to paste). A key that can't be read
    # is reported once and leaves links unsigned, rather than breaking every page with a photo.
    def private_key
      value = ENV["PHOTO_LINK_PRIVATE_KEY"].to_s.strip
      return if value.empty?
      return @private_key if @private_key_source == value

      @private_key = read_key(value)
      @private_key_source = value
      @private_key
    end

    def read_key(value)
      key = OpenSSL::PKey::RSA.new(value.start_with?("-----") ? value.gsub('\\n', "\n") : Base64.decode64(value))
      raise OpenSSL::PKey::RSAError, "not a private key" unless key.private?

      key
    rescue OpenSSL::PKey::PKeyError
      Sentry.capture_message("PHOTO_LINK_PRIVATE_KEY is not an RSA private key; photo links are unsigned", level: :error)
      nil
    end
  end
end
