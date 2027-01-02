# frozen_string_literal: true

Rails.application.config.to_prepare do
  DeviseOtp::Devise::OtpCredentialsController.prepend(OtpSettingsRefresh)
  DeviseOtp::Devise::OtpTokensController.prepend(OtpTokenSettings)
  DeviseOtp::Devise::OtpPersistenceController.prepend(OtpSettingsGate)
end
