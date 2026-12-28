# frozen_string_literal: true

require "rails_helper"

# Settings → Daily reminder on an Android phone (daily_reminder.js). The browser here can't reach
# a push service, so its answer is made up; the rest is real.
RSpec.describe "Turning on the daily reminder", :js, type: :feature do
  let(:user) { FactoryBot.create(:user) }
  let(:browser) { page.driver.browser }

  before do
    with_vapid_keys
    browser.execute_cdp("Network.setUserAgentOverride", userAgent: PushReminderHelpers::ANDROID)
    details = push_details
    @script = browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)["identifier"]
      Notification.requestPermission = () => Promise.resolve(window.answer || "granted");
      Object.defineProperty(Notification, "permission", { get: () => sessionStorage.push ? "granted" : "default" });
      const subscription = {
        toJSON: () => ({ endpoint: "#{details[:endpoint]}", keys: { p256dh: "#{details[:p256dh_key]}", auth: "#{details[:auth_key]}" } }),
        unsubscribe: () => { sessionStorage.removeItem("push"); return Promise.resolve(true); }
      };
      PushManager.prototype.getSubscription = () => Promise.resolve(sessionStorage.push ? subscription : null);
      PushManager.prototype.subscribe = () => { sessionStorage.push = "1"; return Promise.resolve(subscription); };
    JS
    sign_in user
    visit edit_user_registration_path
  end

  after do
    browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: @script)
    browser.execute_cdp("Network.setUserAgentOverride", userAgent: "")
  end

  it "saves the time, changes it and turns it off" do
    within("#daily-reminder") do
      select "9:00 PM", from: "Time"
      click_button "Turn on"
      expect(page).to have_text("On for this phone, every day at 9:00 PM.")
      expect(PushReminder.sole).to have_attributes(user: user, hour: 21)

      select "7:00 AM", from: "Time"
      expect(page).to have_text("every day at 7:00 AM.")
      expect(PushReminder.sole.hour).to eq 7
    end

    visit edit_user_registration_path
    within("#daily-reminder") do
      expect(page).to have_text("every day at 7:00 AM.")
      click_button "Turn off"
      expect(page).to have_text("Off for this phone.").and have_button("Turn on")
    end
    expect(PushReminder.count).to eq 0
  end

  it "says so when the browser's push service isn't one we send to" do
    stub_const("PushReminder::PUSH_HOSTS", ["push.example.com"])
    within("#daily-reminder") do
      click_button "Turn on"
      expect(page).to have_text("This browser can't get reminders.").and have_button("Turn on")
    end
  end

  it "says what to do when notifications are blocked" do
    page.execute_script("window.answer = 'denied'")
    within("#daily-reminder") do
      click_button "Turn on"
      expect(page).to have_text("Notifications are blocked for this site.").and have_button("Turn on")
    end
    expect(PushReminder.count).to eq 0
  end
end
