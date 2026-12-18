require "webauthn"

class AdminController < ApplicationController
  before_action :authenticate_user!
  before_action :authenticate_admin!

  # Kaminari caps a page at 100 (config/initializers/kaminari_config.rb); the photo grid lifts that.
  PHOTOS_PER_PAGE = 300
  DELETE_USER_CHALLENGE_KEY = :admin_delete_user_challenge
  DELETE_USER_CHALLENGE_TTL = 5.minutes

  def users
    # Each filter that's filled in narrows the list.
    users = User.all
    users = users.where("email ILIKE ?", "%#{params[:email].downcase}%") if params[:email].present?
    if params[:user_key].present?
      # Also matches image_key, so a photo URL's folder leads back to its user.
      # Both keys are encrypted, so this is an exact match on the whole key.
      key = params[:user_key].to_s.strip
      users = users.merge(User.where(user_key: key).or(User.where(image_key: key)))
    end
    users = users.with_name_matching(params[:name]) if params[:name].present?
    @user_list = users.order('id DESC').page(params[:page]).per(per_page)
    @ai_costs = AiUsage.where(user_id: @user_list.map(&:id)).group(:user_id).sum(:cost_usd)
    render 'users'
  end

  def edit_user
    @user = User.find(params[:id])
  end

  # Registered OAuth clients (MCP connectors and the iOS app), grouped by name,
  # with who is connected to each. Filtering lists each registration too.
  def oauth_apps
    @oauth_apps = Admin::OauthApps.new(name: params[:name], email: params[:email])
  end

  # Deletes a client registration. Doorkeeper deletes its tokens and grants
  # with it, which disconnects anyone using it.
  def destroy_oauth_app
    application = Doorkeeper::Application.find(params[:application_id])
    if MobileApp.client?(application)
      redirect_to admin_oauth_apps_path, alert: "The iOS app's client can't be deleted here."
      return
    end

    users = Doorkeeper::AccessToken.where(application_id: application.id, revoked_at: nil).distinct.count(:resource_owner_id)
    application.destroy
    # The layout prints notices as HTML, and anyone can choose a client's name
    # when registering it, so escape the name here.
    notice = "Deleted #{ERB::Util.html_escape(application.name)} (registered #{application.created_at.strftime('%Y-%m-%d')})."
    notice += " #{helpers.pluralize(users, 'user')} disconnected." if users.positive?
    redirect_to admin_oauth_apps_path(name: params[:name].presence, email: params[:email].presence), notice: notice
  end

  def create_ignored_email_image
    @user = User.find(params[:id])
    rule_params = params.require(:ignored_email_image).permit(:kind, :value)
    # Built outside @user.ignored_email_images so a rule that fails to save
    # isn't listed with the saved ones when the page re-renders.
    @ignored_email_image = IgnoredEmailImage.new(user: @user, kind: rule_params[:kind])
    @ignored_email_image.value = rule_params[:value]

    if @ignored_email_image.save
      redirect_to edit_admin_user_path(@user, anchor: "ignored-email-images"), notice: "Their emails will skip that image from now on."
    else
      render 'edit_user', status: :unprocessable_content
    end
  end

  def destroy_ignored_email_image
    user = User.find(params[:id])
    user.ignored_email_images.find(params[:ignored_email_image_id]).destroy
    redirect_to edit_admin_user_path(user, anchor: "ignored-email-images"), notice: "Removed. Their emails can save that image again."
  end

  def update_user
    @user = User.find(params[:id])
    @user.assign_attributes(admin_user_params)
    # Every day box shares the name frequency[]; a hidden blank keeps the key
    # present when all are unticked, which turns the emails off.
    @user.frequency = Date::ABBR_DAYNAMES & Array(params[:frequency]) if params.key?(:frequency)
    requested_days = @user.frequency

    if @user.save
      notice = "Saved #{@user.email}."
      # After saving, a Free user's days are cut back to Sunday (User#restrict_free_frequency).
      notice += " Free accounts get Sunday emails only, so the other days were dropped." if @user.reload.frequency != requested_days
      redirect_to edit_admin_user_path(@user), notice: notice
    else
      render 'edit_user', status: :unprocessable_content
    end
  end

  def send_password_reset
    user = User.find(params[:id])
    user.send_reset_password_instructions
    redirect_to edit_admin_user_path(user), notice: "Password reset email sent to #{user.email}."
  end

  # The payment form's "Send upgrade email", on its own (User#send_upgrade_email!).
  def send_upgrade_email
    user = User.find(params[:id])
    user.send_upgrade_email!
    redirect_to edit_admin_user_path(user), notice: "Upgrade email sent to #{user.email}."
  end

  # Issues a fresh, single-use passkey challenge bound to deleting this user.
  # Even though the admin session already passed the 12-hour passkey check,
  # deleting a user requires a live passkey tap on top of the popup confirmation.
  def delete_user_options
    user = User.find(params[:id])
    if AdminAccounts.protected?(user)
      return render json: { errors: ["Admin accounts can only be deleted from the Rails console."] }, status: :forbidden
    end
    if user.deletion_pending?
      return render json: { errors: ["This account is already scheduled for deletion."] }, status: :unprocessable_content
    end

    credential_ids = current_user.webauthn_credentials.pluck(:external_id)
    if credential_ids.empty?
      return render json: { errors: ["Add a passkey to your admin account before deleting a user."] }, status: :forbidden
    end

    options = ::WebAuthn::Credential.options_for_get(
      allow: credential_ids,
      user_verification: "required"
    )
    session[DELETE_USER_CHALLENGE_KEY] = {
      "challenge" => options.challenge,
      "user_id" => user.id,
      "issued_at" => Time.current.to_i
    }

    render json: options
  end

  # Schedules the user and all of their entries for permanent deletion after
  # DeleteUserJob::DELAY (same grace period as self-deletion). Signs them out
  # everywhere so clicking the sign-in link in the email runs a real sign-in
  # and cancels deletion if they choose to keep the account.
  def destroy_user
    user = User.find(params[:id])
    if AdminAccounts.protected?(user)
      return render_delete_user_error(user, "Admin accounts can only be deleted from the Rails console.", :forbidden)
    end
    if user.deletion_pending?
      return render_delete_user_error(user, "This account is already scheduled for deletion.", :unprocessable_content)
    end
    unless verify_admin_delete_passkey!(user)
      return render_delete_user_error(user, "That passkey couldn't be confirmed. Try again.", :unprocessable_content)
    end

    now = Time.current
    claimed = User.where(id: user.id, deleted_at: nil, admin: false).update_all(deleted_at: now)
    if claimed != 1
      return render_delete_user_error(user, "This account is already scheduled for deletion.", :unprocessable_content)
    end

    user.deleted_at = now
    DeleteUserJob.set(wait: DeleteUserJob::DELAY).perform_later(user.id, now.to_i)
    UserMailer.account_deletion_scheduled(user).deliver_later
    user.sign_out_everywhere!

    flash[:notice] = "Scheduled #{ERB::Util.html_escape(user.email)} and all of their entries for deletion in 1 hour. " \
                     "They've been emailed and signed out; signing back in before then cancels it."
    render json: { status: "ok", redirect_url: edit_admin_user_path(user) }
  end

  # Where an admin announces that Dabble Me is closing, moves the date, or
  # calls it off (SiteClosure). The form has its own unsaved record, so a date
  # that is refused never shows up in the banner as if it were the real one.
  def closing
    @form = SiteClosure.new(closes_on: site_closure&.closes_on || SiteClosure.today + 90)
  end

  def announce_closing
    @form = SiteClosure.new(closes_on: closing_date_param)
    @form.validate
    @form.errors.add(:base, "Type #{SiteClosure::CONFIRMATION} to confirm.") if params[:confirm].to_s.strip != SiteClosure::CONFIRMATION
    return render(:closing, status: :unprocessable_entity) if @form.errors.any?

    closure = SiteClosure.announce(closes_on: @form.closes_on, announced_by: current_user)
    redirect_to admin_closing_path, notice: "Dabble Me now closes after #{closure.closes_on.strftime('%B %-d, %Y')}."
  end

  def cancel_closing
    SiteClosure.reopen!
    redirect_to admin_closing_path, notice: "The closing is called off. Dabble Me is open again."
  end

  # The one email that goes to everyone with a journal (ServiceNotice): a
  # reminder to export it, under an optional message typed here.
  def notices
    load_notices
  end

  # Emails the notice to the admin alone, to read before it goes to everyone.
  def preview_notice
    load_notices
    if @service_notice.valid?
      ServiceNoticeMailer.export_reminder(current_user, message: @service_notice.message, preview: true).deliver_now
      flash.now[:notice] = "Preview sent to your own address. Nothing went to anyone else."
    end
    render :notices
  end

  # Sends the notice. The count typed has to match the number of people it
  # goes to, so nobody sends it without reading that number.
  def create_notice
    load_notices
    typed = params[:confirm_count].to_s.gsub(/[^\d]/, "")
    if @blocker
      @service_notice.errors.add(:base, @blocker)
    elsif @recipient_count.zero?
      @service_notice.errors.add(:base, "There is nobody to send this to.")
    elsif @service_notice.valid? && typed != @recipient_count.to_s
      @service_notice.errors.add(:base, "Type #{@recipient_count} to confirm. That is how many accounts this goes to.")
    end
    return render(:notices, status: :unprocessable_entity) if @service_notice.errors.any?

    sent = ServiceNotice.send_to_everyone!(message: @service_notice.message, sent_by: current_user)
    if sent
      redirect_to admin_notices_path, notice: "Notice queued for #{sent.recipients_count} accounts. They go out at #{ServiceNotice::PER_MINUTE} a minute."
    else
      redirect_to admin_notices_path, alert: "A notice has already gone out in the last 24 hours. Nothing was sent."
    end
  rescue ServiceNotice::NotQueued => e
    Sentry.capture_exception(e)
    redirect_to admin_notices_path, alert: "The notice could not be queued, so nothing was sent. Try again in a minute."
  end

  def photos
    # `uploading_image_at` is required by Entry#uploading_image? (called through
    # image_code → display_image_url in the view). Keep `:id` for AR identity
    # and any future per-entry actions. Heavy columns like body/original_email
    # stay excluded so the 300-per-page grid stays cheap.
    # Paginated in SQL, so a page reads only its own rows.
    @entries = Entry.select(:id, :image, :user_id, :date, :uploading_image_at)
                    .includes(:user)
                    .only_images
                    .order('date DESC')
                    .page(params[:page])
                    .per(params[:per].presence || PHOTOS_PER_PAGE, max_per_page: PHOTOS_PER_PAGE)
  end

  def stats
    @dashboard = Admin::Dashboard.new
  end

  def capture_stats
    snapshot = BusinessMetrics::Capture.call
    flash[:notice] = "Snapshot saved for #{snapshot.captured_on}."
    redirect_to admin_stats_path
  end

  private

  def verify_admin_delete_passkey!(user)
    stored = session.delete(DELETE_USER_CHALLENGE_KEY)
    return false unless stored.is_a?(Hash)

    challenge = stored["challenge"]
    issued_at = stored["issued_at"]
    return false unless challenge.present? && stored["user_id"] == user.id &&
                        issued_at.is_a?(Integer) && Time.at(issued_at) > DELETE_USER_CHALLENGE_TTL.ago

    credential_params = params[:credential]
    return false unless Passkeys::VerificationsController.valid_assertion_shape?(credential_params)

    webauthn_credential = ::WebAuthn::Credential.from_get(credential_params)
    credential = current_user.webauthn_credentials.find_by(external_id: webauthn_credential.id)
    return false unless credential

    webauthn_credential.verify(
      challenge,
      public_key: credential.public_key,
      sign_count: credential.sign_count,
      user_verification: true
    )

    credential.update!(sign_count: webauthn_credential.sign_count)
    AdminAccess.record_passkey!(session, current_user)
    true
  rescue WebAuthn::Error, ArgumentError, ActionController::ParameterMissing
    false
  end

  def render_delete_user_error(user, message, status)
    respond_to do |format|
      format.json { render json: { errors: [message] }, status: status }
      format.any { redirect_to edit_admin_user_path(user), alert: message }
    end
  end

  # The date typed into the closing form, or nil when it isn't one.
  # Date.iso8601 raises a plain ArgumentError for some input, not Date::Error.
  def closing_date_param
    Date.iso8601(params[:closes_on].to_s)
  rescue ArgumentError
    nil
  end

  def load_notices
    @service_notice = ServiceNotice.new(message: params[:message])
    @recipient_count = ServiceNotice.recipients.count
    @blocker = ServiceNotice.blocker
    @past_notices = ServiceNotice.order(created_at: :desc).limit(20).includes(:sent_by)
    @delivered = ServiceNoticeDelivery.where(service_notice_id: @past_notices.map(&:id)).group(:service_notice_id).count
  end

  def per_page
    params[:per].presence || 300
  end

  # The same basics a user can change on their own settings page, plus plan.
  # Billing IDs stay on the payment form. A blank plan keeps the current one.
  def admin_user_params
    params.require(:user).permit(:first_name, :last_name, :email, :send_time, :send_timezone, :send_updates, :plan).tap do |p|
      p.delete(:plan) if p[:plan].blank?
      # An admin's address is the key to its emailed-code sign-in (AdminAccounts), so another
      # admin can't move it; the admin changes it in Account Security, by code to the new inbox.
      p.delete(:email) if AdminAccounts.protected?(@user)
    end
  end
end
