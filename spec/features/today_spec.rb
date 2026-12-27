# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Today's entries from the past", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:today) { Time.current.in_time_zone(user.send_timezone).to_date }

  before do
    page.current_window.resize_to(390, 480) # short, so the last entry can get to the top
    [1, 2].each { |years| FactoryBot.create(:entry, user: user, date: today.prev_year(years), body: "<p>A long day.</p>" * 60) }
    sign_in user
    visit today_path
  end

  after { page.current_window.resize_to(1400, 1400) }

  # Scrolls until an entry's section starts this far down the screen, then says where each heading
  # is, and its line if that shows.
  def scroll_section_to(index, top)
    page.evaluate_script(<<~JS, index, top)
      (function(index, top) {
        var sections = Array.from(document.querySelectorAll(".s-look-back"));
        window.scrollBy({ top: sections[index].getBoundingClientRect().top - top, behavior: "instant" });
        return sections.map(function(section) {
          var heading = section.querySelector("h3").getBoundingClientRect();
          var line = section.querySelector(".s-look-back-line").getBoundingClientRect();
          var drawn = document.elementFromPoint(200, line.top + 0.5);
          return { top: Math.round(heading.top), bottom: Math.round(heading.bottom), line: drawn === section.querySelector(".s-look-back-line") ? Math.round(line.top) : null };
        });
      })(arguments[0], arguments[1])
    JS
  end

  it "have how long ago they were at the top until the next one gets there" do
    # Not there yet: no line under the first.
    expect(scroll_section_to(0, 100).first).to include("top" => 100, "line" => nil)
    # There, with a line under it.
    expect(scroll_section_to(0, -200).first).to eq("top" => 0, "bottom" => 48, "line" => 48)
    # The next one pushes it off, then takes its place.
    pushed, coming = scroll_section_to(1, 20)
    expect([pushed["bottom"], coming["top"]]).to eq [20, 21]
    gone, there = scroll_section_to(1, -200)
    expect(gone["bottom"]).to be < 0
    expect(there).to eq("top" => 0, "bottom" => 48, "line" => 48)
  end

  it "have their menu up there too, so the words are as wide as the card" do
    page.current_window.resize_to(1100, 700)
    scroll_section_to(0, -200)
    within(all(".s-look-back").first) do
      expect(page).to have_css(".j-entry-menu", count: 1)
      find("button[aria-label^='Actions for']").click
      expect(page).to have_link("Edit Entry", obscured: false)
    end

    words, heading = page.evaluate_script(<<~JS)
      [".s-journal-text", ".s-journal-month"].map(function(name) {
        var box = document.querySelector(".s-look-back " + name);
        return box.getBoundingClientRect().right - parseFloat(getComputedStyle(box).paddingRight);
      })
    JS
    expect(words).to be_within(1).of(heading)
  end
end

RSpec.describe "The last five days on Today, on a phone", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:today) { Time.current.in_time_zone(user.send_timezone).to_date }

  before do
    page.current_window.resize_to(390, 844)
    FactoryBot.create(:entry, user: user, date: today - 1)
    sign_in user
    visit today_path
  end

  after { page.current_window.resize_to(1400, 1400) }

  it "open the month and year above today, and close them again" do
    days = find(".site-header button", text: "you wrote on 1 of the last 5 days")
    expect(page).to have_no_css("#this-month").and have_no_css("#year-so-far")
    top = -> { find("h1").evaluate_script("this.getBoundingClientRect().top") }
    closed = top.call

    days.click
    expect(page).to have_css("#this-month").and have_link("Open the calendar").and have_css("#year-so-far a[href='#{rewind_path(today.year)}']")
    expect(page).to have_css(".last-five-days[aria-expanded=true]").and have_css("#month-and-year:focus")
    expect(page).to have_no_link("Support")
    sleep 0.4
    expect(top.call).to be > closed + 400

    days.click
    expect(page).to have_no_css("#this-month").and have_no_css("#year-so-far")
    sleep 0.4
    expect(top.call).to eq closed
  end

  it "go up to the month when they're opened from further down, and stay put when they're closed there" do
    [1, 2, 3].each { |years| FactoryBot.create(:entry, user: user, date: today.prev_year(years), body: "<p>#{"The fox came back. " * 60}</p>") }
    visit today_path
    page.execute_script("window.scrollTo(0, 300)")
    find(".site-header .last-five-days").click
    expect(page).to have_css("#this-month")
    sleep 1
    expect(page.evaluate_script("window.scrollY")).to eq 0
    expect(find("#this-month").evaluate_script("this.getBoundingClientRect().top")).to be_between(50, 200)

    page.execute_script("window.scrollTo(0, document.documentElement.scrollHeight)")
    heading = -> { page.evaluate_script("Array.from(document.querySelectorAll('h2, h3')).pop().getBoundingClientRect().top") }
    before = heading.call
    find(".site-header .last-five-days").click
    sleep 1
    expect(heading.call).to be_within(2).of(before)
  end
end
