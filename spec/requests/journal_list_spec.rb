# frozen_string_literal: true

require "rails_helper"

# What the Journal (entries/index) lists, and how.
RSpec.describe "The Journal's list", type: :request do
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

    expect(html.all("#journal h2").map(&:text)).to eq ["March 2026", "December 2025"]
    expect(html.all("#journal article").map { |row| row.find("h3 .sr-only").text })
      .to eq ["Monday, March 9, 2026", "Monday, March 2, 2026", "Wednesday, December 31, 2025"]
    expect(html.first("#journal h3 a")["href"]).to eq "/entries/2026/3/9"
    expect(html.first("#journal h3 a").all("[aria-hidden]").map(&:text)).to eq %w[Mon 9]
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

    def tag_lines
      sign_in User.find(user.id) # without the tags the last request loaded
      get entries_path
      Capybara.string(response.body).all("#journal li").map { |line| line.text.squish }
    end

    it "says how long it had been that day" do
      user.original_hashtags.create!(tag: "Trip", date: Date.new(2026, 6, 9))
      write("2026-03-09", "<p>#Leo and #work before the #trip</p>")

      expect(tag_lines).to eq ["#Leo 2 years", "#trip in 3 months"]
      expect(html).to have_css(".s-journal-text a", text: "#work")
    end

    it "leaves out one saved without a date" do
      leo.update_column(:date, nil)
      write("2026-03-09", "<p>#Leo</p>")
      expect(tag_lines).to be_empty
    end

    it "keeps up when a date changes or goes" do
      allow_any_instance_of(EntriesController).to receive_messages(perform_caching: true, cache_store: ActiveSupport::Cache::MemoryStore.new)
      user.original_hashtags.create!(tag: "work", date: Date.new(2025, 1, 9), updated_at: 1.hour.from_now)
      write("2026-03-09", "<p>#Leo</p>")
      expect(tag_lines).to eq ["#Leo 2 years"]

      leo.update!(date: Date.new(2023, 3, 9), updated_at: 1.minute.from_now)
      expect(tag_lines).to eq ["#Leo 3 years"]

      leo.destroy!
      expect(tag_lines).to be_empty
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
