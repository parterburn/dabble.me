# frozen_string_literal: true

require "rails_helper"

# The parts of Settings, in the list down the side on computers (follow_page.js).
RSpec.describe "Settings with its parts down the side", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }

  before do
    FactoryBot.create(:entry, user: user, date: 2.years.ago) # so there are filters to show
    sign_in user
    page.current_window.resize_to(1280, 700)
  end

  after { page.current_window.resize_to(1400, 1400) }

  def have_marked(part)
    have_css(".s-side-nav a[aria-current=true]", text: part, count: 1)
  end

  it "goes to the part that's clicked, and marks the one on screen" do
    visit edit_user_registration_path
    expect(page).to have_marked("Plan")

    within(".s-side-nav") { click_link "Entry filters" }
    expect(page).to have_marked("Entry filters")
    expect(page.evaluate_script("document.getElementById('past-entry-filters').getBoundingClientRect().top")).to be_within(1).of(64)

    within(".s-side-nav") { click_link "Profile" } # too near the end to get to the top
    expect(page).to have_marked("Profile")

    page.execute_script("window.scrollTo(0, 0)")
    expect(page).to have_marked("Plan")

    page.execute_script("window.scrollTo(0, document.body.scrollHeight)")
    expect(page).to have_marked("Profile")
  end

  it "keeps every link on one line when it's marked" do
    visit edit_user_registration_path
    expect(page).to have_marked("Plan")
    heights = page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll(".s-side-nav .side-link"), function(link) {
        link.setAttribute("aria-current", "true");
        return link.getBoundingClientRect().height;
      })
    JS
    expect(heights.uniq.size).to eq(1), heights.inspect
  end

  it "marks Email for the old links to its two halves" do
    %w[posting-address email-schedule].each do |id|
      visit "#{edit_user_registration_path}##{id}"
      expect(page).to have_marked("Email")
    end
  end

  it "copies the posting address from the icon in its field, and says so" do
    visit edit_user_registration_path
    page.execute_script("navigator.clipboard.writeText = function(text) { window.copied = text; return window.refuse ? Promise.reject() : Promise.resolve(); };")
    button = find_button("Copy your posting address")
    button.click
    within("#posting-address") { expect(page).to have_css("[role=status]", text: "Copied").and have_css(".slab-icon--check") }
    expect(page.evaluate_script("window.copied")).to eq find_field("Your posting address", readonly: true).value
    within("#posting-address") { expect(page).to have_no_text("Copied").and have_css(".slab-icon--copy") }

    page.execute_script("window.refuse = true")
    button.click
    within("#posting-address") { expect(page).to have_css("[role=status]", text: "Couldn't copy") }
  end

  it "goes to a part from another page, with the list where it was" do
    visit security_path
    security = find(".s-side-nav a", text: "Security")
    top = security.evaluate_script("this.getBoundingClientRect().top")
    within(".s-side-nav") { click_link "Profile" }

    expect(page).to have_current_path(edit_user_registration_path, ignore_query: true)
    expect(page).to have_marked("Profile")
    expect(find(".s-side-nav a", text: "Security").evaluate_script("this.getBoundingClientRect().top")).to eq top
  end

  it "goes on from a part that's opened with the keyboard" do
    visit edit_user_registration_path
    find(".s-side-nav a", text: "Profile").send_keys(:enter)
    expect(page.evaluate_script("document.activeElement.id")).to eq "profile"
  end

  it "has the tabs at the top instead on a smaller window" do
    page.current_window.resize_to(1000, 700)
    visit edit_user_registration_path
    expect(page).to have_no_css(".s-side-nav").and have_css(".section-nav")
  end
end
