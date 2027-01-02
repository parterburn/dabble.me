# Emails a code to a signed-in account that has no password (made by email code, EmailSignIn),
# to type where Account Security and the delete page would ask for the password. The two-factor
# page also asks an account that hasn't proven its address for one. The app's is
# Api::V1::ConfirmationCodesController.
class ConfirmationCodesController < ApplicationController
  before_action :authenticate_user!

  # POST /users/confirmation_code
  def create
    case EmailCode.send_confirmation(current_user)
    when :ok
      flash[:notice] = "We emailed a code to #{current_user.email}. Enter it below."
      flash[:show_email_code] = true
    when :too_soon then flash[:alert] = 'We just sent a code. Give it a minute to arrive.'
    else flash[:alert] = 'Too many codes. Try again in an hour.'
    end
    redirect_back(fallback_location: security_path)
  end

  # POST /users/confirmation_code/verify {user: {email_code}}: proves the account's address,
  # which the two-factor page needs before 2FA can be turned on (EmailSignIn.unproven?).
  def verify
    if EmailSignIn.prove_address!(current_user, params.dig(:user, :email_code))
      flash[:notice] = 'Your email is confirmed.'
    else
      flash[:alert] = "That code didn't work. Check the newest email from Dabble Me, or send a new code."
    end
    redirect_to user_otp_token_path
  end
end
