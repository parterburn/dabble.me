# frozen_string_literal: true

require "rails_helper"

# What the Journal (entries/index) lists, and how.
RSpec.describe "The Journal's list", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:html) { Capybara.string(response.body) }

  before { sign_in user }

  def write(date, body, **more)
    FactoryBot.create(:entry, user: user, date: Date.parse(date), body: body, **more)
  end

  it "puts entries under their month, newest first, each with its day linking to its page" do
    write("2026-03-09", "<p>Monday in March</p>")
    write("2026-03-02", "<p>The week before</p>")
    write("2025-12-31", "<p>New Year's Eve</p>")
    get entries_path

    expect(html.all("#entries h2").map(&:text)).to eq ["March 2026", "December 2025"]
    expect(html.all("#journal article").map { |row| row.find("h3 .sr-only").text })
      .to eq ["Monday, March 9, 2026", "Monday, March 2, 2026", "Wednesday, December 31, 2025"]
    expect(html.first("#journal h3 a")["href"]).to eq "/entries/2026/3/9"
    expect(html.first("#journal h3 a").all("[aria-hidden]").map(&:text)).to eq %w[Mon 9]
  end

  it "has a list of the days, for computers, each going to its entry" do
    monday = write("2026-03-09", "<p>Monday in <b>March</b></p><p>Rain</p>")
    write("2025-12-31", "").update_columns(image: "eve.jpg", body: "")
    get entries_path

    days = html.find("aside[aria-label='Jump to an entry']")
    expect(days["data-order"]).to eq "newest"
    expect(days.all("h2").map(&:text)).to eq ["March 2026", "December 2025"]
    expect(days.all("li a").map { |day| day.text.squish }).to eq ["Mon 9 Monday, March 9, 2026 Monday in March Rain", "Wed 31 Wednesday, December 31, 2025 Photo"]
    expect(days.first("li a")["href"]).to eq "#entry-#{monday.id}"
    expect(days).to have_css("li img[alt='']", count: 1)

    get group_entries_path("2026", "03")
    expect(Capybara.string(response.body)).to have_css("aside[data-order='newest'] li", count: 1)
  end

  it "lists a month from its first day" do
    write("2026-03-09", "<p>Monday</p>")
    write("2026-03-02", "<p>The week before</p>")
    get group_entries_path("2026", "03")

    expect(html).to have_css("aside[data-order='oldest']")
    expect(html.all("aside li .sr-only").map(&:text)).to eq ["Monday, March 2, 2026", "Monday, March 9, 2026"]
  end

  it "goes on to older and newer entries from the list of days" do
    3.times { |week| write((Date.new(2026, 3, 2) + week.weeks).iso8601, "<p>Week #{week}</p>") }
    get entries_path(per: 1, page: 2)

    expect(html.find("aside")).to have_link("Newer Entries", href: "/entries?per=1").and have_link("Older Entries", href: "/entries?page=3&per=1")
  end

  describe "the links down the side" do
    before do
      write("2026-03-09", "<p>Monday</p>")
      write("2026-01-05", "<p>January</p>")
      write("2025-12-31", "<p>New Year's Eve</p>").update_columns(image: "eve.jpg")
    end

    def side
      Capybara.string(response.body).find("nav.s-side-nav")
    end

    def side_links
      side.all("a").map { |link| link.text.squish }
    end

    let(:pages) { ["Entries 3", "Photos 1", "Songs", "Stats", "Calendar", "Random"] }

    # Where each year and month goes.
    def year_links
      side.all("ul:last-of-type a").to_h { |link| [link.text.squish, link["href"]] }
    end

    def marked
      side.all("[aria-current]").map { |link| link.text.squish }
    end

    it "has the Journal's pages, and the years with the months of the latest" do
      get entries_path
      expect(side_links).to eq [*pages, "2026 2", "March 1", "January 1", "2025 1"]
      expect(marked).to eq ["Entries 3"]
    end

    it "has the years' stats on Stats" do
      get rewind_path("2025")
      expect(side_links.first(6)).to eq pages
      expect(year_links).to eq("2026 2" => "/rewind/2026", "2025 1" => "/rewind/2025")
      expect(marked).to eq ["Stats", "2025 1"]

      get rewind_path("all")
      expect(year_links.values).to eq ["/rewind/2026", "/rewind/2025"]
      expect(marked).to eq ["Stats"]
    end

    it "has the years with songs on Songs, which show only theirs" do
      song = [{ spotify_id: "abc", title: "Song", artists: ["Someone"] }]
      [["2025-06-01", "Summer"], ["2023-12-31", "Winter"]].each { |date, words| write(date, "<p>#{words}</p>").update_columns(songs: song) }
      get spotify_path
      expect(year_links).to eq("2025 1" => "/entries/songs/2025", "2023 1" => "/entries/songs/2023")
      expect(marked).to eq ["Songs 2"]

      get spotify_path(year: 2023)
      expect(marked).to eq ["Songs 2", "2023 1"]
      expect(html.find("main")).to have_content("Winter").and have_no_content("Summer")

      get spotify_path(year: 2026)
      expect(response).to redirect_to(spotify_path)
    end

    describe "on Calendar" do
      before { travel_to Time.utc(2026, 5, 20, 18) }

      it "has years and months that open there, with the months of the year showing" do
        get entries_calendar_path(day: "2026-03")
        # The journal starts in December 2025.
        expect(year_links).to eq({ "2026 2" => "2026-01", "March 1" => "2026-03", "January 1" => "2026-01", "2025 1" => "2025-12" }
          .transform_values { |month| "/entries/calendar?day=#{month}" })
        expect(marked).to eq ["Calendar", "March 1"]

        get entries_calendar_path(day: "2025-12")
        expect(year_links.keys).to eq ["2026 2", "2025 1", "December 1"]
        expect(marked).to eq ["Calendar", "December 1"]
      end

      it "marks the year when the month showing has no entries, and no year without any" do
        get entries_calendar_path(day: "2026-02")
        expect(marked).to eq ["Calendar", "2026 2"]

        get entries_calendar_path(day: "2019-07")
        expect(year_links.keys).to eq ["2026 2", "2025 1"]
        expect(marked).to eq ["Calendar"]
      end

      it "goes to the entries of the month showing, or of its year, or to all of them" do
        { "2026-03" => "/entries/2026/03", "2026-02" => "/entries/2026", "2019-07" => "/entries", "2026-05" => "/entries" }.each do |month, path|
          get entries_calendar_path(day: month)
          expect(side.find("a", text: "Entries")["href"]).to eq(path), month
        end
      end
    end

    it "has no years on Photos when there are no photos" do
      Entry.update_all(image: nil)
      get group_entries_path("photos")
      expect(side_links).to eq ["Entries 3", "Photos", "Songs", "Stats", "Calendar", "Random"]
    end

    it "has the years with photos on Photos" do
      get group_entries_path("photos")
      expect(side_links).to eq(["Entries 3", "Photos 1", "Songs", "Stats", "Calendar", "Random", "2025 1"])
      expect(side.all("a").last["href"]).to eq "/entries/photos/2025#photos-2025"
      expect(side).to have_css("a[aria-current='page']", text: "Photos", count: 1)
    end

    it "opens the year being read, and marks where that is" do
      get group_entries_path("2025")
      expect(side_links.last(3)).to eq ["2026 2", "2025 1", "December 1"]
      expect(side.find("a[aria-current]")["href"]).to eq "/entries/2025"

      get group_entries_path("2025", "12")
      expect(side.find("a[aria-current]")["href"]).to eq "/entries/2025/12"
    end

    it "isn't on other pages" do
      [today_path, search_path, day_entry_path(year: 2026, month: 3, day: 9)].each do |path|
        get path
        expect(Nokogiri::HTML(response.body).at_css(".s-side-nav")).to be_nil, path
      end
    end
  end

  it "offers On This Day under an entry with other years, and no other" do
    write("2026-03-09", "<p>Monday</p>")
    write("2025-03-09", "<p>Sunday</p>")
    write("2021-03-09", "<p>Tuesday</p>")
    write("2026-03-10", "<p>The day after</p>")
    FactoryBot.create(:entry, user: FactoryBot.create(:user), date: Date.new(2020, 3, 10), body: "<p>Someone else's</p>")
    get entries_path

    expect(html.all(".j-on-this-day a").map { |link| [link.text.squish, link["href"]] })
      .to eq [["On This Day 2025, 2021", "/entries/2026/3/9#other-years"],
              ["On This Day 2026, 2021", "/entries/2025/3/9#other-years"],
              ["On This Day 2026, 2025", "/entries/2021/3/9#other-years"]]
  end

  describe "what's in On This Day under each entry" do
    let(:theirs) { FactoryBot.create(:entry, user: FactoryBot.create(:user), date: Date.new(2020, 3, 10), body: "<p>Someone else's</p>") }

    before do
      write("2026-03-10", "<p>The day after</p>")
      write("2026-03-09", "<p>Monday</p>")
      write("2025-03-09", "<p>Sunday</p>")
      write("2021-03-09", "<p>Tuesday</p>")
      get group_entries_path("2026")
    end

    def rows
      get html.find("#journal")["data-on-this-day"] + "-#{theirs.id}"
      Nokogiri::HTML(response.body).css("[data-for]").to_h { |years| [years["data-for"], years] }
    end

    it "comes for the whole page at once" do
      monday = user.entries.find_by(date: Date.new(2026, 3, 9))
      others = rows

      expect(others.keys).to eq ["other-years-#{monday.id}"]
      expect(others.values.first.css("li a").map { |link| link["href"] }).to eq ["/entries/2025/3/9", "/entries/2021/3/9"]
      expect(others.values.first.text).to include("Sunday", "Tuesday")
      expect(response.body).not_to include("Someone else")
    end

    it "is only how many there are on a Free account" do
      user.update!(plan: "Free")
      expect(rows.values.map { |years| years.at_css("h2").text }).to eq ["2 other entries from March 9"]
      expect(response.body).not_to match(/Sunday|Tuesday/)
    end

    it "needs the writer signed in" do
      path = html.find("#journal")["data-on-this-day"]
      sign_out user
      get path
      expect(response).to redirect_to(new_user_session_path)
    end
  end

  it "says when an entry is from this day in an earlier year" do
    today = Time.current.in_time_zone(user.send_timezone).to_date
    write(today.prev_year(2).iso8601, "<p>Then</p>")
    write((today - 3).iso8601, "<p>Lately</p>")
    get entries_path

    expect(html.all("p", text: "On this day").map(&:text)).to eq ["On this day 2 years ago"]
  end

  describe "a #tag with a date" do
    let!(:leo) { user.original_hashtags.create!(tag: "Leo", date: Date.new(2024, 3, 9)) }

    # What each pill shows, then what a screen reader says for its age.
    def tag_pills
      sign_in User.find(user.id) # without the tags the last request loaded
      get entries_path
      Capybara.string(response.body).all("article li a").map do |pill|
        [pill.first("span").text, pill.find("[aria-hidden]").text, pill.find(".sr-only").text]
      end
    end

    it "says how long it had been that day" do
      user.original_hashtags.create!(tag: "Trip", date: Date.new(2026, 6, 9))
      write("2026-03-09", "<p>#Leo and #work before the #trip</p>")

      expect(tag_pills).to eq [["Leo", "2\u202fyrs", "2 years"], ["trip", "in 3\u202fmos", "in 3 months"]]
      expect(html).to have_link("Leo", href: "/search?search%5Bterm%5D=%23Leo", count: 2)
      expect(html).to have_css(".s-journal-text a", exact_text: "work")
    end

    it "says Today on the tag's own day" do
      write("2024-03-09", "<p>Hello #Leo</p>")
      get entries_path
      expect(html.find("article li a").text.squish).to eq "Leo Today"
    end

    it "leaves out one saved without a date" do
      leo.update_column(:date, nil)
      write("2026-03-09", "<p>#Leo</p>")
      expect(tag_pills).to be_empty
    end

    it "keeps up when a date changes or goes" do
      allow_any_instance_of(EntriesController).to receive_messages(perform_caching: true, cache_store: ActiveSupport::Cache::MemoryStore.new)
      user.original_hashtags.create!(tag: "work", date: Date.new(2025, 1, 9), updated_at: 1.hour.from_now)
      write("2026-03-09", "<p>#Leo</p>")
      expect(tag_pills.map(&:last)).to eq ["2 years"]

      leo.update!(date: Date.new(2023, 3, 9), updated_at: 1.minute.from_now)
      expect(tag_pills.map(&:last)).to eq ["3 years"]

      leo.destroy!
      expect(tag_pills).to be_empty
    end
  end

  it "leaves out #tag links and songs on a Free account" do
    user.update!(plan: "Free")
    user.original_hashtags.create!(tag: "Leo", date: Date.new(2024, 3, 9))
    write("2026-03-09", "<p>#Leo sang</p>", songs: [{ spotify_id: "abc", title: "Song", artists: ["Someone"] }])
    get entries_path

    expect(html).to have_css(".s-journal-text", text: "#Leo sang")
    expect(html).to have_no_css("#journal iframe, #journal a[href*='search']")
  end

  it "shows a photo sent on its own without an empty line over it" do
    entry = write("2026-03-09", "<p><br></p>")
    get entries_path
    expect(html).to have_content("Entry has no content.")

    entry.update!(uploading_image: true)
    get entries_path
    row = Capybara.string(response.body).find("article")
    expect(row).to have_css("a.j-photo img[alt='Photo from March 9, 2026']")
    expect(row).to have_no_css(".s-journal-text")
    expect(row).to have_no_content("Entry has no content.")
  end

  it "has page numbers above the list only past the first page" do
    3.times { |week| write((Date.new(2026, 3, 2) + week.weeks).iso8601, "<p>Week #{week}</p>") }
    get entries_path(per: 1)
    expect(html).to have_css("nav[aria-label='pager']", count: 1)
    get entries_path(per: 1, page: 2)
    expect(Capybara.string(response.body)).to have_css("nav[aria-label='pager']", count: 2)
  end

  it "offers a year's entries as an export" do
    write("2026-03-09", "<p>Monday</p>")
    get group_entries_path("2026")
    expect(html).to have_link("Export Entries from 2026", href: export_entries_path(year: "2026"))
  end

  describe "deleting an entry from it" do
    let!(:monday) { write("2026-03-09", "<p>Monday</p>") }

    it "comes back to the page it was on" do
      write("2026-03-02", "<p>The week before</p>")
      get group_entries_path("2026", "03")
      delete html.find_link("Delete Entry", visible: :all, match: :first)["href"]
      expect(response).to redirect_to("/entries/2026/03")
    end

    it "says it's gone when it was the last one there" do
      delete entry_path(monday, return_to: "/entries/2026/03")
      follow_redirect!
      expect(response).to redirect_to(today_path)
      expect(flash[:notice]).to eq "Entry deleted successfully."
      expect(flash[:alert]).to be_nil
    end

    it "goes to the first page when it was the last one on a later page" do
      ["/entries", "/entries/2026", "/entries/2026/03"].each do |list|
        entry = write("2026-03-02", "<p>The week before</p>")
        delete entry_path(entry, return_to: "#{list}?page=2")
        follow_redirect!
        expect(response).to redirect_to(list)
        expect(flash[:notice]).to eq "Entry deleted successfully."
      end
    end

    it "doesn't go to another site" do
      delete entry_path(monday, return_to: "https://example.com/entries")
      expect(response).to redirect_to(entries_path)
    end
  end
end
