# frozen_string_literal: true

# devise-otp's OtpCredentialsController, recording what this browser proved for
# OtpSettingsAccess. "Confirm it's you" asks for an authenticator or recovery code while
# two-factor is on. While it's off it asks for the password, or for a code emailed to an account
# that has none (an email-code sign-up, or an admin whose password was removed: AdminAccounts).
module OtpSettingsRefresh
  def update
    super
    OtpSettingsAccess.confirm_second_factor(session) if warden.authenticated?(resource_name)
  end

  def set_refresh
    ensure_resource!
    return failed_refresh unless refreshed?

    OtpSettingsAccess.confirm(session)
    respond_with resource, location: user_otp_token_path
  end

  private

  def refreshed?
    fields = params[resource_name]
    return false unless fields.is_a?(ActionController::Parameters)

    if resource.otp_enabled?
      valid = resource.validate_otp_or_recovery_token(fields[:otp_code].to_s.gsub(/\D/, "")).present?
      OtpSettingsAccess.confirm_second_factor(session) if valid
      valid
    elsif resource.has_password?
      resource.valid_password?(fields[:refresh_password].to_s)
    else
      EmailCode.confirm(resource, fields[:email_code].to_s).present?
    end
  end
end
