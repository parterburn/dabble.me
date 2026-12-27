# frozen_string_literal: true

require "rails_helper"

# One entry on its own page (entries/show): the ways to other entries, and back.
RSpec.describe "An entry's page", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let!(:entries) { (9..11).map { |day| FactoryBot.create(:entry, user: user, date: Date.new(2026, 3, day), body: "<p>The #{day}th.</p>") } }

  before { sign_in user }

  def on_phone
    page.current_window.resize_to(390, 844)
    yield
  ensure
    page.current_window.resize_to(1400, 1400)
  end

  it "goes to the entries before and after with the arrow keys" do
    visit day_entry_path(year: 2026, month: 3, day: 10)
    find("body").send_keys(:left)
    expect(page).to have_css("h1", text: "Monday, March 9, 2026")
    expect(page).to have_css("button[disabled][aria-label='Previous entry: none, this is your first']")

    find("body").send_keys(:left) # nothing before it
    find("body").send_keys(:right)
    expect(page).to have_css("h1", text: "Tuesday, March 10, 2026")
  end

  it "has the ways to other entries, and no random one" do
    visit day_entry_path(year: 2026, month: 3, day: 10)
    expect(all(".s-entry-steps a").map { |link| link["aria-label"] })
      .to eq ["Previous entry, March 9, 2026", "Calendar", "Next entry, March 11, 2026"]
  end

  it "has the way to another random entry on a random one, in place of the way back" do
    picks = [entries.first, entries.last]
    allow_any_instance_of(User).to receive(:random_entry) { picks.one? ? picks.first : picks.shift }
    visit entries_calendar_path
    visit random_entry_path
    expect(page).to have_css("h1", text: "Monday, March 9, 2026")
    expect(page).to have_no_css("a[href*='#entry-']", visible: :all)

    within("#entry-page") { click_link "Random", exact: true }
    expect(page).to have_css("h1", text: "Wednesday, March 11, 2026")
    expect(page).to have_current_path(random_entry_path)
    on_phone { expect(page).to have_css("header a[aria-label='Random entry'][href='#{random_entry_path}']") }
  end

  it "leaves the browser's own shortcuts alone" do
    visit day_entry_path(year: 2026, month: 3, day: 10)
    %i[control shift].each { |key| find("body").send_keys([key, :left]) }
    expect(page).to have_css("h1", text: "Tuesday, March 10, 2026")
  end

  it "goes back to the search it was opened from, and there after Delete Entry too" do
    results = search_path(search: { term: "th." })
    visit results
    find("article a", text: "Tuesday, March 10, 2026", visible: :all).click
    expect(page).to have_css("h1", text: "Tuesday, March 10, 2026")

    click_link "Search", match: :first, href: /#entry-/
    expect(page).to have_current_path(results)
    expect(page.evaluate_script("location.hash")).to eq("#entry-#{entries.second.id}")

    find("article a", text: "Tuesday, March 10, 2026", visible: :all).click
    find("button[aria-label='Actions for March 10, 2026']").click
    accept_confirm { click_link "Delete Entry" }
    expect(page).to have_content("2 entries mention th.")
    expect(page).to have_current_path(results)
  end

  it "ends above the row of buttons that floats over the tabs on a phone" do
    FactoryBot.create(:entry, user: user, date: Date.new(2026, 3, 12), body: "<p>A long day.</p>" * 60)
    on_phone do
      visit day_entry_path(year: 2026, month: 3, day: 12)
      expect(page).to have_css(".s-entry-steps").and have_no_css(".footer")
      box = page.evaluate_script(<<~JS)
        (function() {
          window.scrollTo(0, document.documentElement.scrollHeight);
          var top = function(selector) { return document.querySelector(selector).getBoundingClientRect().top; };
          var steps = document.querySelector(".s-entry-steps").getBoundingClientRect();
          return { end: document.querySelector("article").getBoundingClientRect().bottom, steps: steps.top, under: steps.bottom, tabs: top(".site-nav") };
        })()
      JS
      expect(box["end"]).to be < box["steps"]
      expect(box["under"]).to be < box["tabs"]
    end
  end
end
