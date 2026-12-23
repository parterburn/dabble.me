# The payment link in failed-payment emails and notices (FailedPayment). No login: the signed
# token names the account, and the link only leads to Stripe's page for the unpaid invoice,
# where they can pay with another card. Once there's nothing to pay, a page says so.
class FailedPaymentsController < ApplicationController
  def show
    @user = User.find_by_token_for(:failed_payment, params[:token].to_s)
    return redirect_to(new_user_session_path, alert: "That link no longer works. Log in to see your plan.") unless @user

    redirect_to @user.payment_failed_url, allow_other_host: true if @user.payment_failed?
  end
end
