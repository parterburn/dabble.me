# frozen_string_literal: true

require "rails_helper"

# What a tap on a tab shows while its page is on the way (page_loading.js).
RSpec.describe "Going to another page", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }

  before do
    FactoryBot.create(:entry, user: user)
    sign_in user
  end

  # Runs after the page's own handlers, so what they did stays on screen.
  def stay_here
    page.execute_script("window.addEventListener('click', function(event) { event.preventDefault(); })")
  end

  it "shows the tab as chosen, and a line along the navigation" do
    visit today_path
    stay_here
    within(".site-nav__list") { click_link "Journal" }

    expect(page).to have_css("html[data-loading]")
    expect(page).to have_css(".site-nav__link[data-opening]", text: "Journal", count: 1)
    expect(page).to have_css(".site-nav__link[data-leaving]", text: "Today", count: 1)
  end

  it "leaves the main tab alone for a page under it" do
    page.current_window.resize_to(390, 844)
    visit entries_path
    stay_here
    within(".section-nav") { click_link "Stats" }

    expect(page).to have_css(".section-nav [data-opening]", text: "Stats").and have_css(".section-nav [data-leaving]", text: "Entries")
    expect(page).to have_no_css(".site-nav [data-leaving]")
  ensure
    page.current_window.resize_to(1400, 1400)
  end

  it "does nothing for a link that opens somewhere else, stays on the page, or is a download" do
    visit entries_path
    stay_here
    page.execute_script(<<~JS)
      document.getElementById("main-container").insertAdjacentHTML("afterbegin",
        "<a href='/today' target='_blank'>New window</a> <a href='#here'>Same page</a> <a href='https://example.com/'>Other site</a> <a href='/file' data-file='true'>File</a>" +
        "<div contenteditable><a href='/today'>Being written</a></div>");
    JS
    ["New window", "Same page", "Other site", "File", "Being written"].each { |link| click_link link }

    expect(page).to have_no_css("[data-loading], [data-opening]")
  end

  it "is gone after the Back button" do
    visit today_path
    within(".site-nav__list") { click_link "Search" }
    expect(page).to have_current_path(search_path)
    page.go_back

    expect(page).to have_current_path(today_path)
    expect(page).to have_no_css("[data-loading], [data-opening], [data-leaving]")
  end
end
