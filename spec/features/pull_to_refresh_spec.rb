# frozen_string_literal: true

require "rails_helper"

# An iPhone's Home Screen app has no reload of its own, so a pull at the top of a page does it
# (pull_to_refresh.js).
RSpec.describe "Pulling a page down", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:browser) { page.driver.browser }

  before do
    page.current_window.resize_to(390, 844)
    browser.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: true)
    FactoryBot.create(:entry, user: user, date: Date.new(2026, 3, 9), body: "<p>A long day.</p>" * 60)
    sign_in user
  end

  after do
    browser.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: false)
    page.current_window.resize_to(1400, 1400)
  end

  # navigator.standalone is true when iOS opens a site from the Home Screen.
  def as_home_screen_app
    script = browser.execute_cdp(
      "Page.addScriptToEvaluateOnNewDocument",
      source: "Object.defineProperty(navigator, 'standalone', { get: function() { return true; } });"
    )
    yield
  ensure
    browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: script["identifier"]) if script
  end

  def touch(type, *points)
    browser.execute_cdp("Input.dispatchTouchEvent", type: type, touchPoints: points.map { |x, y| { x: x, y: y } })
  end

  def pull(distance, across: 0, from: 300)
    touch("touchStart", [195, from])
    (1..5).each { |step| touch("touchMove", [195 + (across * step / 5), from + (distance * step / 5)]) }
    yield if block_given?
    touch("touchEnd")
  end

  # A mark that's gone once the page has been loaded again.
  def open_marked(path)
    visit path
    expect(page).to have_css("main")
    page.execute_script("document.body.dataset.before = 'true'")
  end

  def expect_same_page
    sleep 0.5
    expect(page).to have_css("body[data-before]")
  end

  it "loads it again once it's far enough" do
    as_home_screen_app do
      open_marked entries_path
      pull(200) { expect(page).to have_css(".s-pull-ring--held", visible: :all) }

      expect(page).to have_no_css("body[data-before]")
      expect(page).to have_current_path(entries_path)
    end
  end

  it "loads it again from a pull that starts on the navbar" do
    as_home_screen_app do
      open_marked today_path
      pull(200, from: 20)
      expect(page).to have_no_css("body[data-before]")
    end
  end

  it "loads Search again, but not with a search typed in it" do
    as_home_screen_app do
      open_marked search_path
      pull(200)
      expect(page).to have_no_css("body[data-before]")

      open_marked search_path
      fill_in "search[term]", with: "lake"
      pull(200)
      expect_same_page
    end
  end

  it "lets a tap drift a little, and a pull start a little to the side" do
    as_home_screen_app do
      open_marked entries_path
      page.execute_script(<<~JS)
        window.stopped = 0;
        window.addEventListener("touchmove", function(event) { if (event.defaultPrevented) { window.stopped++; } });
      JS
      touch("touchStart", [195, 300])
      touch("touchMove", [195, 303])
      touch("touchEnd")
      expect(page.evaluate_script("window.stopped")).to eq(0)

      touch("touchStart", [195, 300])
      touch("touchMove", [198, 301])
      [360, 430, 500].each { |y| touch("touchMove", [198, y]) }
      touch("touchEnd")
      expect(page).to have_no_css("body[data-before]")
    end
  end

  it "leaves it alone for a short pull, a swipe across, a pull back up, or a page scrolled down" do
    as_home_screen_app do
      open_marked entries_path
      pull(80)
      pull(120, across: 180)
      pull(200) { touch("touchMove", [195, 310]) }
      expect_same_page

      visit day_entry_path(year: 2026, month: 3, day: 9)
      page.execute_script("document.body.dataset.before = 'true'; window.scrollTo(0, 600)")
      expect(page.evaluate_script("window.scrollY")).to eq(600)
      pull(200)
      expect_same_page
      expect(page).to have_no_css(".s-pull-ring--held, .s-pull-ring--loading", visible: :all)
    end
  end

  it "leaves Settings, Write and Edit alone" do
    as_home_screen_app do
      [edit_user_registration_path, new_entry_path, edit_entry_path(user.entries.first), random_entry_path].each do |path|
        visit path
        expect(page).to have_css("html.web-app", visible: :all).and have_no_css("[data-refreshable]")
        page.execute_script("document.body.dataset.before = 'true'")
        pull(200)
        expect_same_page
      end
    end
  end

  it "leaves words typed on the page alone" do
    as_home_screen_app do
      open_marked entries_path
      page.execute_script("document.querySelector('main').insertAdjacentHTML('beforeend', '<textarea></textarea>'); document.querySelector('main textarea').value = 'Not saved';")
      pull(200)
      expect_same_page
    end
  end

  it "stays out of the way in a browser, which has its own" do
    open_marked entries_path
    pull(200) { expect(page).to have_no_css(".s-pull-ring", visible: :all) }
  end
end
