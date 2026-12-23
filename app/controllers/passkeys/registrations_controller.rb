require 'webauthn'

class Passkeys::RegistrationsController < ApplicationController
  before_action :authenticate_user!
  # The admin pages trust any passkey on the account, so an admin confirms one before adding
  # another. The first takes the password instead (admin_adding_first_passkey?).
  before_action :require_admin_passkey, unless: :admin_adding_first_passkey?

  def new
    options = ::WebAuthn::Credential.options_for_create(
      user: {
        id: Base64.urlsafe_encode64(current_user.id.to_s, padding: false),
        name: current_user.email,
        display_name: current_user.full_name_or_email
      },
      exclude_credentials: current_user.webauthn_credentials.pluck(:external_id),
      # Discoverable ("resident") credentials can be offered by email-field
      # autofill and sign in without an email lookup; see Passkeys::SessionsController.
      authenticator_selection: { resident_key: "required", user_verification: "required" }
    )

    session[:webauthn_registration_challenge] = options.challenge

    render json: options
  end

  def create
    # The password (or the emailed code on an account with none), unless this session just
    # signed in with an emailed code.
    if admin_adding_first_passkey?
      unless admin_first_passkey_proof_valid?(params[:current_password])
        render json: { errors: ["Admin accounts add their first passkey with their password."] }, status: :unprocessable_content
        return
      end
    elsif passkey_proof_needed? && !current_password_or_code_valid?(params[:current_password], params[:email_code])
      message = current_user.has_password? ? "Incorrect current password." : "That code didn't work. Send a new one and try again."
      render json: { errors: [message] }, status: :unprocessable_content
      return
    end

    webauthn_credential = ::WebAuthn::Credential.from_create(params)

    begin
      webauthn_credential.verify(session[:webauthn_registration_challenge], user_verification: true)

      credential = current_user.webauthn_credentials.build(
        external_id: webauthn_credential.id,
        public_key: webauthn_credential.public_key,
        nickname: params[:nickname] || "Passkey #{current_user.webauthn_credentials.count + 1}",
        sign_count: webauthn_credential.sign_count
      )

      if credential.save
        # Creating a passkey with user verification proves it as well as using one.
        # (An admin who already has passkeys only gets here after a passkey check.)
        AdminAccess.record_passkey!(session, current_user)
        UserMailer.passkey_added(current_user, credential.nickname).deliver_later
        render json: { status: "ok" }, status: :ok
      else
        render json: { errors: credential.errors.full_messages }, status: :unprocessable_content
      end
    rescue WebAuthn::VerificationError => e
      render json: { errors: [e.message] }, status: :unprocessable_content
    ensure
      session.delete(:webauthn_registration_challenge)
    end
  end

  def destroy
    credential = current_user.webauthn_credentials.find(params[:id])
    # An admin's passkeys stay (AdminAccounts): only the Rails console removes one.
    if credential.destroy
      redirect_to security_path, notice: "Passkey removed."
    else
      redirect_to security_path, alert: credential.errors.full_messages.to_sentence
    end
  end
end
