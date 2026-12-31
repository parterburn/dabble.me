# frozen_string_literal: true

require "rails_helper"

# Safari on a phone opens Write without loading a page, so its keyboard comes up (write_in_place.js).
RSpec.describe "Opening Write on an iPhone", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:today) { Time.current.in_time_zone(user.send_timezone).to_date }

  # What this Chrome has to say to pass for one.
  safari = <<~JS
    window.GestureEvent = function() {};
    var matches = window.matchMedia.bind(window);
    window.matchMedia = function(query) {
      return matches({ "(pointer: coarse)": "all", "(pointer: fine)": "not all" }[query] || query);
    };
  JS

  before do
    @script = page.driver.browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: safari)["identifier"]
    page.current_window.resize_to(390, 700)
    12.times { |days| FactoryBot.create(:entry, user: user, date: today - days - 1, body: "<p>#{'A long day. ' * 30}</p>") }
    sign_in user
    visit entries_path
    page.execute_script("window.samePage = true; window.scrollTo(0, 5)")
  end

  after do
    page.current_window.resize_to(1400, 1400)
    page.driver.browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: @script)
  end

  def same_page?
    page.evaluate_script("window.samePage === true")
  end

  def open_write
    within(".site-header") { click_link "Write" }
  end

  it "has the cursor in the entry, and saves it" do
    open_write
    expect(page).to have_css(".note-editable:focus")
    expect(page).to have_current_path(new_entry_path)
    expect(same_page?).to be true

    page.active_element.send_keys("Quiet morning")
    click_button "Save"
    expect(page).to have_no_css("#entry-editor")
    expect(user.entries.map(&:plain_text)).to include("Quiet morning").once
  end

  it "keeps what's typed before it's there" do
    page.execute_script(<<~JS)
      var fetched = window.fetch;
      window.fetch = function() {
        var asked = arguments;
        return new Promise(function(go) { window.letGo = go; }).then(function() { return fetched.apply(window, asked); });
      };
    JS
    open_write
    page.active_element.send_keys("Quiet ")
    page.execute_script("window.letGo()")

    expect(page).to have_css(".note-editable:focus", text: "Quiet")
    page.active_element.send_keys("morning")
    expect(find(".note-editable").text).to eq "Quiet morning"
  end

  it "goes back to the same place in the page it was opened from, and forward to Write" do
    open_write
    click_link "Cancel"
    expect(page).to have_css(".site-header a:focus", text: "Write").and have_no_css("#entry-editor")
    expect(page).to have_current_path(entries_path)
    expect(same_page?).to be true
    expect(page.evaluate_script("Math.round(window.scrollY)")).to eq 5

    page.go_forward
    expect(page).to have_css("#entry-editor")
    expect(same_page?).to be false

    # The page underneath went with the one that was loaded again.
    page.go_back
    expect(page).to have_css("#journal")
    expect(page).to have_no_css("#entry-editor")
  end

  it "goes back to the page it was opened from after it's loaded again" do
    open_write
    expect(page).to have_css("#entry-editor")
    page.refresh
    expect(page).to have_css("#entry-editor")
    click_link "Cancel"
    expect(page).to have_css("#journal")
    expect(page).to have_no_css("#entry-editor")
  end

  it "stays when the page underneath gets an answer it was waiting for" do
    visit entries_calendar_path
    page.execute_script(<<~JS)
      window.samePage = true;
      var get = $.get;
      $.get = function(url) {
        var answer = $.Deferred();
        window.letGo = function() { return get(url).done(answer.resolve).fail(answer.reject); };
        return answer.promise();
      };
    JS
    find("#calendar-previous").click
    open_write
    expect(page).to have_css(".note-editable:focus")
    page.evaluate_async_script("var done = arguments[0]; window.letGo().always(function() { setTimeout(done, 0); })")
    expect(page).to have_current_path(new_entry_path)
    expect(page).to have_css("#entry-editor")
  end

  it "follows the link when Write doesn't load" do
    page.execute_script("window.fetch = function() { return Promise.reject(new Error('offline')); }")
    open_write
    expect(page).to have_css("#entry-editor")
    expect(same_page?).to be false
  end

  it "opens today's entry from the prompt on Today, with the prompt in it" do
    Inspiration.create!(category: "Question", body: "What made you laugh?")
    visit today_path
    page.execute_script("window.samePage = true")
    click_link "What made you laugh?"
    expect(page).to have_css(".note-editable:focus", text: "What made you laugh?")
    expect(same_page?).to be true
    page.active_element.send_keys("Leo")
    expect(find(".note-editable").text).to eq "What made you laugh?\nLeo"
  end

  it "does the same on a Free account" do
    user.update!(plan: "Free")
    open_write
    expect(page).to have_css("#today-entry-body:focus")
    expect(same_page?).to be true
  end

  context "with a reflection" do
    include_context "reflections configured"

    it "goes from its question to the entry with the cursor under it, and back" do
      stub_claude("Long days.\n\n**What made it long?**")
      user.agree_to_reflections!
      visit day_entry_path(year: today.prev_day.year, month: today.prev_day.month, day: today.prev_day.day)
      page.execute_script("window.samePage = true")
      find(".j-entry-menu button[aria-expanded]", match: :first).click
      click_button "Reflect on Entry"
      click_link "Answer in Entry"

      expect(page).to have_css(".note-editable:focus", text: "What made it long?")
      expect(same_page?).to be true
      page.active_element.send_keys("Rain")
      expect(page.evaluate_script("document.querySelector('.note-editable').innerHTML")).to end_with("<p><b>What made it long?</b></p><p>Rain</p>")

      page.go_back
      expect(page).to have_no_css("#entry-editor")
      expect(page).to have_no_css("dialog[open]")
    end
  end
end
