require "rails_helper"

RSpec.describe "Yearly Rewind page", type: :request do
  include_context "has all objects"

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

    # What each number counts, and the number.
    def stats
      Nokogiri::HTML(response.body).css("dl > div").to_h { |stat| [stat.at_css("dt").text, stat.at_css("dd").text] }
    end

    def bars(section)
      Nokogiri::HTML(response.body).css("section[aria-labelledby=#{section}] li .sr-only").map(&:text)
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
end
