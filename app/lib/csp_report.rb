# frozen_string_literal: true

# One browser's report of something the content security policy would have blocked, cut down to what
# is safe to keep and sent to Sentry (CspReportsController).
#
# A report names the page's full address, which can hold search words or a sign-in token, and the
# full address of what was blocked. Neither is kept: only the page's route ("entries#show"), the
# blocked site, and the script it came from when that is one of ours.
#
# Anyone can post a report, and one mistake in the policy makes every page view send some, so each
# problem goes to Sentry PER_PROBLEM times a day at most, and all of them together PER_DAY times.
class CspReport
  PATH = "/csp_reports"
  MAX_BYTES = 16.kilobytes
  PER_PROBLEM = 3
  PER_DAY = 50

  DIRECTIVES = %w[
    base-uri connect-src default-src font-src form-action frame-ancestors frame-src img-src manifest-src
    media-src object-src script-src script-src-attr script-src-elem style-src style-src-attr
    style-src-elem worker-src
  ].freeze
  KEYWORDS = %w[inline eval wasm-eval self data blob].freeze
  # Browser extensions add their own scripts and styles to pages. Nothing here to fix. Reports often
  # name only the scheme ("chrome-extension").
  EXTENSION = /\A(?:[a-z-]*extension|webkit-masked-url)(?::|\z)/i
  HOST = /\A[a-z0-9.-]{1,253}\z/i
  OUR_SCRIPT = %r{\A/(?:assets/)?[\w.-]+\.js\z}

  # json: the request's body. host: ours, so a report about a page anywhere else is dropped.
  def self.parse(json, host:)
    fields = JSON.parse(json)
    fields = fields["csp-report"] if fields.is_a?(Hash)
    report = new(fields, host: host) if fields.is_a?(Hash)
    report if report&.useful?
  rescue JSON::ParserError, EncodingError
    nil
  end

  def initialize(fields, host:)
    @fields = fields
    @host = host
  end

  def useful?
    directive.present? && uri("document-uri")&.host == @host &&
      [value("blocked-uri"), value("source-file")].none? { |address| address.match?(EXTENSION) } &&
      !added_by_browser?
  end

  def deliver
    # Asked first, so that made-up reports don't go on filling the cache with counts of their own.
    return if Rails.cache.read(tally_key("all"), raw: true).to_i >= PER_DAY
    return unless tally("problem:#{Digest::SHA256.hexdigest(details.to_json)}").between?(1, PER_PROBLEM)

    today = tally("all")
    return unless today.between?(1, PER_DAY)

    Sentry.with_scope do |scope|
      # Without the request: its Referer is the page's full address.
      scope.clear
      # The day's last one says so: what came after it was dropped.
      scope.set_tags(csp_directive: directive, csp_blocked: blocked, csp_daily_limit_reached: today == PER_DAY)
      scope.set_extras(details)
      scope.set_fingerprint(["csp", directive, blocked])
      Sentry.capture_message("Content security policy: #{directive} would block #{blocked}", level: :info)
    end
  end

  def details
    @details ||= { directive: directive, blocked: blocked, page: page, source: source }
  end

  private

  # An inline script with no file to its name was put there by an extension, a link scanner or some
  # other tool. For one of ours, the browser names the page or the script that added it.
  def added_by_browser?
    value("blocked-uri") == "inline" && value("source-file").blank?
  end

  def directive
    name = value("effective-directive").presence || value("violated-directive")
    name = name.split.first
    name if DIRECTIVES.include?(name)
  end

  # "inline", or the site ("https://example.com") without the rest of the address.
  def blocked
    address = value("blocked-uri")
    return address if KEYWORDS.include?(address)

    blocked = uri("blocked-uri")
    return "other" unless blocked&.scheme&.match?(/\A(?:https?|wss?)\z/i) && blocked.host&.match?(HOST)

    "#{blocked.scheme}://#{blocked.host}".downcase
  end

  # The controller and action, as in the logs. Addresses hold dates, search words and tokens.
  def page
    route = Rails.application.routes.recognize_path(uri("document-uri").path)
    route.values_at(:controller, :action).join("#")
  rescue StandardError
    # A redirect, an engine, or an admin page (its routes ask who's signed in).
    "unknown"
  end

  # Our own script and line, "the page" for an inline one, or the other site.
  def source
    file = uri("source-file")
    return if file&.host.blank?
    return "another site" unless file.host == @host

    name = file.path.match?(OUR_SCRIPT) ? file.path : "the page"
    "#{name}:#{value('line-number')[/\A\d{1,9}\z/].to_i}"
  end

  # Today's count in the cache, with this one; 0 when the cache is down, and then nothing is sent.
  def tally(name)
    Rails.cache.increment(tally_key(name), 1, expires_in: 1.day).to_i
  end

  def tally_key(name)
    "csp-reports:#{Date.current}:#{name}"
  end

  # As text, whatever was posted.
  def value(name)
    @fields[name].to_s.dup.force_encoding(Encoding::UTF_8).scrub
  end

  def uri(name)
    URI.parse(value(name))
  rescue URI::Error
    nil
  end
end
