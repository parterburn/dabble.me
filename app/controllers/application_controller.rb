class ApplicationController < ActionController::Base
  # Prevent CSRF attacks by raising an exception.
  # For APIs, you may want to use :null_session instead.
  protect_from_forgery with: :exception
  before_action :js_action
  before_action :set_user_today
  before_action :configure_permitted_parameters, if: :devise_controller?
  before_action :identify_current_user_to_sentry
  before_action :show_goodbye_when_closed
  before_action :remember_sign_up_source
  after_action :set_webmcp_discovery_headers
  helper_method :webmcp_catalog, :site_closure

  # A sign-in form can redirect on to the app being connected, at any address or app scheme, and
  # browsers hold that redirect to form-action as well.
  content_security_policy(if: :can_lead_to_connected_app?, &:form_action)

  # The pages that give way to the goodbye page once Dabble Me has closed:
  # the marketing site and the journal. Signing in, exporting, account
  # settings and the admin pages keep working, and so do the API and MCP.
  PAGES_CLOSED_WITH_THE_SITE = %w[welcome entries entry_editor today_entries searches import].freeze

  rescue_from Rack::Timeout::RequestTimeoutException, with: :handle_timeout

  def store_location
    session[:return_to] = request.referrer
  end

  # Admins only, and after a recent passkey check (require_admin_passkey).
  def authenticate_admin!
    return require_admin_passkey if current_user.admin?

    flash[:alert] = "Not authorized"
    redirect_to entries_path
  end

  def identify_current_user_to_sentry
    if current_user
      Sentry.set_user(id: current_user.id, email: current_user.email)
      Sentry.set_tags(plan: current_user.plan)
    end
    extras = { params: filtered_params_for_sentry, url: request.url }
    Sentry.set_extras(extras)
  end

  protected

  # Signing out here deletes the unsaved writing kept in this browser (drafts.js).
  def forget_browser_storage
    response.set_header("Clear-Site-Data", '"storage"')
  end

  def configure_permitted_parameters
    # Sign-up asks for no name: the email is the account. A name, if any, is added in Settings.
    added_attrs = [:email, :password, :password_confirmation]
    preference_attrs = [:first_name, :last_name, { frequency: [] }, :way_back_past_entries, :send_past_entry, :send_updates, :send_time, :send_timezone, :past_filter, hashtags_attributes: [:tag, :date]]
    devise_parameter_sanitizer.permit :sign_up, keys: added_attrs
    devise_parameter_sanitizer.permit :account_update, keys: [:email, :password, :password_confirmation]
    devise_parameter_sanitizer.permit :preferences, keys: preference_attrs
  end

  def can_lead_to_connected_app?
    devise_controller? || controller_path.in?(%w[email_codes oauth/authorizations])
  end

  def js_action
    @js_action = [controller_path.camelize.gsub('::', '_'), action_name].join('_')
  end

  # The admin pages need a passkey check every AdminAccess::PASSKEY_FRESHNESS,
  # whichever way the admin signed in; an admin without a passkey is sent to add
  # one. authenticate_admin! runs this, so every admin page has it. So does
  # adding another passkey (Passkeys::RegistrationsController), or a session
  # without the check could add its own and pass. The rest of the site doesn't ask.
  def require_admin_passkey
    return unless user_signed_in? && AdminAccess.passkey_required?(current_user)
    return if AdminAccess.passkey_fresh?(session, current_user)

    AdminAccess.remember_return_to!(session, request.fullpath) if request.get? && request.format.html?

    respond_to do |format|
      format.html do
        if current_user.webauthn_credentials.exists?
          redirect_to new_passkeys_verification_path
        else
          redirect_to security_path, alert: "The admin pages need a passkey. Add one to continue."
        end
      end
      format.any { render json: { errors: ["Confirm your passkey to continue."] }, status: :forbidden }
    end
  end

  # The closing an admin has announced (SiteClosure), or nil while open.
  def site_closure
    return @site_closure if defined?(@site_closure)

    @site_closure = SiteClosure.current
  end

  # Once the closing day has ended, sends the journal and marketing pages to
  # the goodbye page. Admins still see everything.
  def show_goodbye_when_closed
    return unless controller_path.in?(PAGES_CLOSED_WITH_THE_SITE) && site_closure&.closed?
    return if controller_path == "welcome" && action_name.in?(%w[goodbye privacy terms])
    return if current_user&.admin?

    redirect_to goodbye_path
  end

  # From the day a closing is announced, turns away new accounts and new
  # payments. Used as a before_action where either starts. The /pay redirects
  # in config/routes.rb make the same check.
  # Adding a passkey on the web needs the password, or an emailed code on an account with
  # none, unless this browser signed in in the last few minutes (FreshSignIn).
  def passkey_proof_needed?
    # An admin's first passkey always takes the password (admin_first_passkey_proof_valid?).
    return true if admin_adding_first_passkey?

    !FreshSignIn.fresh?(session)
  end

  # Every web sign-in lands here (Devise, the emailed code, 2FA, a passkey). An account with no
  # passkey stops at the page that offers one, once per browser (PasskeyOffer), then carries on.
  def after_sign_in_path_for(resource)
    destination = super
    return destination if @skip_passkey_offer || !FreshSignIn.fresh?(session)
    return destination unless PasskeyOffer.offer?(resource, cookies, destination)

    session[PasskeyOffer::RETURN_TO] = destination
    passkeys_offer_path
  end

  # Straight after sign-up, the journal comes first.
  def skip_passkey_offer!
    @skip_passkey_offer = true
  end
  helper_method :passkey_proof_needed?

  # The password, or for an account with no password, a "confirm" code emailed to it.
  def current_password_or_code_valid?(password, email_code)
    if current_user.has_password?
      current_user.valid_password?(password.to_s)
    else
      EmailCode.confirm(current_user, email_code)
    end
  end

  # An admin's first passkey is what the admin pages ask for, so it takes the password: not an
  # emailed code, and not the minutes after an emailed-code sign-in, either of which is the
  # inbox alone (AdminAccounts). An admin with no password and no passkey is set up from the
  # Rails console.
  def admin_adding_first_passkey?
    AdminAccounts.protected?(current_user) && !current_user.webauthn_credentials.exists?
  end

  # Adding another passkey takes a recent passkey check from an admin (require_admin_passkey).
  def admin_passkey_check_needed?
    current_user.admin? && !admin_adding_first_passkey? && !AdminAccess.passkey_fresh?(session, current_user)
  end
  helper_method :admin_passkey_check_needed?

  def admin_first_passkey_proof_valid?(password)
    current_user.has_password? && current_user.valid_password?(password.to_s)
  end

  def refuse_when_closing
    redirect_to goodbye_path if site_closure
  end

  def handle_timeout(exception)
    Sentry.capture_message("Timeout error", level: :error, extra: { params: filtered_params_for_sentry, url: request.url })
    # No closing banner lookup on the way out: the database may be why it timed out.
    @site_closure = nil unless defined?(@site_closure)
    render "errors/timeout", layout: "marketing", status: 504
  end

  # Keeps where a signed-out visitor came from until they sign up (SignUpSource).
  def remember_sign_up_source
    return unless request.get? && request.format&.html? && !request.xhr?
    return if controller_path == "errors" || user_signed_in?

    SignUpSource.remember(request, cookies)
  end

  def set_user_today
    @user_today = Time.now.in_time_zone(current_user&.send_timezone.presence || "UTC").to_date
  end

  def filtered_params_for_sentry
    ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
      .filter(params.to_unsafe_h)
  end

  def webmcp_catalog
    @webmcp_catalog ||= Mcp::WebmcpCatalog.new(base_url: request.base_url, user: current_user)
  end

  def set_webmcp_discovery_headers
    return unless response.media_type.to_s.include?('html')

    existing = response.headers['Link']
    additions = webmcp_catalog.link_header_values
    response.headers['Link'] = [existing, *additions].compact.join(', ')
  end
end
