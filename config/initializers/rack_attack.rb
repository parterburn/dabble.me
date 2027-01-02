class Rack::Attack
  MCP_PATH = '/mcp'.freeze
  OTP_CREDENTIALS_PATH = '/users/otp/credentials'.freeze
  PROBE_BAN_MAXRETRY = 15
  PROBE_BAN_FINDTIME = 5.minutes
  PROBE_BAN_TIME = 1.hour

  # Throttle high volumes of requests by IP address
  # App Store notifications can come in bursts from one Apple address; each is verified by its
  # signature, and one that's throttled is only redelivered hours later.
  APP_STORE_NOTIFICATIONS_PATH = '/app_store/notifications'.freeze
  throttle('req/ip', limit: 20, period: 20.seconds) do |req|
    req.ip unless req.path.starts_with?('/assets') || auth_path(req) == APP_STORE_NOTIFICATIONS_PATH || csp_report?(req)
  end

  # A browser sends one of these for each thing the content security policy would block, so a page
  # can send several: they must not use up the visitor's own requests above.
  throttle('csp_reports/ip', limit: 60, period: 1.minute) do |req|
    req.ip if csp_report?(req)
  end

  # The notifications' own limit, high enough for Apple's bursts: each one costs a signature
  # check, and it's the one unauthenticated POST.
  throttle('app_store_notifications/ip', limit: 300, period: 1.minute) do |req|
    req.ip if req.post? && auth_path(req) == APP_STORE_NOTIFICATIONS_PATH
  end

  # Purchases and restores from the app: a handful at once is normal (a restore sends each
  # transaction), hundreds is not.
  throttle('apple_subscriptions/ip', limit: 30, period: 1.minute) do |req|
    req.ip if req.post? && auth_path(req) == '/api/v1/apple_subscriptions'
  end

  # Throttle OTP second-factor challenge attempts per challenge token and per IP
  throttle('otp/challenge', limit: 5, period: 5.minutes) do |req|
    submitted_otp_challenge(req) if auth_path(req) == OTP_CREDENTIALS_PATH && !req.get?
  end

  throttle('otp/ip', limit: 10, period: 10.minutes) do |req|
    req.ip if auth_path(req) == OTP_CREDENTIALS_PATH && !req.get?
  end

  # The same limit on the re-check before the two-factor settings (OtpSettingsRefresh).
  throttle("otp/refresh/ip", limit: 10, period: 10.minutes) do |req|
    req.ip if auth_path(req) == "#{OTP_CREDENTIALS_PATH}/refresh" && !req.get?
  end

  # Throttle login attempts by IP address
  throttle('logins/ip', limit: 5, period: 20.seconds) do |req|
    req.ip if auth_path(req) == '/users/sign_in' && req.post?
  end

  throttle('logins/ip/hour', limit: 20, period: 1.hour) do |req|
    req.ip if auth_path(req) == '/users/sign_in' && req.post?
  end

  # Devise posts user[email], not a top-level email param.
  throttle('logins/email', limit: 5, period: 20.seconds) do |req|
    submitted_email(req) if auth_path(req) == '/users/sign_in' && req.post?
  end

  throttle('logins/email/hour', limit: 20, period: 1.hour) do |req|
    submitted_email(req) if auth_path(req) == '/users/sign_in' && req.post?
  end

  # Passkey sign-in. The sign-in page asks for a challenge on load (autofill)
  # and again after each attempt, so the GET limit is looser than the POST one.
  throttle('passkeys/challenge/ip', limit: 30, period: 1.minute) do |req|
    req.ip if auth_path(req) == '/passkeys/sessions/new' && req.get?
  end

  throttle('passkeys/sign-in/ip', limit: 10, period: 1.minute) do |req|
    req.ip if auth_path(req) == '/passkeys/sessions' && req.post?
  end

  throttle('passwords/ip', limit: 5, period: 1.hour) do |req|
    req.ip if auth_path(req) == '/users/password' && req.post?
  end

  throttle('passwords/email', limit: 5, period: 1.hour) do |req|
    submitted_email(req) if auth_path(req) == '/users/password' && req.post?
  end

  # Gift links (/gift/<code>): enough for someone retyping a code, too few to guess one.
  throttle('gifts/ip', limit: 20, period: 1.hour) do |req|
    req.ip if auth_path(req).start_with?('/gift/')
  end

  # The iOS app's native sign-in and account deletion: the same limits as the
  # web's forms. Each 2FA code tried is a sign-in attempt too, so these cover codes.
  APP_SIGN_IN_PATH = '/api/v1/session'.freeze
  APP_DELETION_PATH = '/api/v1/account_deletion'.freeze
  APP_PASSKEYS_PATH = '/api/v1/passkeys'.freeze

  throttle('app/logins/ip', limit: 5, period: 20.seconds) do |req|
    req.ip if auth_path(req) == APP_SIGN_IN_PATH && req.post?
  end

  throttle('app/logins/ip/hour', limit: 20, period: 1.hour) do |req|
    req.ip if auth_path(req) == APP_SIGN_IN_PATH && req.post?
  end

  throttle('app/logins/email', limit: 5, period: 20.seconds) do |req|
    submitted_app_email(req) if auth_path(req) == APP_SIGN_IN_PATH && req.post?
  end

  throttle('app/logins/email/hour', limit: 20, period: 1.hour) do |req|
    submitted_app_email(req) if auth_path(req) == APP_SIGN_IN_PATH && req.post?
  end

  # The app's passkey sign-in: the same limits as the web's /passkeys/sessions.
  throttle('app/passkeys/challenge/ip', limit: 30, period: 1.minute) do |req|
    req.ip if auth_path(req) == "#{APP_SIGN_IN_PATH}/passkey" && req.get?
  end

  throttle('app/passkeys/sign-in/ip', limit: 10, period: 1.minute) do |req|
    req.ip if auth_path(req) == "#{APP_SIGN_IN_PATH}/passkey" && req.post?
  end

  # Adding a passkey from the app can take the password: as many guesses as Delete Account.
  # Each add is two calls (options, then the passkey), each checking the password.
  APP_PASSKEY_PATHS = [APP_PASSKEYS_PATH, "#{APP_PASSKEYS_PATH}/options"].freeze

  throttle('app/passkeys/add/ip', limit: 10, period: 10.minutes) do |req|
    req.ip if APP_PASSKEY_PATHS.include?(auth_path(req)) && req.post?
  end

  throttle('app/passkeys/add/token', limit: 10, period: 10.minutes) do |req|
    bearer_digest(req) if APP_PASSKEY_PATHS.include?(auth_path(req)) && req.post?
  end

  throttle('app/deletions/ip', limit: 5, period: 10.minutes) do |req|
    req.ip if auth_path(req) == APP_DELETION_PATH && req.post?
  end

  # Per token too, so a stolen token can't guess the password from many addresses.
  throttle('app/deletions/token', limit: 5, period: 10.minutes) do |req|
    bearer_digest(req) if auth_path(req) == APP_DELETION_PATH && req.post?
  end

  # Emailed sign-in codes (EmailSignIn), web and app. EmailCode also caps codes per address
  # (SENDS_PER_HOUR) and guesses per code and per day, whatever the IP; these keep one address
  # from mailing many inboxes, or guessing at many.
  EMAIL_CODE_SEND_PATHS = ['/users/sign_in/code', '/users/sign_in/code/resend', '/api/v1/session/code'].freeze
  EMAIL_CODE_VERIFY_PATHS = ['/users/sign_in/code/verify', '/api/v1/session/code/verify',
                             '/users/confirmation_code/verify'].freeze
  CONFIRMATION_CODE_PATHS = ['/users/confirmation_code', '/api/v1/confirmation_code'].freeze

  throttle('email_codes/send/ip', limit: 10, period: 1.hour) do |req|
    req.ip if req.post? && EMAIL_CODE_SEND_PATHS.include?(auth_path(req))
  end

  throttle('email_codes/send/ip/minute', limit: 3, period: 1.minute) do |req|
    req.ip if req.post? && EMAIL_CODE_SEND_PATHS.include?(auth_path(req))
  end

  # The app's endpoint reads only a top-level email; the web's reads user[email] first.
  throttle('email_codes/send/email', limit: 5, period: 1.hour) do |req|
    next unless req.post? && EMAIL_CODE_SEND_PATHS.include?(auth_path(req))

    auth_path(req).start_with?('/api/') ? submitted_app_email(req) : submitted_email(req)
  end

  throttle('email_codes/verify/ip', limit: 20, period: 10.minutes) do |req|
    req.ip if req.post? && EMAIL_CODE_VERIFY_PATHS.include?(auth_path(req))
  end

  throttle('email_codes/confirm/ip', limit: 10, period: 1.hour) do |req|
    req.ip if !req.get? && CONFIRMATION_CODE_PATHS.include?(auth_path(req))
  end

  # Changing the email on Account Security mails a code to the new address
  # (EmailChangesController). The first code goes out from PUT /users, which the Account
  # Security form also uses for every other save, so EmailCode.send_new_email_code caps those
  # per account (whatever the address or IP) rather than counting every save here.
  throttle('email_changes/send/ip', limit: 10, period: 1.hour) do |req|
    req.ip if req.post? && auth_path(req) == '/security/email/resend'
  end

  throttle('email_changes/verify/ip', limit: 20, period: 10.minutes) do |req|
    req.ip if req.post? && auth_path(req) == '/security/email'
  end

  # Each one can open a Stripe Checkout Session: the pricing page's POST, and the GET a plan picked
  # before signing in ends at (/checkout/yearly).
  throttle('checkout/ip', limit: 10, period: 10.minutes) do |req|
    path = auth_path(req)
    req.ip if (path == '/checkout' && req.post?) || path.start_with?('/checkout/')
  end

  # Token requests. A refresh replayed after rotation walks its token chain (OauthRefreshReuse),
  # so one refresh token is held to a few tries; the IP limit is loose because hosted clients
  # (Claude, ChatGPT) refresh for all their users from a few addresses.
  OAUTH_TOKEN_PATH = '/oauth/token'.freeze

  throttle('oauth/token/ip', limit: 120, period: 1.minute) do |req|
    req.ip if req.post? && auth_path(req) == OAUTH_TOKEN_PATH
  end

  throttle('oauth/token/refresh_token', limit: 10, period: 1.minute) do |req|
    next unless req.post? && auth_path(req) == OAUTH_TOKEN_PATH

    refresh_token = auth_params(req)['refresh_token']
    Digest::SHA256.hexdigest(refresh_token) if refresh_token.is_a?(String) && refresh_token.present?
  end

  throttle('mcp/ip', limit: 30, period: 1.minute) do |req|
    req.ip if auth_path(req) == MCP_PATH && req.post?
  end

  # OAuth dynamic client registration (public); keep tight to limit abuse.
  throttle('oauth/dcr/ip', limit: 5, period: 1.minute) do |req|
    req.ip if auth_path(req) == '/oauth/registrations' && req.post?
  end

  throttle('oauth/dcr/ip/day', limit: 50, period: 1.day) do |req|
    req.ip if auth_path(req) == '/oauth/registrations' && req.post?
  end

  # Per access token, whatever the IP. Hosted assistants (Claude, ChatGPT) call /mcp from pools
  # of rotating addresses, so the per-IP limits above never see one agent's whole volume; these
  # do. One MCP tool use is two to four POSTs (initialize, initialized, tools/list, tools/call),
  # so 120 a minute is about 30 tool calls a minute. The iOS app already sits under req/ip (60 a
  # minute per address); its per-token limit only binds when one token is used from many places.
  # Tokens are counted by digest, valid or not: a bad one gets its 401 long before these.
  API_PATH_PREFIX = '/api/v1/'.freeze

  throttle('mcp/token', limit: 120, period: 1.minute) do |req|
    bearer_digest(req) if req.post? && auth_path(req) == MCP_PATH
  end

  throttle('mcp/token/hour', limit: 1500, period: 1.hour) do |req|
    bearer_digest(req) if req.post? && auth_path(req) == MCP_PATH
  end

  throttle('api/token', limit: 180, period: 1.minute) do |req|
    bearer_digest(req) if auth_path(req).start_with?(API_PATH_PREFIX)
  end

  throttle('api/token/hour', limit: 3000, period: 1.hour) do |req|
    bearer_digest(req) if auth_path(req).start_with?(API_PATH_PREFIX)
  end

  # Token guessing against /mcp and the app API. BearerFailureCounter counts the 401s an address
  # gets for a token it sent (a valid token never adds to it, unlike counting every Bearer
  # request), and this refuses that address's Bearer requests for a while once it has too many.
  # Clients routinely send one expired token before refreshing, so the bar is well above that.
  BEARER_FAILURE_MAXRETRY = 30
  BEARER_FAILURE_FINDTIME = 10.minutes
  BEARER_FAILURE_BANTIME = 10.minutes
  BEARER_FAILURES_RULE = 'bearer-failures'.freeze

  blocklist(BEARER_FAILURES_RULE) do |req|
    next false unless bearer_path?(req) && bearer_digest(req)

    ip = probe_ip(req)
    next false unless bannable_probe_ip?(ip)

    Allow2Ban.filter(bearer_failure_discriminator(ip), bearer_failure_ban_options) { false }
  end

  # Every throttle answers 429 with Retry-After (seconds left in its window). The app API and
  # /mcp get a JSON body the iOS app and MCP clients can show; the web keeps plain text.
  self.throttled_responder = lambda do |req|
    match = req.env['rack.attack.match_data'] || {}
    period = match[:period].to_i
    retry_after = period.positive? ? period - (match[:epoch_time].to_i % period) : 60
    rate_limited_response(req, retry_after)
  end

  self.blocklisted_responder = lambda do |req|
    if req.env['rack.attack.matched'] == BEARER_FAILURES_RULE
      rate_limited_response(req, BEARER_FAILURE_BANTIME.to_i)
    else
      [403, { 'content-type' => 'text/plain' }, ["Forbidden\n"]]
    end
  end

  def self.rate_limited_response(req, retry_after)
    retry_after = [retry_after.to_i, 1].max
    headers = { 'retry-after' => retry_after.to_s }
    if bearer_path?(req)
      wait = if retry_after < 60
        "#{retry_after} seconds"
      else
        minutes = (retry_after / 60.0).ceil
        "#{minutes} #{'minute'.pluralize(minutes)}"
      end
      body = { error: 'rate_limited', message: "Too many requests. Try again in #{wait}.", retry_after: retry_after }
      [429, headers.merge('content-type' => 'application/json'), [body.to_json]]
    else
      [429, headers.merge('content-type' => 'text/plain'), ["Retry later\n"]]
    end
  end

  # Counting happens in ProbeResponseCounter, after the status is known.
  # This blocklist only checks whether that counter has already banned the IP.
  blocklist('probe-responses') do |req|
    ip = probe_ip(req)
    next false unless bannable_probe_ip?(ip)

    Allow2Ban.filter(probe_discriminator(ip), probe_ban_options) { false }
  end

  # Rails routes /users/sign_in.json, /users/sign_in/ and //users/sign_in to
  # the same action as /users/sign_in, so compare a normalized path: no
  # repeated or trailing slashes and no format extension. The router's
  # (.:format) segment takes anything up to the next "/", "." or "?", so strip
  # the same here, not only extensions that look like real formats.
  def self.auth_path(req)
    path = req.path.squeeze('/')
    path = path.chomp('/') unless path == '/'
    path.sub(%r{\.[^/.]+\z}, '')
  end

  def self.csp_report?(req)
    req.post? && auth_path(req) == CspReport::PATH
  end

  # Rack::Request#params only reads query strings and form bodies; Rails also
  # accepts a JSON body, so read the parameters the way the controller will.
  def self.auth_params(req)
    ActionDispatch::Request.new(req.env).params
  rescue StandardError
    req.params
  end

  # The access token a request carries, as a digest (never the token itself in the cache key).
  # Only the Authorization header counts: /mcp and the app API take tokens nowhere else.
  def self.bearer_digest(req)
    token = req.env['HTTP_AUTHORIZATION'].to_s[/\ABearer\s+(\S+)/i, 1]
    Digest::SHA256.hexdigest(token) if token
  end

  def self.bearer_path?(req)
    path = auth_path(req)
    path == MCP_PATH || path.start_with?(API_PATH_PREFIX)
  end

  def self.bearer_failure_discriminator(ip)
    "bearer-failures:#{ip}"
  end

  def self.bearer_failure_ban_options
    { maxretry: BEARER_FAILURE_MAXRETRY, findtime: BEARER_FAILURE_FINDTIME, bantime: BEARER_FAILURE_BANTIME }
  end

  def self.submitted_email(req)
    params = auth_params(req)
    user_params = params['user']
    email = user_params['email'] if user_params.is_a?(Hash)
    email = params['email'] unless email.is_a?(String)
    return unless email.is_a?(String)

    email.strip.downcase.presence
  end

  # The app's endpoints read only a top-level email, so count that one: a decoy user[email]
  # must not let guesses at the real address go uncounted.
  def self.submitted_app_email(req)
    email = auth_params(req)['email']
    return unless email.is_a?(String)

    email.strip.downcase.presence
  end

  def self.submitted_otp_challenge(req)
    params = auth_params(req)
    user_params = params['user']
    challenge = user_params['challenge'] if user_params.is_a?(Hash)
    challenge = params['challenge'] unless challenge.is_a?(String)
    token = challenge.is_a?(String) ? challenge.strip.presence : nil
    token || "missing:#{req.ip}"
  end

  # The address a ban may be keyed on, or nil when there is none we can pin on one client.
  #
  # Prefer CF-Connecting-IP only when the request arrived through a verified
  # Cloudflare edge (req.cloudflare_client_ip), then Rails' trusted-proxy
  # remote_ip. Plain REMOTE_ADDR is unsafe here: traffic is
  # Client → Cloudflare → Railway → app, so REMOTE_ADDR is often a shared
  # hop; banning that IP 403s the whole site.
  #
  # remote_ip is the nearest untrusted X-Forwarded-For hop. When that hop forwarded for
  # someone further left in the chain, it's a proxy shared by everyone it forwards for (in
  # December 2026 one scanner's 404s banned such a hop for an hour, and with it the uptime
  # monitor and other visitors routed the same way), so it is never a ban key.
  def self.probe_ip(req)
    cf = req.cloudflare_client_ip
    return cf if cf

    ip = ActionDispatch::Request.new(req.env).remote_ip.presence || req.ip
    ip if originating_address?(req, ip)
  rescue StandardError
    nil
  end

  # True when ip started the request: no X-Forwarded-For, or ip is its leftmost address.
  def self.originating_address?(req, ip)
    forwarded = forwarded_addresses(req)
    forwarded.empty? || same_address?(forwarded.first, ip)
  end

  def self.forwarded_addresses(req)
    Array(req.forwarded_for).filter_map do |hop|
      address = hop.to_s.strip
      IPAddr.new(address)
      address
    rescue IPAddr::Error
      nil
    end
  end

  def self.same_address?(left, right)
    IPAddr.new(left.to_s) == IPAddr.new(right.to_s)
  rescue IPAddr::Error
    false
  end

  # A shared hop that probe_ip refused to ban, logged at most every 10 minutes per hop so the
  # chain (minus the client's own address) can be read from the logs and the hop trusted.
  SHARED_HOP_LOG_INTERVAL = 10.minutes

  def self.log_shared_hop(req)
    return if req.cloudflare_client_ip

    ip = ActionDispatch::Request.new(req.env).remote_ip.presence
    return if ip.blank? || originating_address?(req, ip)
    return unless Rails.cache.write("rack-attack:shared-hop-logged:#{ip}", true,
                                    expires_in: SHARED_HOP_LOG_INTERVAL, unless_exist: true)

    remote_addr = req.get_header("REMOTE_ADDR")
    hops = forwarded_addresses(req).drop(1)
    cloudflare_hops = hops.count { |hop| cloudflare_edge_ip?(IPAddr.new(hop)) }
    # Production logs at :warn, so an info line would never show.
    Rails.logger.warn(
      "[Rack::Attack] not banning shared hop #{ip}: remote_addr=#{remote_addr} " \
      "forwarded_hops=#{hops * ','} cloudflare_hops=#{cloudflare_hops}"
    )
  rescue StandardError
    nil
  end

  def self.probe_discriminator(ip)
    "probe:#{ip}"
  end

  def self.probe_ban_options
    { maxretry: PROBE_BAN_MAXRETRY, findtime: PROBE_BAN_FINDTIME, bantime: PROBE_BAN_TIME }
  end

  # Never Allow2Ban a private/loopback/link-local/CGNAT address or a Cloudflare
  # edge range — those are shared hops, not individual scanners.
  CGNAT_RANGE = IPAddr.new('100.64.0.0/10').freeze

  def self.bannable_probe_ip?(ip)
    return false if ip.blank?

    addr = IPAddr.new(ip)
    !shared_hop_ip?(addr) && !cloudflare_edge_ip?(addr)
  rescue IPAddr::Error
    false
  end

  def self.shared_hop_ip?(addr)
    addr.loopback? || addr.private? || addr.link_local? || CGNAT_RANGE.include?(addr)
  end

  def self.cloudflare_edge_ip?(addr)
    return false unless defined?(CloudflareRails::Importer)

    CloudflareRails::Importer.cloudflare_ips.any? { |range| range === addr }
  rescue StandardError
    false
  end

  # Counts 404s from inside the stack, then Allow2Ban blocks the IP on the
  # following request. Assets and the health check are ignored so a missing
  # font or a deploy probe cannot ban a client. 500s are not counted — a
  # deploy/DB blip must not ban real users.
  class ProbeResponseCounter
    PROBE_STATUSES = [404].freeze
    SKIP_PREFIXES = ['/assets', '/health_check'].freeze

    def initialize(app)
      @app = app
    end

    def call(env)
      status, headers, body = @app.call(env)
      record_probe(env, status)
      [status, headers, body]
    end

    private

    def record_probe(env, status)
      return unless PROBE_STATUSES.include?(status.to_i)

      req = Rack::Request.new(env)
      return if SKIP_PREFIXES.any? { |prefix| req.path.start_with?(prefix) }

      ip = Rack::Attack.probe_ip(req)
      Rack::Attack.log_shared_hop(req)
      return unless Rack::Attack.bannable_probe_ip?(ip)

      Rack::Attack::Allow2Ban.filter(Rack::Attack.probe_discriminator(ip), Rack::Attack.probe_ban_options) { true }
    rescue StandardError
      # The response is already decided. A cache failure must not replace it with a 500.
      nil
    end
  end

  # Counts 401s for a sent token on /mcp and /api/v1 per address, for the bearer-failures
  # blocklist. Same address rules as the probe ban: never a private hop or a Cloudflare edge.
  class BearerFailureCounter
    def initialize(app)
      @app = app
    end

    def call(env)
      status, headers, body = @app.call(env)
      record_failure(env, status)
      [status, headers, body]
    end

    private

    def record_failure(env, status)
      return unless status.to_i == 401

      req = Rack::Attack::Request.new(env)
      return unless Rack::Attack.bearer_path?(req) && Rack::Attack.bearer_digest(req)

      ip = Rack::Attack.probe_ip(req)
      return unless Rack::Attack.bannable_probe_ip?(ip)

      Rack::Attack::Allow2Ban.filter(Rack::Attack.bearer_failure_discriminator(ip), Rack::Attack.bearer_failure_ban_options) { true }
    rescue StandardError
      nil
    end
  end
end

Rails.application.config.middleware.insert_after Rack::Attack, Rack::Attack::ProbeResponseCounter
Rails.application.config.middleware.insert_after Rack::Attack::ProbeResponseCounter, Rack::Attack::BearerFailureCounter
