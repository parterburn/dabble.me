# frozen_string_literal: true

require "rails_helper"

# iOS 26 and later blur the top of a Home Screen web app unless something solid
# stays at the top edge, so the navbar never quite leaves the screen there on phones.
RSpec.describe "Navbar in a Home Screen web app", type: :feature, js: true do
  include_context "has all objects"

  def on_phone(height: 844)
    page.current_window.resize_to(390, height)
    yield
  ensure
    page.current_window.resize_to(1400, 1400)
  end

  # navigator.standalone is true when iOS opens a site from the Home Screen.
  def as_home_screen_app
    script = page.driver.browser.execute_cdp(
      "Page.addScriptToEvaluateOnNewDocument",
      source: "Object.defineProperty(navigator, 'standalone', { get: function() { return true; } });"
    )
    yield
  ensure
    page.driver.browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: script["identifier"]) if script
  end

  # An iPhone without a Home button keeps the bottom of its screen clear.
  def with_home_bar
    page.driver.browser.execute_cdp("Emulation.setSafeAreaInsetsOverride", insets: { bottom: 34 })
    yield
  ensure
    page.driver.browser.execute_cdp("Emulation.setSafeAreaInsetsOverride", insets: {})
  end

  def navbar_position
    page.evaluate_script("getComputedStyle(document.querySelector('.site-header')).position")
  end

  def navbar_box
    page.evaluate_script(<<~JS)
      (function(box) { return { top: box.top, bottom: box.bottom, full: box.width === document.documentElement.clientWidth }; })(document.querySelector(".site-header").getBoundingClientRect())
    JS
  end

  before { sign_in paid_user }

  it "scrolls the navbar away in a phone web app, all but a solid edge" do
    month = 2.months.ago.to_date.beginning_of_month
    8.times { |day| FactoryBot.create(:entry, user: paid_user, date: month + day, body: "<p>A long day.</p>" * 60) }

    on_phone do
      as_home_screen_app do
        visit entries_path
        expect(page).to have_css("html.web-app", visible: :all)
        expect(navbar_box).to eq("top" => 0, "bottom" => 52, "full" => true)

        page.execute_script("window.scrollTo(0, 900)")
        expect(page.evaluate_script("window.scrollY")).to eq(900)
        expect(navbar_box).to eq("top" => -44, "bottom" => 8, "full" => true)
        # Where iOS looks for something solid.
        expect(page.evaluate_script("document.elementFromPoint(195, 4).className")).to eq("site-header")
        expect(page.evaluate_script("getComputedStyle(document.querySelector('.site-header')).backgroundColor")).to eq("rgb(255, 255, 255)")
        # The month being read sticks right under it.
        expect(page.evaluate_script("Array.from(document.querySelectorAll('.s-journal-month'), function(month) { return month.getBoundingClientRect().top; })")).to include(8)
      end
    end
  end

  # Where the last of some lines ends and the tabs start, at the end of the page.
  def end_and_tabs(lines)
    page.evaluate_script(<<~JS, lines)
      (function(selector) {
        window.scrollTo(0, document.documentElement.scrollHeight);
        var lines = Array.from(document.querySelectorAll(selector), function(line) { return line.getBoundingClientRect().bottom; });
        return { end: Math.max.apply(null, lines), tabs: document.querySelector(".site-nav").getBoundingClientRect().top, scrolled: window.scrollY };
      })(arguments[0])
    JS
  end

  [["a phone web app", true], ["a phone browser", false]].each do |place, web_app|
    it "ends a long page above the tabs in #{place}" do
      month = 2.months.ago.to_date.beginning_of_month
      8.times { |day| FactoryBot.create(:entry, user: paid_user, date: month + day, body: "<p>A long day.</p>" * 60) }

      on_phone do
        with_home_bar do
          ends = lambda do
            visit entries_path
            expect(page).to have_css("article").and have_no_css(".footer")
            end_and_tabs("article")
          end
          box = web_app ? as_home_screen_app(&ends) : ends.call

          expect(box["scrolled"]).to be > 500
          expect(box["end"]).to be_between(box["tabs"] - 80, box["tabs"] - 1)
        end
      end
    end
  end

  it "ends Settings with its whole footer above the tabs" do
    on_phone do
      with_home_bar do
        visit edit_user_registration_path
        expect(page).to have_css(".footer a", text: "Privacy")
        box = end_and_tabs(".footer p")
        expect(box["end"]).to be < box["tabs"]
      end
    end
  end

  it "doesn't scroll a page shorter than the screen in a phone web app" do
    on_phone(height: 1400) do
      as_home_screen_app do
        visit search_path
        expect(page).to have_css("html.web-app", visible: :all)
        expect(end_and_tabs("main section")["scrolled"]).to eq(0)
      end
    end
  end

  it "leaves the navbar scrolling with the page in a phone browser" do
    on_phone do
      visit entries_path

      expect(page).to have_no_css("html.web-app", visible: :all)
      expect(navbar_position).to eq("absolute")
    end
  end

  describe "on marketing pages" do
    def marketing_navbar_background
      page.evaluate_script("getComputedStyle(document.querySelector('[data-navbar]')).backgroundColor")
    end

    it "keeps the navbar solid in a phone web app, even after scrolling" do
      on_phone do
        as_home_screen_app do
          visit mcp_server_docs_path
          expect(page).to have_css("html.web-app", visible: :all)
          expect(marketing_navbar_background).not_to eq("rgba(0, 0, 0, 0)")

          page.execute_script("window.scrollTo(0, 600)")
          expect(page).to have_css("[data-navbar].backdrop-blur-sm")
          expect(marketing_navbar_background).not_to match(/rgba\(.*, 0(\.\d+)?\)|\/ 0?\.\d+\)/)
        end
      end
    end

    it "leaves the navbar see-through at the top of a phone browser" do
      on_phone do
        visit mcp_server_docs_path

        expect(page).to have_no_css("html.web-app", visible: :all)
        expect(marketing_navbar_background).to eq("rgba(0, 0, 0, 0)")
      end
    end
  end
end
