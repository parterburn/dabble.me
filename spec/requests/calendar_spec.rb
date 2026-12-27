# frozen_string_literal: true

require "rails_helper"

# The Calendar (entries/calendar): a month of days, each opening its entry or Write.
RSpec.describe "The calendar", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:pro) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:free) { FactoryBot.create(:user, plan: "Free") }

  before { travel_to Time.utc(2026, 11, 18, 18) }

  def write(writer, date, body, **more)
    FactoryBot.create(:entry, user: writer, date: date, body: body, **more)
  end

  def open_month(writer, day = nil)
    sign_in writer
    get entries_calendar_path(day: day)
    expect(response).to have_http_status(:ok)
    Capybara.string(response.body)
  end

  # What a screen reader calls each day and arrow, and where it goes.
  def links(page)
    page.all("#calendar a[aria-label]").to_h { |link| [link["aria-label"], link["href"]] }
  end

  def years(page)
    page.all("#calendar-year option").map(&:text)
  end

  it "asks for a sign-in" do
    get entries_calendar_path
    expect(response).to redirect_to(new_user_session_url)
  end

  it "shows how each day's entry starts, and opens it" do
    write(pro, Date.new(2026, 11, 3), "<p>Voted before work &amp; walked home.</p><p>**Cold** out.</p>")
    write(pro, Time.utc(2026, 11, 30, 21), "<p>The last day, in the evening</p>")
    write(pro, Date.new(2026, 10, 31), "<p>Halloween</p>")
    write(free, Date.new(2026, 11, 4), "<p>Someone else's day</p>")
    page = open_month(pro)

    expect(page).to have_css("caption", text: "November 2026")
    expect(page).to have_link("Voted before work & walked home. **Cold** out.")
    expect(links(page)).to include("November 3: Voted before work & walked home. **Cold** out." => "/entries/2026/11/3",
                                   "November 30: The last day, in the evening" => "/entries/2026/11/30")
    expect(page).to have_link("Read November 2026", href: "/entries/2026/11")
    expect(page).to have_no_content("Halloween").and have_no_content("Someone else's day")
  end

  it "shows words that look like HTML as they were written" do
    write(pro, Date.new(2026, 11, 3), "<p>&lt;img src=x onerror=alert(1)&gt;</p>")
    page = open_month(pro)

    expect(page).to have_css("td", text: "<img src=x onerror=alert(1)>")
    expect(page).to have_no_css("td img")
  end

  it "shows a month with an entry the HTML parser can't take" do
    write(pro, Date.new(2026, 11, 3), "I <sigh #{'and go on ' * 150}")
    write(pro, Date.new(2026, 11, 4), "<p>#{'<span>' * 500}Deep#{'</span>' * 500}</p>")
    page = open_month(pro)

    expect(page).to have_css("a[href='/entries/2026/11/3']", text: "I <sigh and go on and go on")
    expect(links(page)).to include("November 4: Entry")
  end

  it "shows an entry's photo in place of its words, and still says them" do
    write(pro, Date.new(2026, 11, 3), "<p>At the lake</p>").update_columns(image: "lake.jpg")
    write(pro, Date.new(2026, 11, 5), "").update_columns(image: "lake.jpg", body: "")
    page = open_month(pro)

    expect(links(page)).to include("November 3: At the lake, with a photo", "November 5: Photo")
    expect(page).to have_css("a[href='/entries/2026/11/3'] img[src*='width=480'][src*='lake.jpg'][alt=''][loading=lazy]", count: 1)
    expect(page.find("a[href='/entries/2026/11/3']").text.squish).to eq "3"
  end

  it "shows the words, not a placeholder, while a photo is uploading" do
    write(pro, Date.new(2026, 11, 3), "<p>At the lake</p>").update!(uploading_image: true)
    page = open_month(pro)

    expect(page).to have_css("a[href='/entries/2026/11/3']", text: "At the lake").and have_no_css("td img")
    expect(links(page)).to include("November 3: At the lake, with a photo")
  end

  it "opens Write on an empty day, up to today" do
    page = open_month(pro)

    expect(links(page)).to include("November 17, write an entry" => "/entries/new?day=2026-11-17")
    expect(links(page)).to include("November 18, write an entry")
    expect(links(page)).not_to include("November 19, write an entry")
    expect(page.find("td[aria-current=date]").text.strip).to eq "18"
  end

  it "is on Today too, a month of days that open their entry or Write" do
    write(pro, Date.new(2026, 11, 3), "<p>Voted</p>")
    write(pro, Time.utc(2026, 11, 30, 21), "<p>Written ahead</p>")
    write(pro, Date.new(2026, 10, 31), "<p>Halloween</p>")
    write(free, Date.new(2026, 11, 4), "<p>Someone else's day</p>")

    days = { pro => 19, free => 2 }.map do |writer, count|
      sign_in writer
      get today_path
      month = Capybara.string(response.body).find("section[aria-labelledby=this-month]")
      expect(month).to have_link("November", href: "/entries/calendar").and have_css("td[aria-current=date]", text: "18", count: 1)
      month.all("a[aria-label]").to_h { |link| [link["aria-label"], link["href"]] }.tap { |links| expect(links.size).to eq(count), links.to_s }
    end

    expect(days.first).to include("November 3, read your entry" => "/entries/2026/11/3", "November 30, read your entry" => "/entries/2026/11/30",
                                  "November 4, write an entry" => "/entries/new?day=2026-11-04", "November 18, write an entry" => "/entries/new?day=2026-11-18")
    expect(days.first).not_to include("November 19, write an entry")
    expect(days.last.keys).to eq ["November 4, read your entry", "November 18, write an entry"]
  end

  it "opens Write on the year's empty days up to today, on Today and Stats" do
    write(pro, Date.new(2026, 11, 3), "<p>Voted</p>")
    sign_in pro
    [today_path, rewind_path(2026)].each do |path|
      get path
      graph = Capybara.string(response.body).find(".contribution-graph")
      expect(graph).to have_css("a.day", count: 322).and have_css(".box", count: 365) # November 18 is day 322
      expect(graph).to have_link(href: "/entries/new?day=2026-11-18", title: "No entry on November 18, 2026")
      expect(graph).to have_no_link(href: "/entries/new?day=2026-11-19")
    end
  end

  it "lets a Free account read any day, and write only today" do
    write(free, Date.new(2026, 11, 3), "<p>Voted before work</p>")
    page = open_month(free)

    expect(links(page).keys).to eq ["Previous month, October 2026", "November 3: Voted before work", "November 18, write an entry"]
    expect(page).to have_link("Write on any day with PRO", href: "/subscribe")
    expect(page).to have_content("Click an entry to read it, or today to write.")
    expect(open_month(free, "2026-10")).to have_content("Click an entry to read it.")

    get "/entries/2026/11/3"
    expect(response.body).to include("Voted before work")
  end

  describe "changing the month" do
    it "opens the month asked for, or this one" do
      { "2016-03" => "March 2016", "2016-03-11" => "March 2016", nil => "November 2026", "not-a-date" => "November 2026",
        "2026-13" => "November 2026", "0000-01" => "January 1900" }.each do |day, month|
        page = open_month(pro, day)
        name, year = month.split
        expect(page).to have_css("caption", text: month)
        expect(page).to have_select("calendar-month", selected: name).and have_select("calendar-year", selected: year)
        expect(page.has_link?("Go to This Month", href: "/entries/calendar")).to eq(month != "November 2026"), day.inspect
      end
    end

    it "goes to the first entry's month from any month before it, and to this one from there on" do
      write(pro, Date.new(2023, 6, 15), "<p>First</p>")
      %w[2023-05 1999-01].each do |day|
        page = open_month(pro, day)
        expect(page).to have_link("Go to First Month", href: "/entries/calendar?day=2023-06").and have_no_link("Go to This Month")
      end
      expect(open_month(pro, "2023-06")).to have_link("Go to This Month", href: "/entries/calendar").and have_no_link("Go to First Month")
      expect(open_month(pro)).to have_no_link("Go to First Month").and have_no_link("Go to This Month")
    end

    it "lists the years from the first entry to this one, and the year shown" do
      write(pro, Date.new(2023, 6, 15), "<p>First</p>")
      expect(years(open_month(pro))).to eq %w[2026 2025 2024 2023]
      expect(years(open_month(pro, "1999-01"))).to eq %w[2026 2025 2024 2023 1999]

      write(pro, Date.new(2026, 11, 3), "<p>From before entries needed a year in 1900 or later</p>").update_columns(date: Date.new(26, 11, 3))
      expect(years(open_month(pro))).to include("1900").and have_attributes(length: 127)
    end

    it "steps a month at a time, as far as there's a day to write or read" do
      expect(links(open_month(pro, "2026-10"))).to include("Previous month, September 2026" => "/entries/calendar?day=2026-09",
                                                           "Next month, November 2026" => "/entries/calendar?day=2026-11")
      expect(open_month(pro)).to have_css("button[disabled][aria-label='Next month']")
      expect(open_month(pro, "1900-01")).to have_css("button[disabled][aria-label='Previous month']")

      travel_to Time.utc(2026, 11, 30, 18)
      expect(open_month(pro)).to have_css("button[disabled][aria-label='Next month']")

      write(pro, Date.new(2027, 2, 1), "<p>From an import</p>")
      expect(links(open_month(pro, "2027-01"))).to include("Next month, February 2027")
      expect(years(open_month(pro))).to include("2027")
    end
  end
end
