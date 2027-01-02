# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Access to the two-factor settings", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, email_verified_at: Time.current) }

  # The remember cookie is `secure`, so Rails only writes it on HTTPS requests.
  before { https! }

  def code = ROTP::TOTP.new(user.reload.otp_auth_secret).now
  def recovery_code = user.reload.next_otp_recovery_tokens.values.first
  def confirm(**fields) = put(refresh_user_otp_credential_path, params: { user: fields })

  def sign_in_with_password
    post user_session_path, params: { user: { email: user.email, password: user.password } }
  end

  def sign_in_with_code
    sign_in_with_password
    put user_otp_credential_path, params: { challenge: user.reload.otp_session_challenge, recovery: "false", token: code }
  end

  def expect_recheck
    expect(response).to redirect_to(refresh_user_otp_credential_path)
  end

  context "with two-factor on" do
    before do
      user.generate_otp_secret
      user.update!(otp_enabled: true, otp_enabled_on: 1.day.ago)
    end

    it "opens for 15 minutes after signing in with a code" do
      sign_in_with_code
      get user_otp_token_path
      expect(response).to have_http_status(:ok)

      travel 16.minutes do
        get user_otp_token_path
        expect_recheck
      end
    end

    it "asks again when a remember-me cookie brought the session back" do
      sign_in_with_code
      cookies.delete("_dabbleme_session")

      get user_otp_token_path
      expect_recheck
      delete user_otp_token_path
      expect_recheck
      post user_otp_persistence_path
      expect_recheck
      expect(user.reload).to be_otp_enabled
    end

    it "asks for a code after a sign-in that skipped it" do
      sign_in user
      get user_otp_token_path
      expect_recheck

      get refresh_user_otp_credential_path
      expect(response.body).to include("user[otp_code]")
      expect(response.body).not_to include("refresh_password")
    end

    it "takes only an authenticator or recovery code at the re-check" do
      sign_in user
      confirm(refresh_password: user.password)
      expect(response).to have_http_status(:unprocessable_content)
      confirm(email_code: EmailCode.issue!(user.email, purpose: "confirm", user: user))
      expect(response).to have_http_status(:unprocessable_content)
      put refresh_user_otp_credential_path, params: { user: "nothing" }
      expect(response).to have_http_status(:unprocessable_content)

      confirm(otp_code: code)
      expect(response).to redirect_to(user_otp_token_path)
      get user_otp_token_path
      expect(response).to have_http_status(:ok)

      travel 16.minutes do
        confirm(otp_code: recovery_code)
        expect(response).to redirect_to(user_otp_token_path)
        expect(user.reload.otp_recovery_counter).to eq(1)
      end
    end

    it "keeps the secret and the day it was turned on as they are" do
      sign_in_with_code
      secret = user.reload.otp_auth_secret
      enabled_on = user.otp_enabled_on

      get edit_user_otp_token_path
      expect(response).to redirect_to(user_otp_token_path)
      put user_otp_token_path, params: { confirmation_code: code }
      expect(response).to redirect_to(user_otp_token_path)
      post reset_user_otp_token_path
      expect(response).to redirect_to(user_otp_token_path)
      post validate_otp_path, params: { user: { token: code } }
      expect(response).to redirect_to(user_otp_token_path)

      user.reload
      expect(user).to be_otp_enabled
      expect(user.otp_auth_secret).to eq(secret)
      expect(user.otp_enabled_on).to eq(enabled_on)
    end

    it "gives out recovery codes only in the first 10 minutes" do
      sign_in_with_code
      get recovery_user_otp_token_path(format: :text)
      expect(response).to redirect_to(user_otp_token_path)

      user.update_column(:otp_enabled_on, nil)
      get user_otp_token_path
      expect(response).to have_http_status(:ok)
      get recovery_user_otp_token_path(format: :text)
      expect(response).to redirect_to(user_otp_token_path)

      user.update_column(:otp_enabled_on, 9.minutes.ago)
      get recovery_user_otp_token_path(format: :text)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(recovery_code)
    end

    it "emails the owner when it's turned off" do
      sign_in_with_code
      travel 10.minutes do
        expect { delete user_otp_token_path }.to have_enqueued_mail(UserMailer, :two_factor_disabled).with(user)
        expect(user.reload).not_to be_otp_enabled
      end
      travel 20.minutes do
        get user_otp_token_path
        expect(response).to have_http_status(:ok)
      end
    end
  end

  context "with two-factor off" do
    it "asks for the password again after 15 minutes, to open the page or turn it on" do
      sign_in_with_password
      get user_otp_token_path
      expect(response).to have_http_status(:ok)

      travel 16.minutes do
        post validate_otp_path, params: { user: { token: code } }
        expect_recheck
        expect(user.reload).not_to be_otp_enabled

        confirm(refresh_password: "wrong")
        expect(response).to have_http_status(:unprocessable_content)
        confirm(refresh_password: user.password)
        expect(response).to redirect_to(user_otp_token_path)

        post validate_otp_path, params: { user: { token: code } }
        expect(user.reload).to be_otp_enabled
        get user_otp_token_path
        expect(response).to have_http_status(:ok)
      end
    end

    it "asks again when a remember-me cookie brought the session back" do
      sign_in_with_password
      cookies.delete("_dabbleme_session")

      get user_otp_token_path
      expect_recheck
    end

    it "answers a missing code without turning anything on" do
      sign_in user
      post validate_otp_path
      expect(response).to have_http_status(:found)
      expect(user.reload).not_to be_otp_enabled
      expect { delete user_otp_token_path }.not_to have_enqueued_mail(UserMailer, :two_factor_disabled)
    end
  end
end
