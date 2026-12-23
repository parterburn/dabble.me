# frozen_string_literal: true

require "rails_helper"

# The first page after sign-up, in a browser: starters, saving, and coming back from the inbox.
RSpec.describe "First page after sign-up", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: ProTrial::PLAN, pro_trial_ends_at: 14.days.from_now) }

  before do
    sign_in user
    visit today_path
  end

  it "adds a starter after what's written and saves the entry" do
    fill_in "How’s your day going?", with: "Busy one."
    click_button "The best part of today was…"
    find_field("How’s your day going?").send_keys("lunch outside.")
    click_button "Save my first entry"

    expect(page).to have_content("Your first entry is saved")
    expect(page).to have_content("The best part of today was lunch outside.")
    expect(user.entries.sole.text_body).to include("Busy one.")
  end

  it "saves a starter picked after trying to save nothing but spaces" do
    fill_in "How’s your day going?", with: "   "
    click_button "Save my first entry"
    click_button "Today I'm grateful for…"
    click_button "Save my first entry"

    expect(page).to have_content("Your first entry is saved")
  end

  it "shows the entry their email reply made when they come back, but never drops their writing" do
    fill_in "How’s your day going?", with: "Half a thought"
    FactoryBot.create(:entry, user: user, body: "<p>From my inbox</p>", date: Time.current.in_time_zone(user.send_timezone).to_date)
    page.execute_script("document.dispatchEvent(new Event('visibilitychange'))")
    expect(find_field("How’s your day going?").value).to eq "Half a thought"

    fill_in "How’s your day going?", with: ""
    page.execute_script("document.dispatchEvent(new Event('visibilitychange'))")
    expect(page).to have_content("From my inbox")
  end
end
