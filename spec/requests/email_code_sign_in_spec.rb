# frozen_string_literal: true

require "rails_helper"

# Passwordless sign-in and sign-up by emailed code (EmailSignIn, EmailCode): the iOS app's
# /api/v1/session/code and the web's /users/sign_in/code.
RSpec.describe "Email-code sign-in and sign-up", type: :request do
  include ActiveSupport::Testing::TimeHelpers
  include ActiveJob::TestHelper

  # Deliver the emails (codes, welcome) as they're queued, to read the codes back.
  around { |example| perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob) { example.run } }

  let!(:mobile_app) { MobileApp.ensure_application! }
  let(:password) { "correct-horse-battery" }
  let!(:user) { create(:user, email: "writer@example.com", password: password) }

  # Accounts made in these specs count as older than the unclaimed-account cut-off, unless a
  # spec says otherwise ("an unclaimed account made by password" below).
  before do
    ActionMailer::Base.deliveries.clear
    stub_const("EmailSignIn::UNCLAIMED_FROM", 1.year.from_now)
  end

  def json
    JSON.parse(response.body)
  end

  def bearer(token)
    { "Authorization" => "Bearer #{token}" }
  end

  def code_emails
    ActionMailer::Base.deliveries.select { |mail| mail.subject.to_s.match?(/\A\d{6} is your Dabble Me/) }
  end

  def last_code(to: nil)
    mails = code_emails
    mails = mails.select { |mail| mail.to.include?(to) } if to
    mails.last.subject[/\A\d{6}/]
  end

  def send_app_code(email)
    post "/api/v1/session/code", params: { email: email }, as: :json
  end

  def verify_app_code(email, code, otp_code: nil)
    post "/api/v1/session/code/verify", params: { email: email, code: code, otp_code: otp_code }.compact, as: :json
  end

  describe "EmailCode" do
    it "stores only digests: not the code, not the address" do
      code = EmailCode.issue!("someone@example.com", purpose: "sign_in")
      row = EmailCode.last
      expect(row.attributes.values.map(&:to_s).join(" ")).not_to include(code)
      expect(row.attributes.values.map(&:to_s).join(" ")).not_to include("someone@example.com")
    end

    it "works once" do
      code = EmailCode.issue!("someone@example.com", purpose: "sign_in")
      expect(EmailCode.redeem("someone@example.com", code, purpose: "sign_in")).to be(true)
      expect(EmailCode.redeem("someone@example.com", code, purpose: "sign_in")).to be(false)
    end

    it "keeps a sign-in code for sign-in only" do
      code = EmailCode.issue!("someone@example.com", purpose: "sign_in")
      expect(EmailCode.redeem("someone@example.com", code, purpose: "confirm")).to be(false)
      expect(EmailCode.redeem("other@example.com", code, purpose: "sign_in")).to be(false)
    end

    it "runs out after its lifetime" do
      code = EmailCode.issue!("someone@example.com", purpose: "sign_in")
      travel EmailCode::LIFETIME + 1.second do
        expect(EmailCode.redeem("someone@example.com", code, purpose: "sign_in")).to be(false)
      end
    end

    it "stops working after too many wrong guesses" do
      code = EmailCode.issue!("someone@example.com", purpose: "sign_in")
      wrong = code == "000000" ? "111111" : "000000"
      EmailCode::MAX_ATTEMPTS.times { EmailCode.redeem("someone@example.com", wrong, purpose: "sign_in") }
      expect(EmailCode.redeem("someone@example.com", code, purpose: "sign_in")).to be(false)
    end

    it "stops taking guesses for the day, whatever new codes are sent" do
      wrong = "999999"
      (EmailCode::DAILY_FAILURES / EmailCode::MAX_ATTEMPTS).times do |i|
        travel_to(Time.current + (i * 2).minutes) do
          EmailCode.issue!("someone@example.com", purpose: "sign_in")
          EmailCode::MAX_ATTEMPTS.times { EmailCode.redeem("someone@example.com", wrong, purpose: "sign_in") }
        end
      end
      travel 2.hours do
        code = EmailCode.issue!("someone@example.com", purpose: "sign_in")
        expect(EmailCode.redeem("someone@example.com", code, purpose: "sign_in")).to be(false)
      end
    end

    it "keeps the code before a resend working, and voids the rest once one is used" do
      first = EmailCode.issue!("someone@example.com", purpose: "sign_in")
      second = EmailCode.issue!("someone@example.com", purpose: "sign_in")
      expect(EmailCode.redeem("someone@example.com", first, purpose: "sign_in")).to be(true)
      expect(EmailCode.redeem("someone@example.com", second, purpose: "sign_in")).to be(false)
    end

    it "limits how often an address gets a code" do
      EmailCode.issue!("someone@example.com", purpose: "sign_in")
      expect(EmailCode.send_status("someone@example.com", purpose: "sign_in")).to eq(:too_soon)
      travel 1.minute do
        expect(EmailCode.send_status("someone@example.com", purpose: "sign_in")).to eq(:ok)
        (EmailCode::SENDS_PER_HOUR - 1).times { EmailCode.issue!("someone@example.com", purpose: "sign_in") }
      end
      travel 5.minutes do
        expect(EmailCode.send_status("someone@example.com", purpose: "sign_in")).to eq(:too_many)
      end
    end

    it "is cleaned up after a couple of days" do
      EmailCode.issue!("someone@example.com", purpose: "sign_in")
      travel(EmailCode::KEEP_FOR + 1.minute) { EmailCodeCleanupWorker.new.perform }
      expect(EmailCode.count).to eq(0)
    end
  end

  describe "the app (POST /api/v1/session/code)" do
    it "answers the same for an address with an account and one without, and makes no account" do
      send_app_code("Writer@Example.com ")
      known = [response.status, json.except("email")]
      send_app_code("nobody@example.com")
      unknown = [response.status, json.except("email")]

      expect(known).to eq(unknown)
      expect(response).to have_http_status(:accepted)
      expect(json["email"]).to eq("nobody@example.com")
      expect(User.find_by(email: "nobody@example.com")).to be_nil
      expect(code_emails.map(&:to)).to eq([["writer@example.com"], ["nobody@example.com"]])
    end

    it "words the email for a sign-in or a new account" do
      send_app_code(user.email)
      send_app_code("nobody@example.com")
      expect(code_emails.first.text_part.body.to_s).to include("sign in")
      expect(code_emails.last.text_part.body.to_s).to include("create your Dabble Me account")
    end

    it "refuses something that isn't an email" do
      send_app_code("not-an-email")
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json["error"]).to eq("invalid_email")
      expect(code_emails).to be_empty
    end

    it "says a code just went out instead of sending another straight away" do
      send_app_code(user.email)
      send_app_code(user.email)
      expect(response).to have_http_status(:too_many_requests)
      expect(json["error"]).to eq("too_soon")
      expect(code_emails.size).to eq(1)
    end
  end

  describe "the app (POST /api/v1/session/code/verify)" do
    it "signs an existing account in, leaving its password alone" do
      send_app_code(user.email)
      verify_app_code(user.email, last_code)

      expect(response).to have_http_status(:ok)
      expect(json).to include("token_type" => "Bearer", "created" => false)
      expect(json["passkey_setup_token"]).to be_present
      expect(Doorkeeper::AccessToken.last.resource_owner_id).to eq(user.id)
      expect(user.reload.valid_password?(password)).to be(true)
      expect(user.email_verified_at).to be_present

      get "/api/v1/me", headers: bearer(json["access_token"])
      expect(JSON.parse(response.body)).to include("email" => user.email, "has_password" => true)
    end

    it "makes the account for a new address only once its code is entered" do
      send_app_code("New.Writer@example.com")
      expect(User.find_by(email: "new.writer@example.com")).to be_nil

      expect { verify_app_code("new.writer@example.com", last_code) }.to change(User, :count).by(1)
      expect(response).to have_http_status(:created)
      expect(json["created"]).to be(true)
      expect(json["access_token"]).to be_present

      created = User.find_by(email: "new.writer@example.com")
      expect(created.has_password?).to be(false)
      expect(created.email_verified_at).to be_present
      expect(created.first_name).to be_nil
      expect(ActionMailer::Base.deliveries.map(&:subject)).to include("Let's write your first Dabble Me entry")

      get "/api/v1/me", headers: bearer(json["access_token"])
      expect(JSON.parse(response.body)["has_password"]).to be(false)
    end

    it "records the platform the app says it is" do
      send_app_code("droid@example.com")
      post "/api/v1/session/code/verify", params: { email: "droid@example.com", code: last_code, platform: "android_app" }, as: :json
      expect(User.find_by!(email: "droid@example.com").signup_platform).to eq("android_app")
    end

    it "leaves nothing behind for a mistyped address that never gets its code" do
      send_app_code("writer@gmial.com")
      expect(User.find_by(email: "writer@gmial.com")).to be_nil
      expect(EmailCode.count).to eq(1)
    end

    it "refuses a wrong code the same way for any address" do
      send_app_code(user.email)
      verify_app_code(user.email, "000000")
      known = json
      verify_app_code("nobody@example.com", "000000")
      expect(response).to have_http_status(:unauthorized)
      expect(json).to eq(known)
      expect(json["error"]).to eq("invalid_code")
      expect(Doorkeeper::AccessToken.count).to eq(0)
    end

    it "refuses a code used once already" do
      send_app_code(user.email)
      code = last_code
      verify_app_code(user.email, code)
      verify_app_code(user.email, code)
      expect(response).to have_http_status(:unauthorized)
    end

    it "makes no account once a closing is announced" do
      SiteClosure.create!(closes_on: SiteClosure.today + 30)
      send_app_code("late@example.com")
      verify_app_code("late@example.com", last_code)
      expect(response).to have_http_status(:forbidden)
      expect(json["error"]).to eq("signups_closed")
      expect(User.find_by(email: "late@example.com")).to be_nil
    end

    context "with two-factor authentication on" do
      before do
        user.generate_otp_secret
        user.update!(otp_enabled: true, otp_enabled_on: Time.current)
      end

      it "asks for the authenticator code after the emailed one, without using the emailed one up" do
        send_app_code(user.email)
        code = last_code
        verify_app_code(user.email, code)
        expect(response).to have_http_status(:unauthorized)
        expect(json["error"]).to eq("otp_required")

        verify_app_code(user.email, code, otp_code: "000000")
        expect(json["error"]).to eq("invalid_otp")

        verify_app_code(user.email, code, otp_code: ROTP::TOTP.new(user.reload.otp_auth_secret).now)
        expect(response).to have_http_status(:ok)
        expect(json["access_token"]).to be_present
      end

      it "lets one emailed code buy only a few authenticator guesses" do
        send_app_code(user.email)
        code = last_code
        EmailCode::MAX_ATTEMPTS.times do
          verify_app_code(user.email, code, otp_code: "000000")
          expect(json["error"]).to eq("invalid_otp")
        end

        verify_app_code(user.email, code, otp_code: ROTP::TOTP.new(user.reload.otp_auth_secret).now)
        expect(json["error"]).to eq("invalid_code")
      end
    end

    it "keeps an account set to be deleted, as a password sign-in does" do
      user.update_column(:deleted_at, Time.current)
      send_app_code(user.email)
      verify_app_code(user.email, last_code)
      expect(json["deletion_cancelled"]).to be(true)
      expect(user.reload.deleted_at).to be_nil
    end
  end

  describe "an unclaimed account made by password (someone may have taken the address first)" do
    let(:mcp_app) do
      Doorkeeper::Application.create!(name: "RSpec MCP", uid: "rspec-claim-mcp", redirect_uri: "http://127.0.0.1/cb",
                                      scopes: "mcp:access", confidential: false)
    end
    let(:squatter_token) do
      Doorkeeper::AccessToken.create!(resource_owner_id: user.id, application_id: mcp_app.id, scopes: "mcp:access", expires_in: 2.hours)
    end

    before do
      stub_const("EmailSignIn::UNCLAIMED_FROM", 1.day.ago)
      user.webauthn_credentials.create!(external_id: SecureRandom.hex(16), public_key: SecureRandom.hex(32),
                                        nickname: "Squatter's laptop", sign_count: 0)
      user.update!(remember_created_at: Time.current)
      squatter_token
    end

    it "wipes its password, passkeys and sign-ins on the first code sign-in in the app" do
      old_salt = user.authenticatable_salt
      send_app_code(user.email)
      verify_app_code(user.email, last_code)

      expect(response).to have_http_status(:ok)
      user.reload
      expect(user.has_password?).to be(false)
      expect(user.valid_password?(password)).to be(false)
      expect(user.webauthn_credentials).to be_empty
      expect(user.remember_created_at).to be_nil
      expect(user.authenticatable_salt).not_to eq(old_salt)
      expect(user.email_verified_at).to be_present
      expect(squatter_token.reload.revoked_at).to be_present
      expect(Doorkeeper::AccessToken.where(resource_owner_id: user.id, revoked_at: nil).count).to eq(1)
    end

    it "wipes them on the web too, and signs the owner straight in" do
      post email_codes_path, params: { user: { email: user.email } }
      post verify_email_code_path, params: { code: last_code }

      # Its passkeys were wiped, so the passkey offer comes first (PasskeyOffer).
      expect(response).to redirect_to(passkeys_offer_path)
      user.reload
      expect(user.has_password?).to be(false)
      expect(user.webauthn_credentials).to be_empty
      expect(squatter_token.reload.revoked_at).to be_present
    end

    it "wipes nothing the second time, once the address is proven" do
      send_app_code(user.email)
      verify_app_code(user.email, last_code)
      user.reload.update!(password: "a-new-password-1", password_confirmation: "a-new-password-1")

      travel 1.minute do
        send_app_code(user.email)
        verify_app_code(user.email, last_code)
      end
      expect(user.reload.valid_password?("a-new-password-1")).to be(true)
    end

    it "rotates the posting address, so entries mailed to the old one stop landing" do
      old_key = user.user_key
      send_app_code(user.email)
      verify_app_code(user.email, last_code)
      expect(user.reload.user_key).not_to eq(old_key)

      notice = ActionMailer::Base.deliveries.find { |mail| mail.subject == "Your new Dabble Me posting address" }
      expect(notice.to).to eq([user.email])
      expect(notice.text_part.body.decoded).to include("You signed in with an emailed code", "#{user.user_key}@")
    end

    it "treats an older account moved onto a new address as unclaimed until that address is proven" do
      stub_const("EmailSignIn::UNCLAIMED_FROM", 1.year.from_now)
      user.update_column(:email_verified_at, Time.current)
      user.update!(email: "someone-else@example.com")
      expect(user.reload.email_verified_at).to be_nil

      send_app_code("someone-else@example.com")
      verify_app_code("someone-else@example.com", last_code(to: "someone-else@example.com"))
      expect(response).to have_http_status(:ok)
      user.reload
      expect(user.has_password?).to be(false)
      expect(user.webauthn_credentials).to be_empty
      expect(user.email_verified_at).to be_present
    end

    it "leaves an account from before the cut-off alone" do
      stub_const("EmailSignIn::UNCLAIMED_FROM", 1.year.from_now)
      send_app_code(user.email)
      verify_app_code(user.email, last_code)

      expect(user.reload.valid_password?(password)).to be(true)
      expect(user.webauthn_credentials.count).to eq(1)
      expect(squatter_token.reload.revoked_at).to be_nil
    end
  end

  describe "an account with 2FA on that never proved its address" do
    before do
      stub_const("EmailSignIn::UNCLAIMED_FROM", 1.day.ago)
      user.webauthn_credentials.create!(external_id: SecureRandom.hex(16), public_key: SecureRandom.hex(32),
                                        nickname: "Laptop", sign_count: 0)
      user.generate_otp_secret
      user.update!(otp_enabled: true, otp_enabled_on: Time.current)
    end

    def expect_nothing_wiped
      user.reload
      expect(user.otp_enabled?).to be(true)
      expect(user.valid_password?(password)).to be(true)
      expect(user.webauthn_credentials.count).to eq(1)
    end

    it "still asks for the authenticator code in the app, and wipes nothing" do
      send_app_code(user.email)
      code = last_code
      verify_app_code(user.email, code)
      expect(json["error"]).to eq("otp_required")
      expect(json["access_token"]).to be_nil
      expect_nothing_wiped

      verify_app_code(user.email, code, otp_code: ROTP::TOTP.new(user.otp_auth_secret).now)
      expect(response).to have_http_status(:ok)
      expect_nothing_wiped
    end

    it "still asks for it on the web, wipes nothing, and isn't proven by the emailed code alone" do
      post email_codes_path, params: { user: { email: user.email } }
      post verify_email_code_path, params: { code: last_code }

      expect(response.location).to include(user_otp_credential_path)
      expect_nothing_wiped
      expect(user.email_verified_at).to be_nil
      get edit_user_registration_path
      expect(response).not_to have_http_status(:ok)
    end

    it "asks for it after the account moved to another address without a code" do
      stub_const("EmailSignIn::UNCLAIMED_FROM", 1.year.from_now)
      user.update!(email: "moved@example.com")
      send_app_code("moved@example.com")
      verify_app_code("moved@example.com", last_code(to: "moved@example.com"))

      expect(json["error"]).to eq("otp_required")
      expect_nothing_wiped
    end
  end

  describe "turning 2FA on" do
    before { sign_in user }

    def turn_on_two_factor?
      user.reload
      user.generate_otp_secret unless user.otp_auth_secret?
      post validate_otp_path, params: { user: { token: ROTP::TOTP.new(user.otp_auth_secret).now } }
      user.reload.otp_enabled?
    end

    it "needs the address proven first, with a code sent to it" do
      stub_const("EmailSignIn::UNCLAIMED_FROM", 1.day.ago)
      get user_otp_token_path
      expect(response.body).to include("Confirm your email first")
      expect(response.body).not_to include(validate_otp_path)
      expect(turn_on_two_factor?).to be(false)

      # devise-otp's own form, which the app doesn't link to.
      put user_otp_token_path, params: { confirmation_code: ROTP::TOTP.new(user.otp_auth_secret).now }
      expect(user.reload.otp_enabled?).to be(false)

      post confirmation_code_path, headers: { "HTTP_REFERER" => user_otp_token_url }
      expect(response).to redirect_to(user_otp_token_url)
      code = ActionMailer::Base.deliveries.last.subject[/\A\d{6}/]

      wrong = code == "000000" ? "111111" : "000000"
      post verify_confirmation_code_path, params: { user: { email_code: wrong } }
      expect(user.reload.email_verified_at).to be_nil
      expect(turn_on_two_factor?).to be(false)

      post verify_confirmation_code_path, params: { user: { email_code: code } }
      expect(response).to redirect_to(user_otp_token_path)
      expect(user.reload.email_verified_at).to be_present
      expect(user.valid_password?(password)).to be(true)
      get user_otp_token_path
      expect(response.body).to include(validate_otp_path)
      expect(turn_on_two_factor?).to be(true)
    end

    it "asks nothing extra of an account from before the cut-off" do
      get user_otp_token_path
      expect(response.body).not_to include("Confirm your email first")
      expect(turn_on_two_factor?).to be(true)
    end
  end

  describe "claiming an address signs out every device the account had" do
    before do
      https!
      stub_const("EmailSignIn::UNCLAIMED_FROM", 1.day.ago)
      stub_const("WebSessions::TRACKING_STARTED_AT", 1.day.ago)
    end

    # A browser of the account's earlier holder, with its own cookies.
    def old_browser_signed_in
      open_session do |browser|
        browser.https!
        yield browser
      end
    end

    def signed_in?(browser = self)
      browser.get entries_path
      !browser.response.location.to_s.include?("sign_in")
    end

    def claim_on_the_web(email)
      post email_codes_path, params: { user: { email: email } }
      post verify_email_code_path, params: { code: last_code(to: email) }
    end

    # Signed out for good: not by its session cookie, nor by its remember cookie after a restart.
    def expect_signed_out(browser)
      expect(signed_in?(browser)).to be(false)
      browser.cookies.delete("_dabbleme_session")
      expect(signed_in?(browser)).to be(false)
    end

    it "ends the earlier holder's browsers when the account had a password" do
      old = old_browser_signed_in do |browser|
        browser.post user_session_path, params: { user: { email: user.email, password: password } }
      end
      expect(signed_in?(old)).to be(true)

      claim_on_the_web(user.email)

      expect(user.reload.has_password?).to be(false)
      expect_signed_out(old)
      expect(signed_in?).to be(true)
      expect(user.user_sessions.count).to eq(1)
    end

    it "ends them when the account had no password, so nothing about the password changed" do
      # The first holder proves the address by code (which wipes the password), then the account
      # is moved onto another address without a code to that inbox, as an admin edit does.
      old = old_browser_signed_in do |browser|
        browser.post email_codes_path, params: { user: { email: user.email } }
        browser.post verify_email_code_path, params: { code: last_code(to: user.email) }
      end
      user.reload.update!(email: "moved@example.com")
      expect(user.reload.has_password?).to be(false)
      expect(user.email_verified_at).to be_nil
      expect(signed_in?(old)).to be(true)

      claim_on_the_web("moved@example.com")

      expect_signed_out(old)
      expect(signed_in?).to be(true)
      # Still the claimer's after a browser restart: their remember cookie carries the new salt.
      cookies.delete("_dabbleme_session")
      expect(signed_in?).to be(true)
    end

    it "ends the earlier holder's app and connected apps when claimed in the app" do
      app_token = MobileApp.issue_token!(user)
      claude = Doorkeeper::Application.create!(name: "Claude", redirect_uri: "https://claude.ai/callback",
                                               confidential: false, scopes: "mcp:access")
      grant = Doorkeeper::AccessGrant.create!(application: claude, resource_owner_id: user.id, scopes: "mcp:access",
                                              redirect_uri: "https://claude.ai/callback", expires_in: 10.minutes,
                                              token: SecureRandom.hex(32))
      old = old_browser_signed_in do |browser|
        browser.post user_session_path, params: { user: { email: user.email, password: password } }
      end

      send_app_code(user.email)
      verify_app_code(user.email, last_code)

      expect(response).to have_http_status(:ok)
      expect(app_token.reload).to be_revoked
      expect(grant.reload).to be_revoked
      expect_signed_out(old)
      get "/api/v1/me", headers: bearer(json["access_token"])
      expect(response).to have_http_status(:ok)
    end
  end

  describe "an account with no password, in the app" do
    let(:passwordless) do
      send_app_code("nopass@example.com")
      verify_app_code("nopass@example.com", last_code)
      User.find_by!(email: "nopass@example.com")
    end
    let(:token) { MobileApp.issue_token!(passwordless).plaintext_token }

    it "can't sign in with a blank or guessed password" do
      passwordless
      post "/api/v1/session", params: { email: "nopass@example.com", password: "" }, as: :json
      expect(json["error"]).to eq("invalid_credentials")
    end

    it "still spends a password hash on a guess, so its timing doesn't stand out" do
      passwordless
      expect(Devise::Encryptor).to receive(:compare).and_call_original
      expect(passwordless.valid_password?("guess")).to be(false)
    end

    it "deletes the account with an emailed code in place of the password" do
      post "/api/v1/confirmation_code", headers: bearer(token), as: :json
      expect(response).to have_http_status(:accepted)
      code = ActionMailer::Base.deliveries.last.subject[/\A\d{6}/]

      post "/api/v1/account_deletion", params: { email_code: "000000" }, headers: bearer(token), as: :json
      expect(response).to have_http_status(:forbidden)

      post "/api/v1/account_deletion", params: { email_code: code }, headers: bearer(token), as: :json
      expect(response).to have_http_status(:ok)
      expect(passwordless.reload.deleted_at).to be_present
    end

    it "adds a passkey with an emailed code: the options hand back a setup token for the passkey" do
      post "/api/v1/confirmation_code", headers: bearer(token), as: :json
      code = ActionMailer::Base.deliveries.last.subject[/\A\d{6}/]

      post "/api/v1/passkeys/options", params: { email_code: code }, headers: bearer(token), as: :json
      expect(response).to have_http_status(:ok)
      expect(json["setup_token"]).to be_present
      expect(json["challenge_token"]).to be_present

      # Used up: the same code doesn't work twice.
      post "/api/v1/passkeys/options", params: { email_code: code }, headers: bearer(token), as: :json
      expect(response).to have_http_status(:forbidden)
    end

    it "won't take another account's confirmation code" do
      post "/api/v1/confirmation_code", headers: bearer(token), as: :json
      code = ActionMailer::Base.deliveries.last.subject[/\A\d{6}/]
      other = MobileApp.issue_token!(user).plaintext_token

      post "/api/v1/account_deletion", params: { email_code: code }, headers: bearer(other), as: :json
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "an account with a password, in the app" do
    let(:token) { MobileApp.issue_token!(user).plaintext_token }

    it "won't email a confirmation code or accept one in place of the password" do
      post "/api/v1/confirmation_code", headers: bearer(token), as: :json
      expect(response).to have_http_status(:forbidden)
      expect(json["error"]).to eq("password_required")

      code = EmailCode.issue!(user.email, purpose: "confirm", user: user)
      post "/api/v1/account_deletion", params: { email_code: code }, headers: bearer(token), as: :json
      expect(response).to have_http_status(:forbidden)
      expect(json["error"]).to eq("incorrect_password")
      expect(user.reload.deleted_at).to be_nil

      post "/api/v1/passkeys/options", params: { email_code: code }, headers: bearer(token), as: :json
      expect(response).to have_http_status(:forbidden)
      expect(json["error"]).to eq("incorrect_password")
    end
  end

  describe "the web" do
    def send_web_code(email, **extra)
      post email_codes_path, params: { user: { email: email } }.merge(extra)
    end

    it "asks only for an email on Log in and Sign up" do
      get new_user_session_path
      expect(response.body).to include('name="user[email]"')
      expect(response.body).to include('autocomplete="username webauthn"')
      expect(response.body).not_to include('name="user[password]"')

      get new_user_registration_path
      expect(response.body).to include('name="user[email]"')
      expect(response.body).not_to include('name="user[password]"')
    end

    it "shows the same code page for an address with an account and one without" do
      send_web_code(user.email)
      expect(response).to redirect_to(email_code_path)
      follow_redirect!
      known = response.body.gsub(user.email, "EMAIL").gsub(CGI.escape(user.email), "EMAIL")

      reset!
      send_web_code("nobody@example.com")
      follow_redirect!
      unknown = response.body.gsub("nobody@example.com", "EMAIL").gsub(CGI.escape("nobody@example.com"), "EMAIL")

      strip = ->(html) { html.gsub(/name="authenticity_token" value="[^"]+"/, "").gsub(/<meta name="csrf-token"[^>]+>/, "").gsub(/ nonce="[^"]+"/, "") }
      expect(strip.call(unknown)).to eq(strip.call(known))
      expect(response.body).to include("Wrong email?")
      expect(response.body).to include('autocomplete="one-time-code"')
      expect(response.body).to include("Use password instead")
    end

    it "sends no code when the captcha fails" do
      allow_any_instance_of(EmailCodesController).to receive(:valid_captcha?).and_return(false)
      send_web_code(user.email)
      expect(response).to redirect_to(new_user_session_path(email: user.email))
      expect(flash[:alert]).to include("captcha")
      expect(code_emails).to be_empty
    end

    it "signs an existing account in with the code" do
      send_web_code(user.email)
      post verify_email_code_path, params: { code: last_code }
      expect(response).to redirect_to(passkeys_offer_path)
      get edit_user_registration_path
      expect(response).to have_http_status(:ok)
    end

    it "makes a new account with the code, with no password" do
      send_web_code("webnew@example.com")
      expect { post verify_email_code_path, params: { code: last_code } }.to change(User, :count).by(1)
      expect(flash[:notice]).to include("Welcome to Dabble Me")
      expect(User.find_by(email: "webnew@example.com").has_password?).to be(false)
    end

    it "shows a wrong code on the code page" do
      send_web_code(user.email)
      post verify_email_code_path, params: { code: "000000" }
      expect(response).to have_http_status(:unprocessable_content)
      expect(CGI.unescapeHTML(response.body)).to include("That code didn't work")
    end

    it "sends a wrong password from the code page back to the code page" do
      send_web_code(user.email)
      post user_session_path, params: { user: { email: user.email, password: "nope-nope" }, from_code: "1" }
      expect(response).to redirect_to(email_code_path(password: 1))
    end

    it "still signs in with the password from the code page" do
      send_web_code(user.email)
      post user_session_path, params: { user: { email: user.email, password: password }, from_code: "1" }
      expect(response).to redirect_to(passkeys_offer_path)
    end

    it "asks for the 2FA code after the emailed code" do
      user.generate_otp_secret
      user.update!(otp_enabled: true, otp_enabled_on: Time.current)
      send_web_code(user.email)
      post verify_email_code_path, params: { code: last_code }
      expect(response.location).to include(user_otp_credential_path)
      get edit_user_registration_path
      expect(response).not_to have_http_status(:ok)
    end

    it "cancels a pending deletion when the emailed code signs the account back in" do
      user.update_column(:deleted_at, Time.current)
      send_web_code(user.email)
      post verify_email_code_path, params: { code: last_code }

      expect(response).to redirect_to(passkeys_offer_path)
      expect(flash[:notice]).to eq(I18n.t("devise.sessions.deletion_cancelled"))
      expect(user.reload.deleted_at).to be_nil
    end

    it "cancels a pending deletion once the authenticator code after an emailed code is accepted" do
      user.generate_otp_secret
      user.update!(otp_enabled: true, otp_enabled_on: Time.current)
      user.update_column(:deleted_at, Time.current)
      send_web_code(user.email)
      post verify_email_code_path, params: { code: last_code }
      expect(user.reload.deleted_at).to be_present

      put user_otp_credential_path, params: {
        challenge: user.otp_session_challenge,
        token: ROTP::TOTP.new(user.otp_auth_secret).now
      }

      expect(response).to redirect_to(passkeys_offer_path)
      expect(user.reload.deleted_at).to be_nil
    end

    it "puts a gift on an account made from a gift link" do
      allow(Gift).to receive(:codes).and_return({ "friends" => nil }) if Gift.respond_to?(:codes)
      gift = instance_double(Gift, code: "friends")
      allow(Gift).to receive(:find).and_return(nil)
      allow(Gift).to receive(:find).with("friends").and_return(gift)
      allow(gift).to receive(:redeem!).and_return(true)

      send_web_code("gifted@example.com", gift_code: "friends")
      post verify_email_code_path, params: { code: last_code }
      created = User.find_by(email: "gifted@example.com")
      expect(gift).to have_received(:redeem!).with(created)
      expect(ActionMailer::Base.deliveries.map(&:subject)).to include("Let's write your first Dabble Me entry")
    end

    describe "an account with no password" do
      let!(:passwordless) { User.create!(email: "nopass@example.com", passwordless_signup: true) }

      before { sign_in passwordless }

      it "confirms deleting the account with an emailed code" do
        post confirmation_code_path, headers: { "HTTP_REFERER" => delete_account_url }
        code = ActionMailer::Base.deliveries.last.subject[/\A\d{6}/]

        delete user_registration_path, params: { user: { email_code: code } }
        expect(passwordless.reload.deleted_at).to be_present
      end

      it "sets a first password with an emailed code" do
        put confirmation_code_path, headers: { "HTTP_REFERER" => security_url }
        code = ActionMailer::Base.deliveries.last.subject[/\A\d{6}/]

        put user_registration_path, params: { submit_method: "security",
                                              user: { email: passwordless.email, password: "a fine new password",
                                                      password_confirmation: "a fine new password", email_code: code } }
        expect(passwordless.reload.valid_password?("a fine new password")).to be(true)
      end

      it "refuses a change without the code" do
        put user_registration_path, params: { submit_method: "security", user: { email: "moved@example.com", email_code: "000000" } }
        expect(passwordless.reload.email).to eq("nopass@example.com")
      end

      it "shows the code field in place of the password on Account Security" do
        get security_path
        expect(response.body).to include("Email me a code")
        expect(response.body).not_to include("user[current_password]")
      end
    end
  end
end
