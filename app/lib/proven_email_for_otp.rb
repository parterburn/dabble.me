# frozen_string_literal: true

# Two-factor sign-in can only be turned on once the account has proven its address
# (EmailSignIn.unproven?). Accounts made by emailed code already have. The settings page asks
# the rest for a code first (devise/otp_tokens/_confirm_email), which ConfirmationCodesController
# checks.
#
# This covers devise-otp's own pages. The app's form posts to SessionsController#validate_otp,
# which makes the same check.
module ProvenEmailForOtp
  def edit
    return redirect_to(user_otp_token_path) if EmailSignIn.unproven?(resource)

    super
  end

  def update
    return redirect_to(user_otp_token_path) if EmailSignIn.unproven?(resource)

    super
  end
end
