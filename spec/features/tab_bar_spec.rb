# frozen_string_literal: true

require "rails_helper"

# iPhones can measure a page as if the keyboard were still up after it has closed, which leaves the
# tabs in the middle of the screen (tab_bar.js).
RSpec.describe "The tabs on a phone", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }

  before do
    page.current_window.resize_to(390, 844)
    FactoryBot.create(:entry, user: user, date: Date.new(2026, 3, 9), body: "<p>A long day.</p>" * 60)
    sign_in user
  end

  after { page.current_window.resize_to(1400, 1400) }

  # What an iPhone says with its keyboard up, or after: a shorter view, moved down the page.
  def measure(keyboard:, moved:)
    page.execute_script(<<~JS, keyboard, moved)
      var measured = { height: window.innerHeight - arguments[0], offsetTop: arguments[1] };
      Object.keys(measured).forEach(function(name) {
        Object.defineProperty(window.visualViewport, name, { configurable: true, get: function() { return measured[name]; } });
      });
      window.visualViewport.dispatchEvent(new Event("scroll"));
    JS
  end

  # How far below their place at the bottom of the page's own view.
  def moved_down(selector)
    page.evaluate_script("Math.round(parseFloat(getComputedStyle(document.querySelector('#{selector}')).translate.split(' ')[1]) || 0)")
  end

  it "go back to the bottom when the keyboard has closed" do
    visit day_entry_path(year: 2026, month: 3, day: 9)
    expect(moved_down(".site-nav")).to eq 0

    measure(keyboard: 330, moved: 330)
    expect([moved_down(".site-nav"), moved_down(".s-entry-steps")]).to eq [330, 330]

    measure(keyboard: 330, moved: 120)
    expect([moved_down(".site-nav"), moved_down(".s-entry-steps")]).to eq [120, 120]

    measure(keyboard: 0, moved: 0)
    expect([moved_down(".site-nav"), moved_down(".s-entry-steps")]).to eq [0, 0]
  end

  it "stay where they are while the keyboard is in use" do
    visit search_path
    find("input[type=search]").click
    measure(keyboard: 330, moved: 200)
    expect(moved_down(".site-nav")).to eq 0

    page.execute_script("document.activeElement.blur()")
    expect(page).to have_css("html.has-stray-tabs")
    expect(moved_down(".site-nav")).to eq 200
  end
end
