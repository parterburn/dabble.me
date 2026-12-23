# frozen_string_literal: true

require "rails_helper"

RSpec.describe "The browser's time zone at sign-up", :js, type: :feature do
  include ActiveJob::TestHelper

  it "goes on the new account" do
    page.driver.browser.execute_cdp("Emulation.setTimezoneOverride", timezoneId: "Asia/Tokyo")
    perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob) do
      visit new_user_registration_path
      fill_in "Email", with: "tokyo@example.com"
      click_button "Create account"
      expect(page).to have_content("Check your email")
      fill_in "Code", with: ActionMailer::Base.deliveries.last.subject[/\A\d{6}/]
      expect(page).to have_content("Welcome to Dabble Me!")
    end
    expect(User.find_by!(email: "tokyo@example.com").send_timezone).to eq "Tokyo"
  ensure
    page.driver.browser.execute_cdp("Emulation.setTimezoneOverride", timezoneId: "")
  end
end
