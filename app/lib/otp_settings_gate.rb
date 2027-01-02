# frozen_string_literal: true

# In front of devise-otp's settings controllers (OtpTokensController, OtpPersistenceController):
# OtpSettingsAccess decides who gets in.
module OtpSettingsGate
  private

  def ensure_credentials_refresh
    ensure_resource!
    redirect_to refresh_user_otp_credential_path unless OtpSettingsAccess.allowed?(resource, session)
  end
end
