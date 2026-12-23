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

  it "uses the phone's in the app, by code or by password" do
    headers = { "X-Time-Zone" => "Asia/Tokyo" }
    post "/api/v1/session/code", params: { email: email }, as: :json
    post "/api/v1/session/code/verify", params: { email: email, code: last_code }, headers: headers, as: :json
    expect(account.send_timezone).to eq "Tokyo"

    post "/api/v1/registration", params: { email: "other@example.com", password: "a-good-password" }, headers: headers, as: :json
    expect(User.find_by!(email: "other@example.com").send_timezone).to eq "Tokyo"
  end
end
