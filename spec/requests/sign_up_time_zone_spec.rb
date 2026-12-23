# frozen_string_literal: true

require "rails_helper"

# New accounts start on their owner's own time zone (SignUpTimeZone).
RSpec.describe "Time zone at sign-up", type: :request do
  include ActiveJob::TestHelper

  around { |example| perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob) { example.run } }

  before { MobileApp.ensure_application! }

  let(:email) { "new@example.com" }
  let(:account) { User.find_by!(email: email) }

  def last_code
    ActionMailer::Base.deliveries.last.subject[/\A\d{6}/]
  end

  def web_sign_in(time_zone)
    post email_codes_path, params: { user: { email: email } }
    post verify_email_code_path, params: { code: last_code, time_zone: time_zone }
  end

  it "uses the browser's on the web" do
    web_sign_in("Europe/London")
    expect(account.send_timezone).to eq "London"
  end

  it "keeps the default when the browser sends nothing usable" do
    web_sign_in("Not/AZone")
    expect(account.send_timezone).to eq "Mountain Time (US & Canada)"
  end

  it "leaves an existing account's setting alone" do
    FactoryBot.create(:user, email: email, send_timezone: "Hawaii")
    web_sign_in("Europe/London")
    expect(account.send_timezone).to eq "Hawaii"
  end

  # What the iOS app does: no zone on the sign-up itself, then X-Time-Zone on every call.
  describe "in the app" do
    def app_sign_up
      post "/api/v1/session/code", params: { email: email }, as: :json
      post "/api/v1/session/code/verify", params: { email: email, code: last_code }, as: :json
      response.parsed_body["access_token"]
    end

    def app_call(token, time_zone)
      get "/api/v1/me", headers: { "Authorization" => "Bearer #{token}", "X-Time-Zone" => time_zone }.compact
      expect(response).to have_http_status(:ok)
    end

    it "uses the phone's from the first signed-in call, after a code or a password" do
      app_call(app_sign_up, "Asia/Tokyo")
      expect(account.send_timezone).to eq "Tokyo"
      expect(response.body).to include("Tokyo")

      post "/api/v1/registration", params: { email: "other@example.com", password: "a-good-password" }, as: :json
      app_call(response.parsed_body["access_token"], "Asia/Tokyo")
      expect(User.find_by!(email: "other@example.com").send_timezone).to eq "Tokyo"
    end

    it "sets it when the app's first calls arrive together" do
      token = app_sign_up
      # Another call has made its row but not claimed the token yet (AppSessions.link_new_session).
      UserSession.start!(account, kind: "ios_app", request: ActionDispatch::TestRequest.create)
      app_call(token, "Asia/Tokyo")
      expect(account.reload.send_timezone).to eq "Tokyo"
    end

    it "sets it once, so a later choice or a second sign-in stands" do
      token = app_sign_up
      app_call(token, "Asia/Tokyo")
      account.update!(send_timezone: "Hawaii")
      app_call(token, "Asia/Tokyo")
      EmailCode.delete_all
      app_call(app_sign_up, "Asia/Tokyo")
      expect(account.reload.send_timezone).to eq "Hawaii"
    end

    it "leaves a web account alone when it first signs in to the app" do
      FactoryBot.create(:user, email: email, signup_platform: "web", send_timezone: "Hawaii")
      app_call(app_sign_up, "Asia/Tokyo")
      expect(account.send_timezone).to eq "Hawaii"
    end
  end
end
