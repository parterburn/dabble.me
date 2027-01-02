# frozen_string_literal: true

# What devise-otp's OtpTokensController may do here. Its one page is `show`, and two-factor is
# turned on only through SessionsController#validate_otp, which also checks that the account has
# proven its address (EmailSignIn.unproven?).
module OtpTokenSettings
  include OtpSettingsGate

  # devise-otp's own setup pages and reset, which nothing here links to.
  def edit = redirect_to(user_otp_token_path)
  def update = redirect_to(user_otp_token_path)
  def reset = redirect_to(user_otp_token_path)

  def recovery
    return redirect_to(user_otp_token_path) unless OtpSettingsAccess.recovery_codes_shown?(resource) && request.format.text?

    super
  end

  def destroy
    return redirect_to(user_otp_token_path) unless resource.otp_enabled?

    super
    OtpSettingsAccess.forget_second_factor(session)
    OtpSettingsAccess.confirm(session)
    UserMailer.two_factor_disabled(resource).deliver_later
  end
end
