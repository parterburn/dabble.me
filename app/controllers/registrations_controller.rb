# Devise Override Controller
class RegistrationsController < Devise::RegistrationsController
  CHOSEN_PLANS = %w[yearly monthly lifetime].freeze

  layout :choose_layout
  helper_method :chosen_plan
  before_action :require_user, only: [:security, :delete_account, :update, :edit, :plan_renewal, :posting_address, :reset_posting_address]
  # No new accounts once a closing is announced. Prepended last, so it runs first.
  prepend_before_action :refuse_when_closing, only: [:new, :create, :gift, :redeem_gift]
  before_action :require_gift, only: [:gift, :redeem_gift]
  before_action :refuse_admin_deletion, only: [:destroy, :delete_account]

  def edit
    cookies.permanent[:viewed_settings] = true
    super
  end

  # From a plan's button on the pricing page (?plan=yearly), signing up or in goes on to checkout.
  # Any other way here forgets a plan picked earlier, so "Start free" never ends at checkout.
  # The code page's "Change it" and a failed form come back with the email: same sign-up.
  def new
    if CHOSEN_PLANS.include?(params[:plan])
      store_location_for(:user, chosen_plan_path(params[:plan]))
    elsif chosen_plan && !params.key?(:email)
      session.delete("user_return_to")
    end
    super
  end

  # Accounts are made only by emailed code (EmailCodesController), so nobody gets one for an
  # address they don't read. Devise's own sign-up form posts here; send it to the page that asks.
  def create
    code = current_gift&.code
    redirect_to code ? gift_path(code) : new_user_registration_path
  end

  # dabble.me/gift/<code>. Signed out: the sign-up form, dressed as a gift.
  # Signed in: a button that puts this account on the gift, if it can take one.
  def gift
    if user_signed_in?
      return unless gift_redeemable_by_current_user
      render 'devise/registrations/redeem_gift'
    elsif params[:login].present?
      # "Log in to add the gift to it": come back here after signing in.
      store_location_for(:user, gift_path(current_gift.code))
      redirect_to new_user_session_path
    else
      build_resource
      render :new
    end
  end

  def redeem_gift
    unless user_signed_in?
      redirect_to gift_path(params[:code])
      return
    end
    return unless gift_redeemable_by_current_user

    if current_gift.redeem!(current_user)
      redirect_to edit_user_registration_path,
                  notice: "Enjoy! Your gift of PRO #{current_user.gift_term}. Choose your email days below."
    else
      redirect_to root_path, alert: "This account can't take this gift."
    end
  end

  def update
    if params[:submit_method] == "delete account"
      redirect_to delete_account_path, alert: "Account deletion has moved. Use the delete page to continue."
    else # updating
      if params[:frequency].present?
        user.frequency = params[:frequency].select { |day, value| value == "1" }.keys.map { |day| day[0..2] }
      end

      # Add validation for send_time
      if params[:user]["send_time(5i)"].present?
        params[:user].parse_time_select! :send_time
      else
        # Set a default time (e.g., 8:00 AM) if none provided
        params[:user]["send_time(5i)"] = "08:00:00"
        params[:user].parse_time_select! :send_time
      end

      successfully_updated = if needs_password? && !user.has_password?
        # No password yet (made by email code): an emailed code confirms the change instead,
        # and may set the first password.
        if EmailCode.confirm(user, params[:user][:email_code])
          changes = hold_email_change(devise_parameter_sanitizer.sanitize(:account_update).except(:current_password))
          changes = changes.except(:password, :password_confirmation) if changes[:password].blank?
          user.update(changes)
        else
          user.errors.add(:base, "That code didn't work. Send a new one and try again.")
          false
        end
      elsif needs_password?
        user.update_with_password(hold_email_change(devise_parameter_sanitizer.sanitize(:account_update)))
      else
        params[:user].delete(:current_password)
        user.update_without_password(devise_parameter_sanitizer.sanitize(:preferences))
      end

      if successfully_updated && email_change_requested?
        bypass_sign_in user
        send_email_change_code
        return redirect_to(email_change_path)
      elsif successfully_updated
        set_flash_message :notice, :updated
        bypass_sign_in user
      else
        flash[:alert] = flash[:alert].to_a.concat resource.errors.full_messages
      end
      redirect_back(fallback_location: edit_user_registration_path)
    end
  end

  def settings
    if !user_signed_in? && user.present? # allow unsubscribing without logging in
      cookies.permanent[:viewed_settings] = true
      render 'devise/registrations/settings'
    elsif !user_signed_in? && (params[:token].present? || params[:user_key].present?)
      # The link didn't lead to an account: say so, where a bare redirect to
      # the settings page would only show "You must be logged in".
      store_location_for(:user, edit_user_registration_path)
      redirect_to new_user_session_path, alert: 'That settings link no longer works. Log in to change your email settings.'
    else
      redirect_to edit_user_registration_path
    end
  end

  def destroy
    case deletion_confirmation_result
    when :ok
      schedule_user_deletion
      sign_out current_user
      forget_browser_storage
      redirect_to root_path, notice: "Your account will be permanently deleted in 1 hour. Sign back in before then to cancel deletion."
    when :passkey
      redirect_to delete_account_path, alert: "That passkey couldn't be confirmed. Try again."
    when :code
      flash[:show_email_code] = true
      redirect_to delete_account_path, alert: "That code didn't work. Send a new one and try again."
    else
      redirect_to delete_account_path, alert: "Incorrect current password."
    end
  end

  def delete_account
    render "devise/registrations/delete_account"
  end

  def security
    # The iOS app is listed under Sessions, one row per device, rather than as a connected app,
    # once every sign-in it holds has a row there. Until then (an app sign-in from before Sessions
    # that hasn't been back since) it stays under Connected apps too, so a lost device can still
    # be cut off.
    @oauth_applications = Doorkeeper::Application.authorized_for(current_user)
    @oauth_applications = @oauth_applications.where.not(uid: MobileApp::CLIENT_ID) unless unlisted_app_sign_ins?
    @oauth_last_used = ConnectedAppUsage.last_used(current_user.id, @oauth_applications.map(&:id))
    @user_sessions = current_user.user_sessions.listable.most_recent_first
    render 'devise/registrations/security'
  end

  # The Plan card's renewal date, once Stripe has been asked for it (pages/registrations/edit.js).
  def plan_renewal
    WebSubscription.for(current_user)
    render partial: "devise/registrations/plan_billing"
  end

  # Explains what a reset does and asks the user to confirm.
  def posting_address
    render 'devise/registrations/posting_address'
  end

  # Resets only after the user ticks the confirmation box. The check is
  # server-side so a reset can't happen without it, even if JavaScript or
  # the browser's required-field check is skipped.
  def reset_posting_address
    unless params[:confirm_reset] == '1'
      redirect_to posting_address_path, alert: 'Tick the box to confirm you want a new posting address.'
      return
    end

    current_user.rotate_user_key!
    UserMailer.posting_address_changed(current_user).deliver_later
    redirect_to edit_user_registration_path,
                notice: "Your new posting address is #{current_user.user_key}@#{ENV['SMTP_DOMAIN']}. Your old one no longer accepts entries."
  end

  def unsubscribe
    unless user
      redirect_to new_user_session_path, alert: 'That settings link no longer works. Log in to change your email settings.'
      return
    end

    if params[:frequency].present? && params[:unsub_all].blank?
      user.frequency = params[:frequency].select { |day, value| value == "1" }.keys.map { |day| day[0..2] }
    elsif params[:unsub_all].present?
      user.frequency = []
      user.send_updates = false
    end

    # Add validation for send_time. Unsubscribe-all can arrive with no user
    # fields at all; indexing a missing hash raised NoMethodError.
    if params[:user].present?
      if params[:user]["send_time(5i)"].present?
        params[:user].parse_time_select! :send_time
      else
        # Set a default time (e.g., 8:00 AM) if none provided
        params[:user]["send_time(5i)"] = "08:00:00"
        params[:user].parse_time_select! :send_time
      end
    end

    # The email-link page shows no profile fields, so it can't change the name either.
    prefs = devise_parameter_sanitizer.sanitize(:preferences).except(:first_name, :last_name, :email, :password, :password_confirmation, :current_password)
    prefs = prefs.except(:send_updates) if params[:unsub_all].present?
    if user.update_without_password(prefs)
      if user.frequency.present?
        set_flash_message :notice, :updated
      else
        flash[:notice] = 'You are now unsubscribed from all emails.'
      end
    else
      set_flash_message :error, 'Could not update.'
    end

    redirect_to settings_path(token: user.email_settings_token)
  end

  private

  # Live iOS app tokens not yet tied to a Sessions row (AppSessions links them on first use).
  def unlisted_app_sign_ins?
    app_id = MobileApp.application_id
    app_id.present? && Doorkeeper::AccessToken.where(resource_owner_id: current_user.id, application_id: app_id,
                                                     revoked_at: nil, user_session_id: nil).exists?
  end

  # The gift on this page: from the link's code, or one posted with the old sign-up form.
  def current_gift
    return @current_gift if defined?(@current_gift)

    @current_gift = Gift.find(params[:code].presence || params[:gift_code])
  end
  helper_method :current_gift

  def require_gift
    return if current_gift

    if user_signed_in?
      redirect_to root_path, alert: 'That gift code is no longer valid.'
    else
      redirect_to new_user_registration_path, alert: 'That gift code is no longer valid.'
    end
  end

  def gift_redeemable_by_current_user
    return true if current_gift.redeemable_by?(current_user)

    if current_user.is_pro?
      redirect_to root_path, notice: 'You already have Dabble Me PRO, so this gift is for someone else.'
    else
      redirect_to root_path, alert: 'This account has already used a gift of PRO.'
    end
    false
  end

  def choose_layout
    if %w[new create gift redeem_gift].include?(action_name)
      'marketing'
    else
      'application'
    end
  end

  # Deleting the account would delete its passkeys, which admins keep (AdminAccounts).
  def refuse_admin_deletion
    return unless AdminAccounts.protected?(current_user)

    redirect_to security_path, alert: "Admin accounts can only be deleted from the Rails console."
  end

  def schedule_user_deletion
    current_user.update_column(:deleted_at, Time.current)
    DeleteUserJob.set(wait: DeleteUserJob::DELAY).perform_later(current_user.id, current_user.deleted_at.to_i)
  end

  def deletion_confirmation_result
    assertion = params[:passkey_assertion].presence
    if assertion
      parsed = JSON.parse(assertion)
      verified = Passkeys::VerificationsController.verify_assertion(
        session, current_user, parsed, purpose: "delete_account"
      )
      return verified ? :ok : :passkey
    end

    user_input = params.fetch(:user, {})
    current_password = user_input[:current_password].to_s
    if current_user.has_password? && current_password.present?
      return current_user.valid_password?(current_password) ? :ok : :password
    end

    email_code = user_input[:email_code].presence
    return EmailCode.confirm(current_user, email_code) ? :ok : :code if email_code

    current_user.has_password? ? :password : :code
  rescue JSON::ParserError
    :passkey
  end

  # check if we need password to update user data
  # ie if password or email was changed
  def needs_password?
    params[:submit_method] == "security" ||
      (user_params[:email].present? && user.email != user_params[:email]) ||
      (user_params[:password].present? || user_params[:password_confirmation].present?)
  end

  # Settings never moves the account straight to a new address: it holds it in pending_email and
  # emails a code there (EmailChangesController), so nobody can move an account onto an inbox they
  # don't read. The rest of the form (a new password, say) still saves now.
  def hold_email_change(changes)
    new_email = changes[:email]
    changes = changes.except(:email)
    return changes unless new_email.present? && EmailCode.normalize(new_email) != user.email.to_s.downcase

    changes.merge(pending_email: new_email)
  end

  def email_change_requested?
    user_params[:email].present? && EmailCode.normalize(user_params[:email]) != user.email.to_s.downcase &&
      user.pending_email.present?
  end

  def send_email_change_code
    case EmailCode.send_new_email_code(user)
    when :ok then flash[:notice] = "We emailed a code to #{user.pending_email}. Enter it to finish changing your email."
    when :too_soon then flash[:alert] = 'We just sent a code. Give it a minute to arrive.'
    else flash[:alert] = 'Too many codes. Try again in an hour.'
    end
  end

  def user_params
    params.require(:user).permit(:hashtag, :first_name, :last_name, :send_time, :send_timezone, :way_back_past_entries, :send_past_entry, :past_filter, :email, :password, :password_confirmation, hashtags_attributes: [:tag, :date])
  end

  def user
    @user ||= user_signed_in? ? current_user : user_from_email_link
  end

  # Settings links in emails carry ?token=, a signed token. The posting address
  # must never open this page: anyone who has it could change the settings.
  def user_from_email_link
    User.find_by_token_for(:email_settings, params[:token]) if params[:token].present?
  end
  helper_method :user

  # The plan waiting for this sign-up (new), or nil.
  def chosen_plan
    CHOSEN_PLANS.find { |plan| session["user_return_to"] == chosen_plan_path(plan) }
  end

  def require_user
    return nil if user_signed_in?

    store_location_for(:user, request.fullpath)
    redirect_to new_user_session_path, alert: 'You must be logged in to access this page.'
  end
end
