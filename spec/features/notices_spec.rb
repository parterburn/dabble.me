require "rails_helper"

RSpec.describe "Notices", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Forever", frequency: ["Sun"]) }
  let(:entry) { user.entries.create!(date: Date.current, body: "<p>Pancakes</p>") }

  before { sign_in user }

  it "says a save worked in a pill that takes no room and goes away" do
    visit edit_entry_path(entry)
    click_button "Save"

    expect(page).to have_css(".s-notice-pill", text: /\AEntry saved\z/)
    expect(page).to have_no_css("main .s-notice-pill, .s-notice-card")
    expect(page).to have_no_css(".s-notice-pill", visible: :all, wait: 8)
  end

  it "keeps an error until it's dismissed" do
    visit export_path("gone")

    within(".s-notice-card--error[role=alert]") do
      expect(page).to have_text("That export wasn't found.")
      click_button "Dismiss"
    end
    expect(page).to have_no_css(".s-notice-card")
  end
end
