require 'webauthn'

# Confirms a passkey for the account that is already signed in. The admin
# pages need this every AdminAccess::PASSKEY_FRESHNESS (see
# ApplicationController#require_admin_passkey). Only the signed-in user's
# own passkeys are accepted.
class Passkeys::VerificationsController < ApplicationController
  before_action :authenticate_user!

  FAILED = { errors: ["That passkey couldn't be confirmed. Try again."] }.freeze
  CHALLENGE_KEY = :webauthn_verification_challenge
  CHALLENGE_TTL = 5.minutes
  ALLOWED_PURPOSES = %w[admin_verify delete_account].freeze

  def new
    return redirect_to(security_path) unless current_user.webauthn_credentials.exists?

    # Account Security's Add Passkey, which needs the check first.
    AdminAccess.remember_return_to!(session, security_path(anchor: "passkeys")) if params[:adding] == "passkey"
  end

  def options
    purpose = ALLOWED_PURPOSES.include?(params[:purpose]) ? params[:purpose] : "admin_verify"
    options = ::WebAuthn::Credential.options_for_get(
      allow: current_user.webauthn_credentials.pluck(:external_id),
      user_verification: "required"
    )
    session[CHALLENGE_KEY] = {
      "challenge" => options.challenge,
      "user_id" => current_user.id,
      "purpose" => purpose,
      "issued_at" => Time.current.to_i
    }

    render json: options
  end

  def self.verify_assertion(session, user, assertion_params, purpose: "admin_verify")
    stored = session.delete(CHALLENGE_KEY)
    return false unless valid_stored_challenge?(stored, user, purpose)
    return false unless valid_assertion_shape?(assertion_params)

    webauthn_credential = ::WebAuthn::Credential.from_get(assertion_params)
    credential = user.webauthn_credentials.find_by(external_id: webauthn_credential.id)
    return false unless credential

    webauthn_credential.verify(
      stored["challenge"],
      public_key: credential.public_key,
      sign_count: credential.sign_count,
      user_verification: true
    )

    credential.update!(sign_count: webauthn_credential.sign_count)
    true
  rescue WebAuthn::Error, ArgumentError
    false
  end

  def self.valid_stored_challenge?(stored, user, purpose)
    return false unless stored.is_a?(Hash)

    issued_at = stored["issued_at"]
    stored["challenge"].present? &&
      stored["user_id"] == user.id &&
      stored["purpose"] == purpose &&
      issued_at.is_a?(Integer) &&
      Time.at(issued_at) > CHALLENGE_TTL.ago
  end

  def self.valid_assertion_shape?(assertion_params)
    return false unless mapping?(assertion_params)

    response = fetch_field(assertion_params, "response")
    mapping?(response) &&
      present_strings?(assertion_params, %w[id rawId type]) &&
      present_strings?(response, %w[authenticatorData clientDataJSON signature]) &&
      optional_string?(fetch_field(response, "userHandle"))
  end

  def self.present_strings?(mapping, keys)
    keys.all? { |key| present_string?(fetch_field(mapping, key)) }
  end

  def self.optional_string?(value)
    value.nil? || value.is_a?(String)
  end

  def self.fetch_field(mapping, key)
    mapping.key?(key) ? mapping[key] : mapping[key.to_sym]
  end

  def self.present_string?(value)
    value.is_a?(String) && !value.empty?
  end

  def self.mapping?(value)
    value.is_a?(Hash) || value.is_a?(ActionController::Parameters)
  end

  def create
    return failed unless self.class.verify_assertion(session, current_user, params)

    AdminAccess.record_passkey!(session, current_user)

    render json: { status: "ok", redirect_url: AdminAccess.take_return_to!(session) || after_sign_in_path_for(current_user) }
  end

  private

  def failed
    render json: FAILED, status: :unprocessable_content
  end
end
