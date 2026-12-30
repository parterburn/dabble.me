require "rails_helper"

RSpec.describe "Yearly Rewind page", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  include_context "has all objects"

  # What each number counts, and the number.
  def stats
    Nokogiri::HTML(response.body).css("dl > div").to_h { |stat| [stat.at_css("dt").text, stat.at_css("dd").text] }
  end

  def bars(section)
    Nokogiri::HTML(response.body).css("section[aria-labelledby=#{section}] li .sr-only").map(&:text)
  end

  describe "old /review links" do
    it "forward permanently to /rewind" do
      get "/review/2025"
      expect(response).to have_http_status(:moved_permanently)
      expect(response).to redirect_to("/rewind/2025")

      get "/review"
      expect(response).to redirect_to("/rewind")
    end

    it "drop anything that isn't a year" do
      get "/review/javascript:alert(1)"
      expect(response).to redirect_to("/rewind")
    end
  end

  describe "GET /rewind/:year" do
    before do
      # Not paid_user.entries.destroy_all: that caches an empty association
      # on the very object the request then signs in as.
      Entry.where(user: paid_user).destroy_all
      [Date.new(2026, 3, 1), Date.new(2026, 3, 2), Date.new(2026, 3, 3), Date.new(2026, 3, 10)].each do |date|
        create(:entry, user: paid_user, date: date, body: "Wrote today")
      end
      create(:entry, user: paid_user, date: Date.new(2025, 12, 30), body: "Last year")
      create(:entry, user: paid_user, date: Date.new(2025, 12, 31), body: "Last year")
      sign_in paid_user
    end

    it "is called the year's Rewind and shows that year's longest streak" do
      get "/rewind/2026"

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("<title>2026 Rewind — Dabble me.</title>")
      page = Capybara.string(response.body)
      expect(page).to have_css("h1", text: "Your 2026 Rewind")
      expect(page).to have_link("2025", href: "/rewind/2025")
      expect(page).to have_css("nav[aria-label=Years] [aria-current=page]", text: "2026", count: 1)
      # Mar 1-3 in a row; the Dec 30-31 run belongs to 2025.
      expect(stats["longest streak"]).to eq("3 days")
      expect(response.body).not_to match(/Year in Review/i)
    end

    it "counts entries, words, days and months" do
      create(:entry, user: paid_user, date: Date.new(2026, 5, 4), body: "<p>A long #Hike up the hill, then <b>another</b> #hike</p>")

      get "/rewind/2026"

      expect(stats).to include("entries" => "5", "in 2026" => "17", "average per entry" => "3")
      expect(bars("days-of-the-week")).to eq(["Sunday: 1 entry", "Monday: 2 entries", "Tuesday: 2 entries", "Wednesday: 0 entries", "Thursday: 0 entries", "Friday: 0 entries", "Saturday: 0 entries"])
      expect(bars("months")).to include("March: 4 entries", "May: 1 entry", "June: 0 entries")
      page = Capybara.string(response.body)
      expect(page.all("section[aria-labelledby=top-words] li").first.text.squish).to eq("today 4")
      expect(page.find("section[aria-labelledby=top-hashtags] li").text.squish).to eq("#hike 2")
      expect(page).to have_link("#hike", href: search_path(search: { term: "#hike" }))
    end

    it "compares 2025's entries with everyone's" do
      get "/rewind/2025"

      expect(Capybara.string(response.body)).to have_text("Your entries run way shorter than everyone's average, 196 words.")
    end

    it "shows a free account its days, and keeps the rest out of the page" do
      paid_user.update_columns(plan: "Free")

      get "/rewind/2026"

      expect(stats).to include("entries" => "4", "longest streak" => "3 days")
      page = Capybara.string(response.body)
      expect(page).to have_css(".s-pro-card", text: "There's more to your 2026")
      expect(page).to have_css("section", count: 1)
    end

    it "leaves the streak out when no two days are in a row" do
      paid_user.entries.where(date: [Date.new(2026, 3, 2), Date.new(2026, 3, 3)]).delete_all

      get "/rewind/2026"

      expect(stats).to include("entries" => "2")
      expect(stats).not_to include("longest streak")
    end
  end

  describe "GET /rewind/all" do
    before do
      Entry.where(user: paid_user).destroy_all
      travel_to Time.zone.local(2026, 3, 10, 18)
      [Date.new(2024, 2, 28), Date.new(2024, 2, 29), Date.new(2024, 3, 1), Date.new(2026, 3, 1), Date.new(2026, 3, 9)].each do |date|
        create(:entry, user: paid_user, date: date, body: "<p>Saw a lake</p><p>Lake &amp; hills #Hike</p>")
      end
      sign_in paid_user
    end

    after { travel_back }

    def page
      Capybara.string(response.body)
    end

    it "shows the iPhone app's totals, and leads from each year to its own" do
      get "/rewind/all"

      app = Api::JournalStats.new(paid_user).as_json
      expect(stats).to include("entries" => app[:total_entries].to_s, "in all" => app[:total_words].to_s, "longest streak, in\u00A02024" => "3 days",
                               "of days since February\u00A02024" => "1%")
      expect(page).to have_css("nav[aria-label=Years] [aria-current=page]", text: "All years", count: 1)
      expect(page.all("nav[aria-label=Years] a").map(&:text)).to eq(["All years", "2026", "2024"])
      expect(page).to have_link("2024", href: "/rewind/2024")

      get "/rewind/2024"
      expect(page).to have_link("All years", href: "/rewind/all")
    end

    it "adds up the words of its years" do
      create(:entry, user: paid_user, date: Date.new(2026, 3, 3), body: "Up at 8 am")

      in_years = [2024, 2026].map do |year|
        get "/rewind/#{year}"
        stats["in #{year}"].to_i
      end
      get "/rewind/all"

      expect(stats["in all"].to_i).to eq(in_years.sum)
    end

    it "has a square for each month up to this one, leading to its entries" do
      get "/rewind/all"

      years = page.all("section[aria-labelledby=every-month] tbody tr")
      expect(years.map { |year| year.text.squish }).to eq(["2026 0 entries 0 entries 2 entries 2", "2025 #{(['0 entries'] * 12).join(' ')} 0", "2024 0 entries 2 entries 1 entry #{(['0 entries'] * 9).join(' ')} 3"])
      expect(years[1]).to have_no_css("a")
      expect(years.last).to have_css("a[href='#{group_entries_path(2024, '02')}'][title='February 2024: 2 entries']")
    end

    it "leaves out the empty years when an old entry would add dozens of them" do
      create(:entry, user: paid_user, date: Date.new(1961, 7, 4), body: "Born")

      get "/rewind/all"

      expect(page.all("section[aria-labelledby=every-month] tbody th").map { |year| year.text.strip }).to eq(%w[2026 2024 1961])
    end

    it "counts the words, hashtags, and weekdays of every year" do
      get "/rewind/all"

      expect(page.all("section[aria-labelledby=top-words] li").map { |row| row.text.squish }).to include("lake 10", "hills 5")
      expect(page.find("section[aria-labelledby=top-hashtags] li").text.squish).to eq("#Hike 5")
      expect(bars("days-of-the-week")).to include("Wednesday: 1 entry", "Friday: 1 entry")
    end

    it "shows a free account its months, and keeps the rest out of the page" do
      paid_user.update_columns(plan: "Free", first_name: "Pat") # a random name can hold "lake"

      get "/rewind/all"

      expect(stats).to include("entries" => "5")
      expect(page).to have_css(".s-pro-card", text: "There's more to your years")
      expect(page).to have_css("section", count: 1)
      expect(response.body).not_to match(/lake|hike/i)
    end

    it "sends an empty journal back" do
      Entry.where(user: paid_user).destroy_all

      get "/rewind/all"

      expect(response).to redirect_to(entries_path)
    end
  end
end
