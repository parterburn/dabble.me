# frozen_string_literal: true

# Where a web sign-up came from. The first page a signed-out visitor opens says so: a ?ref= or
# utm_source on the link, or else the site it was on (the Referer header). That waits in a
# first-party cookie (ApplicationController#remember_sign_up_source) until the account is made,
# then goes on it: users.referrer (the source, "google"), signup_campaign and signup_landing_page.
#
# The first source wins, except that a visit from nowhere in particular ("direct") gives way to
# a later one that names a source. Nothing here identifies the visitor: a source is a site's
# name, never the page they were on, and a landing page is a route ("/gift/:code"), never the
# address itself, which can hold a token.
#
# The iOS app can't tell where its sign-ups came from (the App Store doesn't say), so theirs has
# no referrer and Admin Stats counts them as the app (CHANNEL_SQL).
class SignUpSource
  COOKIE = :sign_up_source
  LIFETIME = 30.days
  DIRECT = "direct"
  MAX_LENGTH = 60

  # The same source under its many names: hosts, link shorteners, Android apps and utm tags.
  # Anything else keeps its own host or tag.
  NAMES = {
    "email" => /\A(mail\.google|outlook\.(live|office|office365)|mail\.yahoo|mail\.proton)\.(com|me)\z|\Acom\.google\.android\.gm\z/,
    "google" => /\Agoogle(\.[a-z]{2,3}(\.[a-z]{2})?)?\z|\Acom\.google\.android\.googlequicksearchbox\z/,
    "gemini" => /\Agemini\.google\.com\z/,
    "bing" => /(\A|\.)bing\.com\z/,
    "duckduckgo" => /(\A|\.)duckduckgo\.com\z/,
    "yahoo" => /(\A|\.)search\.yahoo\.com\z/,
    "chatgpt" => /\A(chatgpt|chat\.openai)\.com\z/,
    "claude" => /\Aclaude\.(ai|com)\z/,
    "perplexity" => /(\A|\.)perplexity\.ai\z/,
    "x" => /\A((mobile\.)?twitter\.com|x\.com|t\.co|twitter|com\.twitter\.android)\z/,
    "facebook" => /(\A|\.)facebook\.com\z/,
    "instagram" => /(\A|\.)instagram\.com\z/,
    "threads" => /(\A|\.)threads\.(net|com)\z/,
    "linkedin" => /(\A|\.)linkedin\.com\z|\Alnkd\.in\z|\Acom\.linkedin\.android\z/,
    "reddit" => /(\A|\.)reddit\.com\z|\Acom\.reddit\.frontpage\z/,
    "hackernews" => /\Anews\.ycombinator\.com\z/,
    "producthunt" => /(\A|\.)producthunt\.com\z/,
    "youtube" => /(\A|\.)youtube\.com\z|\Ayoutu\.be\z/,
    "github" => /\Agithub\.com\z/
  }.freeze

  NOT_RECORDED = "Not recorded"
  # What Admin Stats and the daily snapshot group accounts by.
  CHANNEL_SQL = <<~SQL.squish.freeze
    CASE
      WHEN NULLIF(users.referrer, '') IS NOT NULL THEN users.referrer
      WHEN users.signup_platform = 'ios_app' THEN 'iOS app'
      WHEN users.signup_platform = 'android_app' THEN 'Android app'
      ELSE '#{NOT_RECORDED}'
    END
  SQL

  attr_reader :source, :campaign, :landing_page

  def self.from_request(request)
    params = request.query_parameters
    source = clean(params["ref"]) || clean(params["utm_source"]) || referring_site(request)
    new(source: source || DIRECT, campaign: tag(params["utm_campaign"]), landing_page: route(request))
  end

  # The visit remembered in this browser, or nil.
  def self.load(cookies)
    data = JSON.parse(cookies.encrypted[COOKIE].presence || "null")
    new(**data.symbolize_keys.slice(:source, :campaign, :landing_page)) if data.is_a?(Hash) && data["source"].present?
  rescue JSON::ParserError
    nil
  end

  def self.remember(request, cookies)
    remembered = load(cookies)
    return if remembered && !remembered.direct?

    visit = from_request(request)
    return if remembered && visit.direct?

    cookies.encrypted[COOKIE] = {
      value: visit.to_json, expires: LIFETIME, httponly: true, same_site: :lax, secure: request.ssl?
    }
  end

  # On a new account, before its first save. A browser that kept no cookie can still name a
  # source on the sign-up request itself; otherwise nothing is recorded.
  def self.set(user, request, cookies)
    visit = load(cookies)
    if visit.nil?
      visit = from_request(request)
      return if visit.direct?

      visit = new(source: visit.source, campaign: visit.campaign)
    end

    user.referrer = visit.source
    user.signup_campaign = visit.campaign
    user.signup_landing_page = visit.landing_page
  end

  # "www.google.co.uk" and "google" are both "google".
  def self.clean(value)
    name = tag(value)&.delete_prefix("www.")
    return if name.blank?

    NAMES.find { |_, pattern| name.match?(pattern) }&.first || name
  end

  # A link's own tag, cut down to plain characters: anyone can put anything in a link.
  def self.tag(value)
    return unless value.is_a?(String)

    value.scrub("").strip.downcase.gsub(/[^a-z0-9._-]+/, "-").first(MAX_LENGTH).delete_prefix("-").presence
  end

  # The other site that sent this visit, or nil when it was one of ours or didn't say.
  def self.referring_site(request)
    host = URI.parse(request.referer.to_s).host&.downcase
    return if host.blank? || ours?(host, request)

    clean(host)
  rescue URI::InvalidURIError
    nil
  end

  def self.ours?(host, request)
    [request.host, ENV.fetch("MAIN_DOMAIN", nil)].compact_blank.any? do |own|
      host == own || host.end_with?(".#{own.delete_prefix('www.')}")
    end
  end

  def self.route(request)
    request.route_uri_pattern&.delete_suffix("(.:format)")
  end

  private_class_method :clean, :tag, :referring_site, :ours?, :route

  def initialize(source:, campaign: nil, landing_page: nil)
    @source = source
    @campaign = campaign
    @landing_page = landing_page
  end

  def direct?
    source == DIRECT
  end

  def to_json(*)
    { source: source, campaign: campaign, landing_page: landing_page }.compact.to_json
  end
end
