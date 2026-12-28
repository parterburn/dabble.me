# frozen_string_literal: true

require "rails_helper"

RSpec.describe "The daily reminder on Android", type: :request do
  let(:user) { FactoryBot.create(:user) }
  let(:android) { { "User-Agent" => PushReminderHelpers::ANDROID } }

  before { with_vapid_keys }

  def turn_on(**details)
    put push_reminder_path, params: { push_reminder: push_details(**details) }, as: :json
  end

  it "is offered in Settings on Android only, and only with keys" do
    sign_in user
    get edit_user_registration_path, headers: android
    expect(response.body).to include('id="daily-reminder"')
    expect(response.body[/data-key="([^"]+)"/, 1]).to match(/\A[\w-]{87}\z/) # as the browser wants it: no "=" at the end

    get edit_user_registration_path, headers: { "User-Agent" => "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) Safari/604.1" }
    expect(response.body).not_to include('id="daily-reminder"')

    stub_const("ENV", ENV.to_h.except("VAPID_PUBLIC_KEY"))
    get edit_user_registration_path, headers: android
    expect(response.body).not_to include('id="daily-reminder"')
  end

  it "is kept encrypted, changed in place and turned off" do
    sign_in user
    turn_on
    expect(response).to have_http_status(:no_content)
    reminder = PushReminder.sole
    expect(reminder).to have_attributes(user: user, hour: 20)
    expect(%i[endpoint p256dh_key auth_key].map { |column| ciphertext?(stored_value(reminder, column)) }).to all(be true)

    put push_reminder_path, params: { push_reminder: push_details.merge(hour: "7") }, as: :json
    expect(PushReminder.sole.hour).to eq 7

    delete push_reminder_path
    expect(PushReminder.count).to eq 0
  end

  it "ends when the phone signs out, or is signed out from the Sessions list" do
    sign_in user
    turn_on
    expect { delete destroy_user_session_path }.to change(PushReminder, :count).to(0)

    sign_in user
    turn_on
    expect { user.sign_out_everywhere! }.to change(PushReminder, :count).to(0)
  end

  it "moves to whoever last turned it on in that browser" do
    other = FactoryBot.create(:user)
    session = other.user_sessions.create!(kind: "web", last_active_at: Time.current)
    PushReminder.turn_on(session, push_details)

    sign_in user
    turn_on
    expect(PushReminder.sole.user).to eq user
  end

  it "won't send to an address that isn't a push service's" do
    sign_in user
    ["https://example.com/x", "http://fcm.googleapis.com/x", "https://fcm.googleapis.com:8443/x", "https://a@fcm.googleapis.com/x",
     "https://fcm.googleapis.com.example.com/x", "https://169.254.169.254/", "not an address", nil].each do |endpoint|
      put push_reminder_path, params: { push_reminder: push_details.merge(endpoint: endpoint) }, as: :json
      expect(response).to have_http_status(:unprocessable_content), endpoint.inspect
    end
    put push_reminder_path, params: { push_reminder: push_details.merge(auth_key: "short") }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    put push_reminder_path, params: { push_reminder: push_details.merge(hour: 24) }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(PushReminder.count).to eq 0
  end

  it "needs a sign-in" do
    turn_on
    expect(response).to have_http_status(:unauthorized)
  end

  it "serves the service worker to a page that asks for it" do
    get "/sw.js", headers: { "Referer" => "http://www.example.com/users/edit" }
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq "text/javascript"
    expect(response.body).to include("showNotification")
  end
end
