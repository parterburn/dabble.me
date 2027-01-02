# frozen_string_literal: true

require "uri"

# Removes credentials and private journal content from Sentry payloads before upload.
# Complements Rails filter_parameters (logs).
module SentrySensitiveScrubber
  FILTERED = "[FILTERED]"

  # Whole sets of values a request or a job was given. Any of them can hold journal text, a
  # search or a sign-in code under a name no list foresaw, so none of them is sent.
  DROPPED_KEYS = %w[params args arguments jobstr request cache.key].freeze

  # The same, in what sentry-rails records about a request, a redirect or the cache.
  DROPPED_BREADCRUMB_KEYS = %w[path location key query].freeze
  DROPPED_SPAN_KEYS = %w[path].freeze

  SENSITIVE_PARAM_KEYS = %w[
    access_token
    password
    current_password
    password_confirmation
    otp_attempt
    otp_code
    code
    email_code
    code_verifier
    user_key
    image_key
    recipient
    recipient_key
    setup_token
    passkey_setup_token
    challenge_token
    signed_transaction
    signedpayload
    signedtransactioninfo
    signedrenewalinfo
    push_reminder
  ].freeze

  # Journal entry text / inbound email payloads — never send to Sentry.
  PRIVATE_CONTENT_KEYS = %w[
    body
    raw_body
    html
    stripped_html
    original_email_body
    original_email
    text_body
    body-plain
    body-html
    stripped-html
    stripped-text
    stripped-signature
    message-headers
    subject
    entry
    added
    document
    entry_template
    entry_templates
    template_name
    gift_code
    first_name
    last_name
    tracks
    term
    q
    query
    all
    return_to
    past_filter
    tag
    hashtag
    image_base64
    image_url
  ].freeze

  # One name=value pair in an address (a request's, its Referer, or a redirect's).
  QUERY_PAIR = /([?&;])([^=?&#;\s"']{1,100})=([^&#\s"']+)/
  MAX_NESTED_QUERIES = 3
  SECRET_IN_NAME = /token|secret|code|key|passw|signature|auth/i

  # Secrets that sit in a path: a gift's code, an export's token, and the posting address in
  # settings links emailed before November 2026.
  SECRET_IN_PATH = %r{(/(?:gift|exports|settings)/)(?!(?:mcp|daily-reminder|templates|delete-account|plan-renewal|posting-address)(?:[/?#.\s"']|\z))[^/?#\s"']+}i

  # Where a phone gets its daily reminder (PushReminder), as sentry-ruby records each request we make.
  PUSH_ADDRESS = %r{(https://(?:fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com)/)[^\s"']+}i

  # Where a stored photo lives, as a link or a storage key. A photo's address is the photo.
  PHOTO_ADDRESS = %r{\buploads/[^\s"']+}i

  module_function

  def scrub_event!(event)
    case event
    when Sentry::ErrorEvent
      scrub_error_event!(event)
    when Sentry::TransactionEvent
      scrub_transaction_event!(event)
    end
    event
  end

  def scrub_error_event!(event)
    scrub_shared!(event)
    event.message = scrub_string(event.message) if event.message.present?

    event.exception&.values&.each do |single|
      single.value = scrub_string(single.value) if single.value.present?
    end
  end

  def scrub_transaction_event!(event)
    scrub_shared!(event)
    event.spans = event.spans&.map { |span| span.is_a?(Hash) ? scrub_span(span) : span }
  end

  # What error events and transactions both carry.
  def scrub_shared!(event)
    event.extra = scrub_value(event.extra) if event.extra.present?
    event.contexts = scrub_contexts(event.contexts) if event.contexts.present?
    event.transaction = scrub_string(event.transaction) if event.transaction.present?

    scrub_request!(event.request) if event.request

    event.breadcrumbs&.each do |crumb|
      crumb.data = scrub_value(without(crumb.data, DROPPED_BREADCRUMB_KEYS)) if crumb.data.present?
      crumb.message = scrub_string(crumb.message) if crumb.message.present?
    end
  end

  def scrub_contexts(contexts)
    contexts.to_h { |name, context| [name, name.to_s == "trace" ? scrub_span(context) : scrub_value(context)] }
  end

  def scrub_span(span)
    return scrub_value(span) unless span.is_a?(Hash)

    scrub_value(span.to_h { |key, value| [key, key.to_s == "data" ? without(value, DROPPED_SPAN_KEYS) : value] })
  end

  def scrub_request!(req)
    req.url = scrub_string(req.url) if req.url.present?
    req.query_string = scrub_query_string(req.query_string) if req.query_string.present?
    req.data = FILTERED if req.data.present?
    req.cookies = nil if req.cookies.present?

    return if req.headers.blank?

    req.headers.each do |key, val|
      next if val.blank?

      req.headers[key] = scrub_header(key.to_s.downcase, val)
    end
  end

  def scrub_header(name, val)
    return scrub_authorization_header(val) if name == "authorization"
    return FILTERED if name.match?(SECRET_IN_NAME) || name.include?("jwt")

    scrub_string(val)
  end

  def scrub_value(obj)
    case obj
    when Hash
      without(obj, DROPPED_KEYS).to_h do |k, v|
        [k, sensitive_param_key?(k.to_s.downcase, v) ? FILTERED : scrub_value(v)]
      end
    when Array
      obj.map { |v| scrub_value(v) }
    when String
      scrub_string(obj)
    else
      obj
    end
  end

  def without(obj, keys)
    obj.is_a?(Hash) ? obj.reject { |key, _| keys.include?(key.to_s.downcase) } : obj
  end

  def scrub_string(str)
    return str unless str.is_a?(String)

    out = str.valid_encoding? ? str.dup : str.scrub
    out.gsub!(/Bearer\s+\S+/i, "Bearer #{FILTERED}")
    out = scrub_query_pairs(out)
    out.gsub!(SECRET_IN_PATH, "\\1#{FILTERED}")
    out.gsub!(PUSH_ADDRESS, "\\1#{FILTERED}")
    out.gsub!(PHOTO_ADDRESS, "uploads/#{FILTERED}")
    out.gsub!(%r{(https?://)[^/@\s]+@}i, "\\1#{FILTERED}@")
    out
  end

  def scrub_query_pairs(str, depth = 0)
    str.gsub(QUERY_PAIR) do
      lead, name, value = Regexp.last_match.captures
      "#{lead}#{name}=#{sensitive_query_name?(name) ? FILTERED : scrub_nested_query(value, depth)}"
    end
  end

  # An address inside a value (`?next=/page?token=…`). Past a few levels the rest is left out.
  def scrub_nested_query(value, depth)
    return value unless value.include?("?")
    return FILTERED if depth >= MAX_NESTED_QUERIES

    scrub_query_pairs(value, depth + 1)
  end

  def scrub_query_string(qs)
    return scrub_value(qs) unless qs.is_a?(String)

    scrub_string("?#{qs}").delete_prefix("?")
  end

  def scrub_authorization_header(val)
    return val if val.blank?

    scrub_string(val.to_s)
  end

  # `search%5Bterm%5D` and `all[]` count by each of their parts.
  def sensitive_query_name?(name)
    decoded = URI.decode_www_form_component(name).scrub.downcase
    decoded.match?(SECRET_IN_NAME) || decoded.split(/[\[\]]+/).any? { |part| sensitive_param_key?(part) }
  rescue ArgumentError
    true
  end

  def sensitive_param_key?(key_s, value = nil)
    return false if key_s == "entry" && value.is_a?(Hash)

    SENSITIVE_PARAM_KEYS.include?(key_s) ||
      PRIVATE_CONTENT_KEYS.include?(key_s) ||
      key_s.include?("password") ||
      key_s.include?("token") ||
      key_s.include?("secret")
  end
end
