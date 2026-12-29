# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/sentry_sensitive_scrubber")

RSpec.describe "iOS app API (/api/v1)", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:free_user) { create(:user) }
  let(:pro_user) { create(:user, plan: "PRO Monthly") }
  let(:mobile_app) { MobileApp.ensure_application! }

  def token_for(user, application: mobile_app, scopes: MobileApp::SCOPE)
    Doorkeeper::AccessToken.create!(application: application, resource_owner_id: user.id, scopes: scopes).plaintext_token
  end

  def auth(user)
    { "Authorization" => "Bearer #{token_for(user)}" }
  end

  def json
    JSON.parse(response.body)
  end

  describe "authentication" do
    it "rejects requests without a token" do
      get "/api/v1/me"
      expect(response).to have_http_status(:unauthorized)
      expect(json["error"]).to eq("unauthorized")
    end

    it "rejects MCP tokens" do
      mcp_app = Doorkeeper::Application.create!(name: "Claude", redirect_uri: "https://claude.ai/callback", confidential: false, scopes: "mcp:access")
      get "/api/v1/me", headers: { "Authorization" => "Bearer #{token_for(pro_user, application: mcp_app, scopes: 'mcp:access')}" }
      expect(response).to have_http_status(:forbidden)
    end

    it "does not let app tokens call the MCP endpoint" do
      post "/mcp", params: { jsonrpc: "2.0", id: 1, method: "tools/list" }.to_json,
                   headers: auth(pro_user).merge("Content-Type" => "application/json")
      expect(response).to have_http_status(:forbidden)
    end

    it "blocks accounts pending deletion" do
      free_user.update_column(:deleted_at, Time.current)
      get "/api/v1/me", headers: auth(free_user)
      expect(response).to have_http_status(:forbidden)
      expect(json["error"]).to eq("account_pending_deletion")
    end
  end

  it "names the journal's time zone as the app's clock knows it" do
    pro_user.update!(send_timezone: "Mountain Time (US & Canada)")
    get "/api/v1/me", headers: auth(pro_user)
    expect(json).to include("timezone" => "Mountain Time (US & Canada)", "timezone_identifier" => "America/Denver")
  end

  describe "GET /api/v1/me" do
    it "describes a free account" do
      get "/api/v1/me", headers: auth(free_user)
      expect(response).to have_http_status(:ok)
      expect(json).to include("email" => free_user.email, "plan" => "free", "can_write" => true,
                              "can_add_photos" => false, "can_edit" => false, "can_search" => false,
                              "can_delete" => true, "can_add_links" => false, "can_see_stats" => false)
      expect(json["today"]).to match(/\A\d{4}-\d{2}-\d{2}\z/)
    end

    it "gives the full name when one is set" do
      free_user.update!(first_name: "Sam", last_name: "Rivera")
      get "/api/v1/me", headers: auth(free_user)
      expect(json).to include("first_name" => "Sam", "name" => "Sam Rivera")

      free_user.update!(first_name: nil, last_name: nil)
      get "/api/v1/me", headers: auth(free_user)
      expect(json["name"]).to be_nil
    end

    it "describes a PRO account" do
      get "/api/v1/me", headers: auth(pro_user)
      expect(json).to include("plan" => "pro", "can_write" => true, "can_add_photos" => true, "can_edit" => true, "can_search" => true,
                              "can_delete" => true, "can_add_links" => true, "can_see_stats" => true)
    end

    it "includes the Claude and ChatGPT connector links and what's still needed to use them" do
      get "/api/v1/me", headers: auth(free_user)
      expect(json["ai_connectors"]).to include(
        "claude_url" => ApplicationHelper.claude_plugin_directory_url,
        "chatgpt_url" => ApplicationHelper.chatgpt_plugin_directory_url,
        "requires_pro" => true,
        "requires_security_setup" => false
      )
      get "/api/v1/me", headers: auth(pro_user)
      expect(json["ai_connectors"]).to include("requires_pro" => false, "requires_security_setup" => false)
    end
  end

  describe "PATCH /api/v1/me" do
    it "sets the first name and returns the account" do
      free_user.update!(first_name: nil, last_name: nil)
      patch "/api/v1/me", params: { first_name: "  Sam " }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(json).to include("first_name" => "Sam", "last_name" => nil, "name" => "Sam", "email" => free_user.email)
      expect(free_user.reload.first_name).to eq("Sam")
    end

    it "changes only the names it is sent, and clears one sent blank" do
      free_user.update!(first_name: "Sam", last_name: "Rivera")
      patch "/api/v1/me", params: { last_name: "Lee" }, headers: auth(free_user), as: :json
      expect(json).to include("first_name" => "Sam", "last_name" => "Lee", "name" => "Sam Lee")

      patch "/api/v1/me", params: { last_name: "" }, headers: auth(free_user), as: :json
      expect(free_user.reload.last_name).to be_nil
      expect(free_user.first_name).to eq("Sam")
    end

    it "leaves a name sent as null alone" do
      free_user.update!(first_name: "Sam", last_name: "Rivera")
      patch "/api/v1/me", params: { first_name: nil, last_name: "Lee" }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(free_user.reload.first_name).to eq("Sam")
      expect(free_user.last_name).to eq("Lee")
    end

    it "refuses a name that isn't text" do
      free_user.update!(first_name: "Sam")
      patch "/api/v1/me", params: { first_name: ["a"] }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(free_user.reload.first_name).to eq("Sam")
    end

    it "refuses a name that's too long" do
      free_user.update!(first_name: "Sam")
      patch "/api/v1/me", params: { first_name: "a" * 101 }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(free_user.reload.first_name).to eq("Sam")
    end

    it "needs a token" do
      patch "/api/v1/me", params: { first_name: "Sam" }, as: :json
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "reading entries" do
    let!(:mine) { create(:entry, user: free_user, date: Time.zone.local(2025, 3, 4), body: "<p>Hello <b>there</b> #coffee</p>") }
    let!(:older) { create(:entry, user: free_user, date: Time.zone.local(2024, 1, 2), body: "<p>Older</p>") }
    let!(:theirs) { create(:entry, user: pro_user, body: "<p>Not yours</p>") }

    it "lists only the user's entries, newest first, for free users too" do
      get "/api/v1/entries", headers: auth(free_user)
      expect(response).to have_http_status(:ok)
      expect(json["entries"].map { |e| e["id"] }).to eq([mine.id, older.id])
      expect(json["entries"].first).to include("date" => "2025-03-04", "hashtags" => ["coffee"])
      expect(json["entries"].first["preview_text"]).to eq("Hello **there** #coffee")
      expect(json).to include("page" => 1, "next_page" => nil, "total_count" => 2)
    end

    it "paginates" do
      get "/api/v1/entries", params: { per: 1 }, headers: auth(free_user)
      expect(json["entries"].size).to eq(1)
      expect(json["next_page"]).to eq(2)
    end

    it "filters by year and month" do
      get "/api/v1/entries", params: { year: 2024, month: 1 }, headers: auth(free_user)
      expect(json["entries"].map { |e| e["id"] }).to eq([older.id])
    end

    it "includes an entry's Spotify songs in the timeline and on the entry" do
      entry = create(:entry, user: free_user, date: Time.zone.local(2025, 3, 9), body: "<p>On repeat</p>")
      # Saving looks songs up on Spotify (Entry#find_songs); store one as it would.
      entry.update_column(:songs, [{ "spotify_id" => "4uLU6hMCjMI75M1A2tKUQC", "title" => "Never Gonna Give You Up", "artists" => ["Rick Astley"] }])
      get "/api/v1/entries", params: { year: 2025, month: 3 }, headers: auth(free_user)
      song = json["entries"].find { |e| e["date"] == "2025-03-09" }["songs"].first
      expect(song).to eq("title" => "Never Gonna Give You Up", "artists" => ["Rick Astley"],
                         "spotify_url" => "https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC")
    end

    it "says when an entry's preview text was cut short" do
      long_entry = create(:entry, user: free_user, date: Time.zone.local(2025, 3, 10), body: "<p>#{(['word'] * 400).join(' ')}</p>")
      get "/api/v1/entries", params: { year: 2025, month: 3 }, headers: auth(free_user)
      long = json["entries"].find { |e| e["id"] == long_entry.id }
      expect(long["preview_truncated"]).to be(true)
      expect(long["preview_text"].length).to be < 1500 # it backs up to a word, so length alone doesn't tell
      expect(json["entries"].find { |e| e["id"] == mine.id }["preview_truncated"]).to be(false)
    end

    it "rejects a malformed year" do
      get "/api/v1/entries", params: { year: "abc" }, headers: auth(free_user)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "includes dated hashtags with their age on the entry's day" do
      free_user.original_hashtags.create!(tag: "Coffee", date: Date.new(2023, 11, 4))
      get "/api/v1/entries/#{mine.id}", headers: auth(free_user)
      expect(json["entry"]["dated_hashtags"]).to eq([{ "tag" => "coffee", "date" => "2023-11-04", "age" => "1 year and 4 months since entry" }])

      # The timeline's summaries carry them too.
      get "/api/v1/entries", params: { year: 2025, month: 3 }, headers: auth(free_user)
      expect(json["entries"].first["dated_hashtags"]).to eq([{ "tag" => "coffee", "date" => "2023-11-04", "age" => "1 year and 4 months since entry" }])
    end

    it "shows a single entry with text body" do
      get "/api/v1/entries/#{mine.id}", headers: auth(free_user)
      expect(response).to have_http_status(:ok)
      expect(json["entry"]["body_text"]).to include("Hello")
      expect(json["entry"]["web_url"]).to end_with("/entries/2025/3/4")
    end

    it "does not show other users' entries" do
      get "/api/v1/entries/#{theirs.id}", headers: auth(free_user)
      expect(response).to have_http_status(:not_found)
    end

    it "returns a random entry" do
      get "/api/v1/entries/random", headers: auth(free_user)
      expect(response).to have_http_status(:ok)
      expect([mine.id, older.id]).to include(json["entry"]["id"])
    end
  end

  describe "day navigation, months and today" do
    let!(:older) { create(:entry, user: pro_user, date: Time.zone.local(2024, 6, 3), body: "<p>June</p>") }
    let!(:middle) { create(:entry, user: pro_user, date: Time.zone.local(2024, 6, 20), body: "<p>Later June</p>") }
    let!(:newer) { create(:entry, user: pro_user, date: Time.zone.local(2025, 1, 2), body: "<p>New year</p>") }

    it "includes the previous and next entries by date" do
      get "/api/v1/entries/#{middle.id}", headers: auth(pro_user)
      expect(json["entry"]["previous_entry"]).to eq("id" => older.id, "date" => "2024-06-03")
      expect(json["entry"]["next_entry"]).to eq("id" => newer.id, "date" => "2025-01-02")

      get "/api/v1/entries/#{newer.id}", headers: auth(pro_user)
      expect(json["entry"]["next_entry"]).to be_nil
    end

    it "lists months with entry counts, newest first" do
      get "/api/v1/entries/months", headers: auth(pro_user)
      expect(json["months"]).to eq([
        { "year" => 2025, "month" => 1, "count" => 1 },
        { "year" => 2024, "month" => 6, "count" => 2 }
      ])
    end

    it "counts only entries with a photo when asked" do
      older.update_column(:image, "beach.jpg")
      newer.update_column(:image, "")
      get "/api/v1/entries/months", params: { photos: 1 }, headers: auth(pro_user)
      expect(json["months"]).to eq([{ "year" => 2024, "month" => 6, "count" => 1 }])
    end

    it "lists every day with an entry, newest first" do
      get "/api/v1/entries/days", headers: auth(pro_user)
      expect(json["days"]).to eq(%w[2025-01-02 2024-06-20 2024-06-03])

      # From a date on: the app's row of the last few days needn't be sent the whole journal.
      get "/api/v1/entries/days", params: { since: "2024-06-10" }, headers: auth(pro_user)
      expect(json["days"]).to eq(%w[2025-01-02 2024-06-20])
    end

    it "lists a random handful of the curated writing prompts" do
      Inspiration.create!(category: "Question", body: "What surprised   you today?")
      Inspiration.create!(category: "Question", body: "Who did you feel grateful for today?")
      Inspiration.create!(category: "Tip", body: "Write for five minutes.")
      get "/api/v1/prompts", headers: auth(pro_user)
      expect(json["prompts"]).to match_array(["What surprised you today?", "Who did you feel grateful for today?"])

      get "/api/v1/prompts", params: { count: 1 }, headers: auth(pro_user)
      expect(json["prompts"].size).to eq(1)
    end

    it "matches Journaling Suggestions songs on Spotify, null where there's no match" do
      bloom = SpotifyCatalog::Track.new(spotify_id: "abc123", artists: ["The Paper Kites"], title: "Bloom")
      allow(SpotifyCatalog).to receive(:find).and_return(nil)
      allow(SpotifyCatalog).to receive(:find).with(artist: "The Paper Kites", title: "Bloom", album: "").and_return(bloom)
      tracks = [{ artist: "The Paper Kites", title: "Bloom" }, { artist: "Nobody", title: "Nothing" }] +
               Array.new(10) { { artist: "A", title: "B" } }
      post "/api/v1/song_matches", params: { tracks: tracks }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(json["matches"].size).to eq(Api::V1::SongMatchesController::MAX)
      expect(json["matches"].first).to eq("spotify_id" => "abc123", "artists" => ["The Paper Kites"], "title" => "Bloom",
                                          "url" => "https://open.spotify.com/track/abc123")
      expect(json["matches"].second).to be_nil

      # Listening history stays out of logs and error reports.
      filtered = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter("tracks" => tracks)
      expect(filtered["tracks"]).to eq("[FILTERED]")
      expect(SentrySensitiveScrubber::PRIVATE_CONTENT_KEYS).to include("tracks")
    end

    it "lists an entry's calendar day in other years, newest first" do
      earlier = create(:entry, user: pro_user, date: Time.zone.local(2023, 6, 20), body: "<p>The year before</p>")
      later = create(:entry, user: pro_user, date: Time.zone.local(2025, 6, 20), body: "<p>The year after</p>")
      create(:entry, user: free_user, date: Time.zone.local(2023, 6, 20), body: "<p>Someone else's</p>")

      get "/api/v1/entries/#{middle.id}/same_day", headers: auth(pro_user)
      expect(json).to include("available" => true, "count" => 2)
      expect(json["entries"].map { |e| [e["id"], e["date"]] }).to eq([[later.id, "2025-06-20"], [earlier.id, "2023-06-20"]])

      get "/api/v1/entries/#{older.id}/same_day", headers: auth(pro_user)
      expect(json).to eq("available" => true, "count" => 0, "entries" => [])
    end

    it "steps to any calendar day: its entry or none, the nearest entries either side, and On This Day" do
      earlier = create(:entry, user: pro_user, date: Time.zone.local(2023, 6, 21), body: "<p>A year before</p>")

      # A day with no entry: null, the entries around it, and its date in other years.
      get "/api/v1/entries/day", params: { date: "2024-06-21" }, headers: auth(pro_user)
      expect(json["date"]).to eq("2024-06-21")
      expect(json["entry"]).to be_nil
      expect(json["previous_entry"]).to eq("id" => middle.id, "date" => "2024-06-20")
      expect(json["next_entry"]).to eq("id" => newer.id, "date" => "2025-01-02")
      expect(json["same_day"]).to include("available" => true, "count" => 1)
      expect(json["same_day"]["entries"].map { |e| e["id"] }).to eq([earlier.id])

      # A day with one: the entry in full (its own neighbours inside it), not itself under On This Day.
      get "/api/v1/entries/day", params: { date: "2024-06-20" }, headers: auth(pro_user)
      expect(json["entry"]["id"]).to eq(middle.id)
      expect(json["entry"]["previous_entry"]).to eq("id" => older.id, "date" => "2024-06-03")
      expect(json["previous_entry"]).to be_nil
      expect(json["same_day"]).to include("count" => 0)

      # Before the first entry: nothing earlier.
      get "/api/v1/entries/day", params: { date: "2023-01-01" }, headers: auth(pro_user)
      expect(json["previous_entry"]).to be_nil
      expect(json["next_entry"]).to eq("id" => earlier.id, "date" => "2023-06-21")

      ["June 21", "+99999-01-01", "-4712-01-01", "2024-02-30", ""].each do |bad|
        get "/api/v1/entries/day", params: { date: bad }, headers: auth(pro_user)
        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    it "matches Feb 29 only in leap years" do
      leap = create(:entry, user: pro_user, date: Time.zone.local(2020, 2, 29), body: "<p>Leap day</p>")
      create(:entry, user: pro_user, date: Time.zone.local(2023, 2, 28), body: "<p>Not a leap year</p>")

      get "/api/v1/entries/day", params: { date: "2024-02-29" }, headers: auth(pro_user)
      expect(json["same_day"]["entries"].map { |e| e["id"] }).to eq([leap.id])
    end

    it "gives a free account only On This Day's count for a day" do
      create(:entry, user: free_user, date: Time.zone.local(2023, 6, 21), body: "<p>A year before</p>")
      get "/api/v1/entries/day", params: { date: "2024-06-21" }, headers: auth(free_user)
      expect(json["entry"]).to be_nil
      expect(json["same_day"]).to eq("available" => false, "count" => 1, "entries" => [])

      get "/api/v1/entries/day", params: { date: "2023-06-21" }, headers: auth(free_user)
      expect(json["entry"]["body_text"]).to be_present
    end

    it "tells a free account how many there are, without the entries" do
      mine = create(:entry, user: free_user, date: Time.zone.local(2024, 6, 20), body: "<p>Mine</p>")
      create(:entry, user: free_user, date: Time.zone.local(2023, 6, 20), body: "<p>The year before</p>")

      get "/api/v1/entries/#{mine.id}/same_day", headers: auth(free_user)
      expect(json).to eq("available" => false, "count" => 1, "entries" => [])

      get "/api/v1/entries/#{middle.id}/same_day", headers: auth(free_user)
      expect(response).to have_http_status(:not_found)
    end

        it "summarizes today: today's entry, On This Day with years ago, and a prompt" do
      Inspiration.create!(category: "Question", body: "What surprised you today?")
      travel_to Time.find_zone(pro_user.send_timezone).local(2026, 6, 20, 12) do
        todays = create(:entry, user: pro_user, date: Date.new(2026, 6, 20).to_s, body: "<p>Today</p>")
        get "/api/v1/today", headers: auth(pro_user)
        expect(json["date"]).to eq("2026-06-20")
        expect(json["entry"]["id"]).to eq(todays.id)
        expect(json["on_this_day"].map { |e| [e["id"], e["years_ago"]] }).to eq([[middle.id, 2]])
        expect(json["on_this_day_available"]).to be(true)
        expect(json["prompt"]).to eq("What surprised you today?")
        expect(json["current_streak"]).to eq(1)
        expect(json["entries_this_year"]).to eq(1)
        expect(json["throwback"]).to be_nil # On This Day has entries
      end
    end

    it "lists upcoming days that have memories, with counts and no entry text" do
      travel_to Time.find_zone(pro_user.send_timezone).local(2026, 6, 18, 12) do
        get "/api/v1/entries/memory_days", params: { days: 5 }, headers: auth(pro_user)
        # middle (2024-06-20) falls on June 20, two days out; older (June 3) is outside the window.
        expect(json["days"]).to eq([{ "date" => "2026-06-20", "count" => 1, "first_year" => 2024 }])
      end

      get "/api/v1/entries/memory_days", headers: auth(free_user)
      expect(response).to have_http_status(:forbidden)
    end

    it "offers a throwback when nothing was written on this date in earlier years" do
      travel_to Time.find_zone(free_user.send_timezone).local(2026, 6, 20, 12) do
        get "/api/v1/today", headers: auth(free_user)
        expect(json["throwback"]).to be_nil # nothing to look back on yet

        month_ago = create(:entry, user: free_user, date: Date.new(2026, 5, 20).to_s, body: "<p>A month back</p>")
        create(:entry, user: free_user, date: Date.new(2026, 6, 20).to_s, body: "<p>Today</p>")
        get "/api/v1/today", headers: auth(free_user)
        expect(json["throwback"]).to include("id" => month_ago.id, "days_ago" => 31)

        # Otherwise any earlier entry, the same one all day, minus words left out of past entries.
        month_ago.update!(date: Date.new(2026, 3, 2))
        create(:entry, user: free_user, date: Date.new(2026, 4, 9).to_s, body: "<p>Doctor visit</p>")
        free_user.update!(past_filter: "doctor")
        picks = 3.times.map { get "/api/v1/today", headers: auth(free_user); json["throwback"]["id"] }
        expect(picks.uniq).to eq([month_ago.id])
      end
    end

    it "falls back to an older entry when the past year has none, even the only one" do
      travel_to Time.find_zone(free_user.send_timezone).local(2026, 6, 20, 12) do
        free_user.update!(way_back_past_entries: false)
        only = create(:entry, user: free_user, date: Date.new(2023, 1, 5).to_s, body: "<p>Long ago</p>")
        get "/api/v1/today", headers: auth(free_user)
        expect(json["throwback"]).to include("id" => only.id)

        # Once the past year has one, that's the pool again.
        recent = create(:entry, user: free_user, date: Date.new(2026, 2, 3).to_s, body: "<p>This year</p>")
        get "/api/v1/today", headers: auth(free_user)
        expect(json["throwback"]).to include("id" => recent.id)
      end
    end

    it "picks the last leap day's entry on Feb 29" do
      travel_to Time.find_zone(free_user.send_timezone).local(2028, 2, 29, 12) do
        leap = create(:entry, user: free_user, date: Date.new(2024, 2, 29).to_s, body: "<p>Leap day</p>")
        create(:entry, user: free_user, date: Date.new(2028, 1, 10).to_s, body: "<p>January</p>")
        get "/api/v1/today", headers: auth(free_user)
        expect(json["throwback"]).to include("id" => leap.id)
      end
    end

    it "keeps On This Day for PRO on the Today endpoint" do
      create(:entry, user: free_user, date: 1.year.ago, body: "<p>Last year</p>")
      get "/api/v1/today", headers: auth(free_user)
      expect(json).to include("on_this_day" => [], "on_this_day_available" => false, "entry" => nil)
    end
  end

  describe "the phone's time zone (X-Time-Zone)" do
    # 6 PM June 20 in Denver is 1 AM June 21 in Lisbon.
    let(:evening_in_denver) { Time.find_zone("America/Denver").local(2026, 6, 20, 18) }

    before { pro_user.update!(send_timezone: "Mountain Time (US & Canada)") }

    it "dates Today by the phone's zone, and by the Email tab's without one" do
      travel_to evening_in_denver do
        get "/api/v1/today", headers: auth(pro_user).merge("X-Time-Zone" => "Europe/Lisbon")
        expect(json["date"]).to eq("2026-06-21")

        # Older builds send no header; the zone doesn't stick to the next request either.
        get "/api/v1/today", headers: auth(pro_user)
        expect(json["date"]).to eq("2026-06-20")
      end
      expect(pro_user.reload.send_timezone).to eq("Mountain Time (US & Canada)")
    end

    it "ignores a zone that isn't a tz database name" do
      travel_to evening_in_denver do
        ["Mars/Olympus", "Lisbon", "", "../../etc/passwd", "A" * 200].each do |zone|
          get "/api/v1/today", headers: auth(pro_user).merge("X-Time-Zone" => zone)
          expect(response).to have_http_status(:ok)
          expect(json["date"]).to eq("2026-06-20")
        end
      end
    end

    it "uses the phone's date for me, a new entry's default date and memory days" do
      create(:entry, user: pro_user, date: Time.zone.local(2024, 6, 21), body: "<p>Two years ago</p>")
      headers = auth(pro_user).merge("X-Time-Zone" => "Europe/Lisbon")
      travel_to evening_in_denver do
        get "/api/v1/me", headers: headers
        expect(json["today"]).to eq("2026-06-21")
        # The Email tab's zone is still the account's.
        expect(json["timezone_identifier"]).to eq("America/Denver")

        get "/api/v1/entries/memory_days", params: { days: 1 }, headers: headers
        expect(json["days"].map { |d| d["date"] }).to eq(["2026-06-21"])

        post "/api/v1/entries", params: { body: "Landed" }, headers: headers
        expect(json["entry"]["date"]).to eq("2026-06-21")
      end
    end

    it "lets an entry move to the phone's tomorrow-plus-one, no further" do
      entry = create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 1), body: "<p>Moved</p>")
      headers = auth(pro_user).merge("X-Time-Zone" => "Pacific/Kiritimati") # UTC+14: already June 21
      travel_to evening_in_denver do
        patch "/api/v1/entries/#{entry.id}", params: { date: "2026-06-22" }, headers: headers
        expect(response).to have_http_status(:ok)

        patch "/api/v1/entries/#{entry.id}", params: { date: "2026-06-23" }, headers: headers
        expect(json["error"]).to eq("invalid_date")
      end
    end
  end

  describe "document" do
    it "is exact for formatting the app can hold, and simplified (and marked so) otherwise" do
      editable = create(:entry, user: pro_user, body: "<p>Hi <b>there</b></p>")
      complex = create(:entry, user: pro_user, date: 1.day.ago, body: %(<h2>Trip</h2><blockquote>quoted <i>well</i></blockquote><p><img src="https://x.test/a.png">After</p>))
      exact = Api::EntrySerializer.full(editable)
      expect(exact[:document]).to eq([
        { "type" => "paragraph", "runs" => [{ "text" => "Hi " }, { "text" => "there", "bold" => true }] }
      ])
      expect(exact[:document_simplified]).to be(false)
      simplified = Api::EntrySerializer.full(complex)
      expect(simplified[:document_simplified]).to be(true)
      expect(simplified[:document]).to eq([
        { "type" => "paragraph", "runs" => [{ "text" => "Trip", "bold" => true }] },
        { "type" => "paragraph", "runs" => [{ "text" => "quoted " }, { "text" => "well", "italic" => true }] },
        { "type" => "paragraph", "runs" => [{ "text" => "After" }] }
      ])
    end
  end

  describe "writing entries" do
    it "keeps a link's text but drops the link for free accounts (links are PRO)" do
      doc = [{ type: "paragraph", runs: [{ text: "See " }, { text: "this", link: "https://example.com" }] }]
      post "/api/v1/entries", params: { date: "2026-01-04", document: doc }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:created)
      expect(free_user.entries.last.body).to include("See this")
      expect(free_user.entries.last.body).not_to include("href")

      post "/api/v1/entries", params: { date: "2026-01-04", document: doc }, headers: auth(pro_user), as: :json
      expect(pro_user.entries.last.body).to include('href="https://example.com"')
    end

    it "lets free accounts write text entries but not add photos" do
      post "/api/v1/entries", params: { date: "2026-01-02", body: "Hi" }, headers: auth(free_user)
      expect(response).to have_http_status(:created)
      expect(free_user.entries.count).to eq(1)

      key = "#{Mcp::PresignedImageUpload.key_prefix_for(free_user)}x.jpg"
      post "/api/v1/entries", params: { date: "2026-01-03", body: "Pic", uploaded_image_keys: [key] }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:forbidden)
      expect(json["error"]).to eq("pro_required")
      expect(free_user.entries.count).to eq(1)

      post "/api/v1/image_uploads", params: { photos: [{ filename: "p.jpg", content_type: "image/jpeg" }] }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:forbidden)
    end

    it "creates an entry, then merges a second one on the same day" do
      post "/api/v1/entries", params: { date: "2026-01-02", body: "First" }, headers: auth(pro_user)
      expect(response).to have_http_status(:created)
      expect(json["entry"]).to include("date" => "2026-01-02")
      expect(json["entry"]["document"]).to eq([{ "type" => "paragraph", "runs" => [{ "text" => "First" }] }])

      post "/api/v1/entries", params: { date: "2026-01-02", body: "Second" }, headers: auth(pro_user)
      expect(response).to have_http_status(:ok)
      expect(json["merged"]).to be(true)
      expect(pro_user.entries.count).to eq(1)
      expect(pro_user.entries.first.body).to include("<hr>")
    end

    it "keeps the journal day for users east of UTC" do
      pro_user.update!(send_timezone: "Tokyo")
      post "/api/v1/entries", params: { date: "2026-11-08", body: "Konbanwa" }, headers: auth(pro_user)
      expect(json["entry"]["date"]).to eq("2026-11-08")

      get "/api/v1/entries", params: { year: 2026, month: 11 }, headers: auth(pro_user)
      expect(json["entries"].map { |e| e["date"] }).to eq(["2026-11-08"])

      post "/api/v1/entries", params: { date: "2026-11-08", body: "Again" }, headers: auth(pro_user)
      expect(json["merged"]).to be(true)
    end

    it "creates a formatted entry from a document" do
      document = [
        { type: "paragraph", runs: [{ text: "Great " }, { text: "hike", bold: true }] },
        { type: "bullet", runs: [{ text: "Trail", link: "https://alltrails.test/x" }] }
      ]
      post "/api/v1/entries", params: { date: "2026-01-03", document: document }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:created)
      expect(pro_user.entries.first.body).to eq(
        "<p>Great <strong>hike</strong></p>\n<ul>\n" +
        %(<li><a href="https://alltrails.test/x" target="_blank">Trail</a></li>\n</ul>)
      )
    end

    it "rejects a malformed document" do
      post "/api/v1/entries", params: { date: "2026-01-03", document: [{ type: "script" }] }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["error"]).to eq("invalid_document")
      expect(pro_user.entries.count).to eq(0)
    end

    it "rejects a blank entry" do
      post "/api/v1/entries", params: { date: "2026-01-02", body: " " }, headers: auth(pro_user)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "updates a formatted entry" do
      entry = create(:entry, user: pro_user, body: "<div>Old <b>bold</b></div><div><br></div><div>more</div>")
      document = [{ type: "paragraph", runs: [{ text: "New " }, { text: "bold", bold: true }] }]
      patch "/api/v1/entries/#{entry.id}", params: { document: document }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(entry.reload.body).to eq("<p>New <strong>bold</strong></p>")
      expect(json["entry"]["document"]).to eq([
        { "type" => "paragraph", "runs" => [{ "text" => "New " }, { "text" => "bold", "bold" => true }] }
      ])
    end

    it "refuses an empty document" do
      entry = create(:entry, user: pro_user, body: "<p>Old</p>")
      patch "/api/v1/entries/#{entry.id}", params: { document: [{ type: "paragraph", runs: [{ text: " " }] }] },
                                           headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(entry.reload.body).to eq("<p>Old</p>")
    end

    it "saves an edit of an entry with formatting the app can't hold, simplified" do
      entry = create(:entry, user: pro_user, body: %(<p><span style="color:red">Red</span></p>))
      patch "/api/v1/entries/#{entry.id}", params: { document: [{ type: "paragraph", runs: [{ text: "Red and more" }] }] },
                                           headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(entry.reload.body).to eq("<p>Red and more</p>")
      expect(json["entry"]["document_simplified"]).to be(false)
    end

    it "merges an entry into the one on the day it's moved to, when asked" do
      moved = create(:entry, user: pro_user, date: Time.zone.local(2025, 3, 4), body: "<p>Moved</p>")
      taken = create(:entry, user: pro_user, date: Time.zone.local(2025, 3, 6), body: "<p>Taken</p>")
      patch "/api/v1/entries/#{moved.id}", headers: auth(pro_user), as: :json,
                                           params: { date: "2025-03-06", merge: true, document: [{ type: "paragraph", runs: [{ text: "Moved, edited" }] }] }
      expect(response).to have_http_status(:ok)
      expect(json["merged"]).to be(true)
      expect(json["entry"]["id"]).to eq(taken.id)
      expect(taken.reload.body).to eq("<p>Taken</p><hr><p>Moved, edited</p>")
      expect(Entry.exists?(moved.id)).to be(false)
    end

    it "moves an entry to another day, but not onto a day that has one or into the future" do
      entry = create(:entry, user: pro_user, date: Time.zone.local(2025, 3, 4), body: "<p>Moved</p>")
      create(:entry, user: pro_user, date: Time.zone.local(2025, 3, 6), body: "<p>Taken</p>")
      patch "/api/v1/entries/#{entry.id}", params: { date: "2025-03-05" }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(json["entry"]["date"]).to eq("2025-03-05")
      expect(entry.reload.date.to_date).to eq(Date.new(2025, 3, 5))
      expect(entry.body).to eq("<p>Moved</p>")

      patch "/api/v1/entries/#{entry.id}", params: { date: "2025-03-06" }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["error"]).to eq("date_taken")
      patch "/api/v1/entries/#{entry.id}", params: { date: 1.year.from_now.to_date.iso8601 }, headers: auth(pro_user), as: :json
      expect(json["error"]).to eq("invalid_date")
      expect(entry.reload.date.to_date).to eq(Date.new(2025, 3, 5))
    end

    it "requires PRO to edit, but free accounts can delete" do
      entry = create(:entry, user: free_user, body: "<p>Mine</p>")
      patch "/api/v1/entries/#{entry.id}", params: { document: [{ type: "paragraph", runs: [{ text: "x" }] }] },
                                           headers: auth(free_user), as: :json
      expect(response).to have_http_status(:forbidden)
      expect(entry.reload.body).to eq("<p>Mine</p>")
      delete "/api/v1/entries/#{entry.id}", headers: auth(free_user)
      expect(response).to have_http_status(:no_content).or have_http_status(:ok)
      expect(Entry.exists?(entry.id)).to be(false)
    end

    it "deletes an entry" do
      entry = create(:entry, user: pro_user, body: "<p>Bye</p>")
      delete "/api/v1/entries/#{entry.id}", headers: auth(pro_user)
      expect(response).to have_http_status(:no_content)
      expect(Entry.exists?(entry.id)).to be(false)
    end

    it "cannot delete another user's entry" do
      entry = create(:entry, user: free_user, body: "<p>Not yours</p>")
      delete "/api/v1/entries/#{entry.id}", headers: auth(pro_user)
      expect(response).to have_http_status(:not_found)
      expect(Entry.exists?(entry.id)).to be(true)
    end
  end

  describe "photos" do
    # Same stubbing as spec/controllers/entries_controller_update_image_spec.rb: a stored photo without S3.
    def give_photo(entry)
      entry.update_column(:image, "existing.jpg")
      allow_any_instance_of(ImageUploader).to receive(:blank?).and_return(false)
      allow_any_instance_of(ImageUploader).to receive(:file).and_return(
        instance_double(CarrierWave::Storage::Fog::File, content_type: "image/jpeg", filename: "existing.jpg",
                                                         path: "uploads/existing.jpg", empty?: false, exists?: true, size: 10)
      )
    end

    it "lists only entries with photos when asked" do
      with_photo = create(:entry, user: pro_user, date: Time.zone.local(2025, 2, 2), body: "<p>Beach</p>")
      create(:entry, user: pro_user, date: Time.zone.local(2025, 2, 3), body: "<p>No photo</p>")
      give_photo(with_photo)
      get "/api/v1/entries", params: { photos: 1 }, headers: auth(pro_user)
      expect(json["entries"].map { |e| e["id"] }).to eq([with_photo.id])
    end

    it "lists only entries with songs when asked" do
      with_song = create(:entry, user: pro_user, date: Time.zone.local(2025, 2, 2), body: "<p>Drive home</p>")
      create(:entry, user: pro_user, date: Time.zone.local(2025, 2, 3), body: "<p>Quiet</p>")
      with_song.update_column(:songs, [{ "spotify_id" => "abc123", "title" => "Song", "artists" => ["Band"] }])
      get "/api/v1/entries", params: { songs: 1 }, headers: auth(pro_user)
      expect(json["entries"].map { |e| e["id"] }).to eq([with_song.id])
      expect(json["entries"].first["songs"]).to eq([{ "title" => "Song", "artists" => ["Band"], "spotify_url" => "https://open.spotify.com/track/abc123" }])
    end

    def photo_key(user, name = SecureRandom.hex(4))
      "#{Mcp::PresignedImageUpload.key_prefix_for(user)}#{name}.jpg"
    end

    before do
      pro_user.update_column(:image_key, "pro-image-key") # stored photo paths include it
      allow(ProcessEntryImageJob).to receive(:perform_later)
      allow(ImageCollageJob).to receive(:perform_later)
    end

    it "presigns several uploads at once" do
      post "/api/v1/image_uploads", params: { photos: Array.new(3) { { filename: "photo.jpg", content_type: "image/jpeg" } } },
                                    headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:created)
      expect(json["uploads"].size).to eq(3)
      expect(json["uploads"].map { |u| u["uploaded_image_key"] }.uniq.size).to eq(3)
      expect(json["uploads"].first).to include("upload_method" => "PUT")
    end

    it "limits presigned uploads to the collage maximum" do
      post "/api/v1/image_uploads", params: { photos: Array.new(9) { { filename: "p.jpg", content_type: "image/jpeg" } } },
                                    headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "processes a single photo directly and shows it as processing right away" do
      key = photo_key(pro_user)
      post "/api/v1/entries", params: { date: "2026-02-01", body: "Pic", uploaded_image_keys: [key] }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:created)
      expect(json["entry"]["image_processing"]).to be(true)
      expect(ProcessEntryImageJob).to have_received(:perform_later).with(json["entry"]["id"], key)
      expect(ImageCollageJob).not_to have_received(:perform_later)
    end

    it "queues a collage for several photos and marks the entry processing before the job runs" do
      keys = Array.new(3) { photo_key(pro_user) }
      expect(ImageCollageJob).to receive(:perform_later) do |entry_id, urls:|
        expect(Entry.find(entry_id).uploading_image?).to be(true)
        expect(urls.size).to eq(3)
        expect(urls).to all(include("/tmp/mcp/"))
      end
      post "/api/v1/entries", params: { date: "2026-02-01", body: "", uploaded_image_keys: keys }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:created)
      expect(json["entry"]).to include("image_processing" => true)
      expect(json["entry"]["image_url"]).to eq(Entry::UPLOADING_PLACEHOLDER_URL)
    end

    it "folds new photos into a collage with the day's existing photo" do
      existing = create(:entry, user: pro_user, date: Time.zone.local(2026, 2, 1, 12), body: "<p>Earlier</p>")
      give_photo(existing)
      post "/api/v1/entries", params: { date: "2026-02-01", body: "More", uploaded_image_keys: [photo_key(pro_user)] },
                              headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(json["merged"]).to be(true)
      expect(ImageCollageJob).to have_received(:perform_later).with(existing.id, urls: [kind_of(String)])
      expect(existing.reload.uploading_image?).to be(true)
    end

    describe "editing photos (PATCH)" do
      let(:entry) { create(:entry, user: pro_user, date: Time.zone.local(2026, 3, 1, 12), body: "<p>Day</p>") }

      it "adds a photo to an entry without one" do
        key = photo_key(pro_user)
        patch "/api/v1/entries/#{entry.id}", params: { uploaded_image_keys: [key] }, headers: auth(pro_user), as: :json
        expect(response).to have_http_status(:ok)
        expect(ProcessEntryImageJob).to have_received(:perform_later).with(entry.id, key)
        expect(json["entry"]["image_processing"]).to be(true)
        expect(entry.reload.body).to include("Day") # text untouched without a document
      end

      it "folds new photos into a collage with the entry's photo" do
        give_photo(entry)
        patch "/api/v1/entries/#{entry.id}", params: { uploaded_image_keys: [photo_key(pro_user)] }, headers: auth(pro_user), as: :json
        expect(response).to have_http_status(:ok)
        expect(ImageCollageJob).to have_received(:perform_later).with(entry.id, urls: [kind_of(String)])
      end

      it "removes the photo, or replaces it" do
        give_photo(entry)
        allow_any_instance_of(ImageUploader).to receive(:remove!)
        patch "/api/v1/entries/#{entry.id}", params: { remove_image: true }, headers: auth(pro_user), as: :json
        expect(response).to have_http_status(:ok)
        expect(entry.reload[:image]).to be_blank

        give_photo(entry)
        key = photo_key(pro_user)
        patch "/api/v1/entries/#{entry.id}", params: { remove_image: true, uploaded_image_keys: [key] }, headers: auth(pro_user), as: :json
        expect(ProcessEntryImageJob).to have_received(:perform_later).with(entry.id, key)
        expect(ImageCollageJob).not_to have_received(:perform_later)
      end

      it "saves an entry with its photo and no words, as a photo-only entry" do
        give_photo(entry)
        patch "/api/v1/entries/#{entry.id}", params: { document: [] }, headers: auth(pro_user), as: :json
        expect(response).to have_http_status(:ok)
        expect(entry.reload.body).to eq("<p></p>")
        expect(json["entry"]["document"]).to eq([])
        expect(json["entry"]["body_text"]).to eq("")
      end

      it "saves no words with a new photo, but not with the only photo removed" do
        key = photo_key(pro_user)
        patch "/api/v1/entries/#{entry.id}", params: { document: [], uploaded_image_keys: [key] }, headers: auth(pro_user), as: :json
        expect(response).to have_http_status(:ok)
        expect(entry.reload.body).to eq("<p></p>")

        other = create(:entry, user: pro_user, date: Time.zone.local(2026, 3, 2, 12), body: "<p>Words</p>")
        give_photo(other)
        patch "/api/v1/entries/#{other.id}", params: { document: [], remove_image: true }, headers: auth(pro_user), as: :json
        expect(response).to have_http_status(:unprocessable_content)
        expect(other.reload.body).to eq("<p>Words</p>")
      end

      it "merges a photo-only entry into another day without an empty rule" do
        give_photo(entry)
        entry.update_column(:body, "<p></p>")
        other = create(:entry, user: pro_user, date: Time.zone.local(2026, 3, 2, 12), body: "<p>Words</p>")
        patch "/api/v1/entries/#{entry.id}", params: { date: "2026-03-02", merge: true, document: [] }, headers: auth(pro_user), as: :json
        expect(response).to have_http_status(:ok)
        expect(other.reload.body).to eq("<p>Words</p>")
      end

      it "refuses more photos than a collage holds, and other people's uploads" do
        give_photo(entry)
        patch "/api/v1/entries/#{entry.id}", params: { uploaded_image_keys: Array.new(8) { photo_key(pro_user) } }, headers: auth(pro_user), as: :json
        expect(response).to have_http_status(:unprocessable_content)
        patch "/api/v1/entries/#{entry.id}", params: { uploaded_image_keys: [photo_key(free_user)] }, headers: auth(pro_user), as: :json
        expect(response).to have_http_status(:unprocessable_content)
        expect(ImageCollageJob).not_to have_received(:perform_later)
      end
    end

    it "merges photos into the day's entry, and refuses a merge with more than a collage holds" do
      moved = create(:entry, user: pro_user, date: Time.zone.local(2025, 3, 4), body: "<p>Moved</p>")
      taken = create(:entry, user: pro_user, date: Time.zone.local(2025, 3, 6), body: "<p>Taken</p>")
      give_photo(moved)
      give_photo(taken)
      # Its own photo and seven new ones fit an entry; with the other day's photo they don't.
      patch "/api/v1/entries/#{moved.id}", headers: auth(pro_user), as: :json,
                                           params: { date: "2025-03-06", merge: true, uploaded_image_keys: Array.new(7) { photo_key(pro_user) } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["message"]).to include("more than 8 photos")
      expect(Entry.exists?(moved.id)).to be(true)
      expect(taken.reload.body).to eq("<p>Taken</p>")
      expect(ImageCollageJob).not_to have_received(:perform_later)

      key = photo_key(pro_user)
      patch "/api/v1/entries/#{moved.id}", headers: auth(pro_user), as: :json,
                                           params: { date: "2025-03-06", merge: true, uploaded_image_keys: [key] }
      expect(response).to have_http_status(:ok)
      expect(Entry.exists?(moved.id)).to be(false)
      expect(json["entry"]["image_processing"]).to be(true)
      expect(ImageCollageJob).to have_received(:perform_later).with(taken.id, urls: [Mcp::PresignedImageUpload.public_url(key)], moved_photo: { date: moved.date.iso8601, image: moved[:image] })
    end

    it "refuses more photos than the collage can hold" do
      post "/api/v1/entries", params: { date: "2026-02-01", body: "x", uploaded_image_keys: Array.new(9) { photo_key(pro_user) } },
                              headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)

      existing = create(:entry, user: pro_user, date: Time.zone.local(2026, 2, 2, 12), body: "<p>Has photo</p>")
      give_photo(existing)
      post "/api/v1/entries", params: { date: "2026-02-02", body: "x", uploaded_image_keys: Array.new(8) { photo_key(pro_user) } },
                              headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["details"].first).to include("up to 7 more")
      expect(ImageCollageJob).not_to have_received(:perform_later)
    end

    it "rejects keys that belong to someone else" do
      post "/api/v1/entries", params: { date: "2026-02-01", body: "x", uploaded_image_keys: [photo_key(free_user)] },
                              headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(pro_user.entries.count).to eq(0)
    end
  end

  describe "excerpt" do
    it "is plain text without Markdown markers, with spaces between blocks" do
      entry = create(:entry, user: pro_user, body: "<p>Made it to <strong>Yosemite</strong> &amp; <em>back</em>.</p><ul><li>one</li><li>two</li></ul>")
      expect(Api::EntrySerializer.summary(entry)[:excerpt]).to eq("Made it to Yosemite & back. one two")
    end
  end

  describe "body_text" do
    it "shows one blank line between email paragraphs" do
      entry = create(:entry, user: pro_user, body: "<div>One.</div><div><br></div><div>Two.</div><div><br></div><div>Three.</div>")
      expect(Api::EntrySerializer.full(entry)[:body_text]).to eq("One.\n\nTwo.\n\nThree.")
    end

    it "keeps a list item's text beside its number, and a list inside it right under" do
      body = %(<ol><li><div style="color: red"><b>Outer</b></div><ol><li>Inner one</li><li>Inner two</li></ol></li><li><div>Next</div></li></ol>)
      entry = create(:entry, user: pro_user, body: body)
      full = Api::EntrySerializer.full(entry)
      expect(full[:document_simplified]).to be(true) # the style is left out of its document
      expect(full[:body_text]).to eq("1. **Outer**\n  1. Inner one\n  2. Inner two\n2. Next")
    end

    it "sends a list inside a list as an editable document" do
      entry = create(:entry, user: pro_user, body: "<ol><li><div><b>Outer</b></div><ol><li>Inner</li></ol></li></ol>")
      expect(Api::EntrySerializer.full(entry)[:document]).to eq([
        { "type" => "number", "runs" => [{ "bold" => true, "text" => "Outer" }] },
        { "type" => "number", "runs" => [{ "text" => "Inner" }], "level" => 1 }
      ])
    end
  end

  describe "GET /api/v1/reminders" do
    it "gives each coming day's entry to look back on: On This Day, or else a Rewind" do
      zone = Time.find_zone(pro_user.send_timezone)
      travel_to zone.local(2026, 6, 20, 12) do
        years_back = create(:entry, user: pro_user, date: Time.zone.local(2024, 6, 21), body: "<p>Two years back</p>")
        week_back = create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 13), body: "<p>A week back</p>")
        get "/api/v1/reminders", params: { days: 2 }, headers: auth(pro_user)
        expect(response).to have_http_status(:ok)
        expect(json["email_hour"]).to eq(pro_user.send_time.hour)
        today, tomorrow = json["days"]
        expect(today).to include("date" => "2026-06-20", "kind" => "rewind", "count" => 1)
        expect(today["entry"]).to include("id" => week_back.id, "excerpt" => "A week back")
        expect(tomorrow).to include("date" => "2026-06-21", "kind" => "on_this_day", "count" => 1)
        expect(tomorrow["entry"]).to include("id" => years_back.id, "date" => "2024-06-21")
      end
    end

    it "lists every On This Day entry for a day, newest year first, without the left-out ones" do
      zone = Time.find_zone(pro_user.send_timezone)
      travel_to zone.local(2026, 6, 20, 12) do
        four = create(:entry, user: pro_user, date: Time.zone.local(2022, 6, 20), body: "<p>Four years back</p>")
        two = create(:entry, user: pro_user, date: Time.zone.local(2024, 6, 20), body: "<p>Two years back</p>")
        create(:entry, user: pro_user, date: Time.zone.local(2023, 6, 20), body: "<p>The dentist</p>")
        week_back = create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 14), body: "<p>A week back</p>")
        pro_user.update!(past_filter: "dentist")
        get "/api/v1/reminders", params: { days: 2 }, headers: auth(pro_user)
        today, tomorrow = json["days"]
        expect(today).to include("kind" => "on_this_day", "count" => 2)
        expect(today["entries"].map { |entry| entry["id"] }).to eq([two.id, four.id])
        expect(today["entries"].first).to eq(today["entry"])
        expect(today["entries"].first.keys).to match_array(%w[id date excerpt image_url])
        # A Rewind is the one entry.
        expect(tomorrow).to include("kind" => "rewind")
        expect(tomorrow["entries"]).to eq([tomorrow["entry"]])
        expect(tomorrow["entry"]["id"]).to eq(week_back.id)
      end
    end

    it "follows the account's past entries: on or off, its left-out words, and over a year old" do
      zone = Time.find_zone(pro_user.send_timezone)
      travel_to zone.local(2026, 6, 20, 12) do
        old = create(:entry, user: pro_user, date: Time.zone.local(2024, 6, 20), body: "<p>The dentist again</p>")
        older = create(:entry, user: pro_user, date: Time.zone.local(2023, 6, 20), body: "<p>A walk</p>")
        recent = create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 13), body: "<p>A week back</p>")
        get "/api/v1/reminders", params: { days: 1 }, headers: auth(pro_user)
        expect(json["days"].first["entry"]["id"]).to eq(old.id)

        pro_user.update!(past_filter: "dentist, taxes")
        get "/api/v1/reminders", params: { days: 1 }, headers: auth(pro_user)
        expect(json["days"].first).to include("kind" => "on_this_day", "count" => 1)
        expect(json["days"].first["entry"]["id"]).to eq(older.id)

        pro_user.update!(past_filter: nil, way_back_past_entries: false)
        get "/api/v1/reminders", params: { days: 1 }, headers: auth(pro_user)
        expect(json["days"].first).to include("kind" => "rewind")
        expect(json["days"].first["entry"]["id"]).to eq(recent.id)

        pro_user.update!(send_past_entry: false)
        get "/api/v1/reminders", params: { days: 1 }, headers: auth(pro_user)
        expect(json["days"]).to eq([])
      end
    end

    it "keeps the email's switch to the email: with all=1 the days come whatever it says" do
      zone = Time.find_zone(pro_user.send_timezone)
      travel_to zone.local(2026, 6, 20, 12) do
        recent = create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 13), body: "<p>A week back</p>")
        get "/api/v1/reminders", params: { days: 1, all: 1 }, headers: auth(pro_user)
        expect(json["include_past_entries"]).to be(true)

        pro_user.update!(send_past_entry: false)
        get "/api/v1/reminders", params: { days: 1, all: 1 }, headers: auth(pro_user)
        expect(json["include_past_entries"]).to be(false)
        expect(json["days"].first["entry"]["id"]).to eq(recent.id)

        # The left-out words still hold for the app's push reminder and widget.
        pro_user.update!(past_filter: "week")
        get "/api/v1/reminders", params: { days: 1, all: 1 }, headers: auth(pro_user)
        expect(json["days"]).to eq([])
      end
    end

    it "leaves out days with nothing to look back on, and On This Day on a free plan" do
      zone = Time.find_zone(free_user.send_timezone)
      travel_to zone.local(2026, 6, 20, 12) do
        get "/api/v1/reminders", headers: auth(pro_user)
        expect(json["days"]).to eq([])
        create(:entry, user: free_user, date: Time.zone.local(2024, 6, 20), body: "<p>Old</p>")
        get "/api/v1/reminders", params: { days: 1 }, headers: auth(free_user)
        expect(json["days"].map { |day| day["kind"] }).to eq(["rewind"])
      end
    end
  end

  describe "GET /api/v1/stats" do
    it "is PRO" do
      get "/api/v1/stats", headers: auth(free_user)
      expect(response).to have_http_status(:forbidden)
    end

    it "lists a year's writing days and its hashtags" do
      create(:entry, user: pro_user, date: "2024-03-02", body: "<p>One #trail</p>")
      create(:entry, user: pro_user, date: "2024-11-30", body: "<p>Two #trail #home</p>")
      create(:entry, user: pro_user, date: "2025-01-01", body: "<p>Next year #later</p>")
      create(:entry, user: pro_user, date: "2023-12-31", body: "<p>The year before #earlier</p>")
      get "/api/v1/stats/days", params: { year: 2024 }, headers: auth(pro_user)
      expect(json).to eq("year" => 2024, "days" => %w[2024-03-02 2024-11-30],
                         "top_hashtags" => [{ "tag" => "trail", "count" => 2 }, { "tag" => "home", "count" => 1 }],
                         "photos" => {}, "total_words" => 5, "photo_entries" => 0)
      get "/api/v1/stats/days", headers: auth(free_user)
      expect(response).to have_http_status(:forbidden)
    end

    it "counts a year's words and its entries with a photo, not another year's" do
      create(:entry, user: pro_user, date: "2024-01-01", body: "<p>One two</p>").update_column(:image, "a.jpg")
      create(:entry, user: pro_user, date: "2024-12-31", body: "<p>Three</p>")
      create(:entry, user: pro_user, date: "2025-01-01", body: "<p>Not this one</p>").update_column(:image, "b.jpg")
      create(:entry, user: free_user, date: "2024-06-01", body: "<p>Someone else's</p>")
      get "/api/v1/stats/days", params: { year: 2024 }, headers: auth(pro_user)
      expect(json).to include("total_words" => 3, "photo_entries" => 1)
    end

    it "counts entries, words, streaks, writing days and hashtags for PRO accounts" do
      zone = Time.find_zone(pro_user.send_timezone)
      travel_to zone.local(2026, 6, 20, 12) do
        # One entry each for #outside and #Outside: the tie goes to the newer entry's spelling.
        create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 19), body: "<p>Rain &amp; tea #outside</p>")
        create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 20), body: "<p>Hiking with <b>Sam</b> #Outside</p>")
        create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 18), body: "<p>#books</p>")
        create(:entry, user: pro_user, date: Time.zone.local(2026, 1, 1), body: "<p>One</p><p>two three</p>")
        create(:entry, user: pro_user, date: Time.zone.local(2026, 1, 2), body: "<div><br></div>")
        create(:entry, user: pro_user, date: Time.zone.local(2026, 3, 5), body: "<p>Again</p>")
        create(:entry, user: free_user, date: Time.zone.local(2026, 6, 20), body: "<p>Not counted #secret</p>")

        get "/api/v1/today", headers: auth(pro_user)
        expect(json["entries_this_year"]).to eq(6)
        get "/api/v1/stats", headers: auth(pro_user)
      end

      expect(response).to have_http_status(:ok)
      expect(json).to include(
        "total_entries" => 6, "total_words" => 12, "current_streak" => 3, "longest_streak" => 3, "longest_streak_year" => 2026,
        "entries_this_year" => 6, "entries_by_year" => [{ "year" => 2026, "count" => 6 }],
        "first_entry_date" => "2026-01-01", "photo_entries" => 0
      )
      expect(json["writing_days"]).to eq(%w[2026-01-01 2026-01-02 2026-03-05 2026-06-18 2026-06-19 2026-06-20])
      expect(json["months"].size).to eq(12)
      expect(json["months"].last).to eq("year" => 2026, "month" => 6, "count" => 3)
      expect(json["months"].find { |m| m["month"] == 1 && m["year"] == 2026 }["count"]).to eq(2)
      expect(json["top_hashtags"]).to eq([{ "tag" => "Outside", "count" => 2 }, { "tag" => "books", "count" => 1 }])
    end

    it "lists every day with an entry for the app's questions: words, photo and hashtags, never text" do
      travel_to Time.find_zone(pro_user.send_timezone).local(2026, 6, 20, 12) do
        create(:entry, user: pro_user, date: Time.zone.local(2011, 6, 3), body: "<p>First one #Silas</p>")
        create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 19), body: "<p>Morning #silas #hike</p>")
        create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 20), body: "<p>Plain</p>")
        create(:entry, user: free_user, date: Time.zone.local(2026, 6, 20), body: "<p>Not counted #secret</p>")
        get "/api/v1/stats/entries", headers: auth(pro_user)
      end

      expect(response).to have_http_status(:ok)
      expect(json["today"]).to eq("2026-06-20")
      expect(json["days"]).to eq([
        { "date" => "2011-06-03", "words" => 3, "tags" => ["Silas"] },
        { "date" => "2026-06-19", "words" => 3, "tags" => %w[silas hike] },
        { "date" => "2026-06-20", "words" => 1 }
      ])
      expect(response.body).not_to include("Morning")

      get "/api/v1/stats/entries", headers: auth(free_user)
      expect(response).to have_http_status(:forbidden)
    end

    it "keeps a streak going while today is still unwritten" do
      travel_to Time.find_zone(pro_user.send_timezone).local(2026, 6, 20, 12) do
        create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 19), body: "<p>a</p>")
        create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 18), body: "<p>b</p>")
        get "/api/v1/stats", headers: auth(pro_user)
      end
      expect(json["current_streak"]).to eq(2)
    end
  end

  describe "GET /api/v1/hashtags" do
    it "lists the most recently used hashtags first with order=recent" do
      create(:entry, user: free_user, date: 3.days.ago, body: "<p>#Coffee and #books</p>")
      create(:entry, user: free_user, date: 1.day.ago, body: "<p>#hiking #coffee</p>")
      get "/api/v1/hashtags", params: { order: "recent" }, headers: auth(free_user)
      expect(json["hashtags"].map { |h| h["tag"] }).to eq(%w[hiking coffee books])
    end

    it "counts every hashtag, the one used last first, with order=last_used" do
      create(:entry, user: pro_user, date: 3.years.ago, body: "<p>#books and #coffee</p>")
      create(:entry, user: pro_user, date: 1.day.ago, body: "<p>#coffee</p>")
      get "/api/v1/hashtags", params: { order: "last_used" }, headers: auth(pro_user)
      expect(json["hashtags"]).to eq([{ "tag" => "coffee", "count" => 2 }, { "tag" => "books", "count" => 1 }])
    end

    it "is open to free accounts (on-device hashtag suggestions pick from them)" do
      create(:entry, user: free_user, body: "<p>#coffee</p>")
      get "/api/v1/hashtags", headers: auth(free_user)
      expect(response).to have_http_status(:ok)
      expect(json["hashtags"]).to eq([{ "tag" => "coffee", "count" => 1 }])
    end

    it "counts the past year's hashtags, most used first" do
      travel_to Time.find_zone(pro_user.send_timezone).local(2026, 6, 20, 12) do
        create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 1), body: "<p>#family dinner #Cooking</p>")
        create(:entry, user: pro_user, date: Time.zone.local(2026, 5, 1), body: "<p>#family</p>")
        create(:entry, user: pro_user, date: Time.zone.local(2024, 5, 1), body: "<p>#ancient</p>")
        get "/api/v1/hashtags", headers: auth(pro_user)
      end
      expect(json["hashtags"]).to eq([{ "tag" => "family", "count" => 2 }, { "tag" => "Cooking", "count" => 1 }])
    end

    it "can go further back, and limit how many" do
      travel_to Time.find_zone(pro_user.send_timezone).local(2026, 6, 20, 12) do
        create(:entry, user: pro_user, date: Time.zone.local(2026, 6, 1), body: "<p>#family #Cooking</p>")
        create(:entry, user: pro_user, date: Time.zone.local(2024, 5, 1), body: "<p>#ancient</p>")
        get "/api/v1/hashtags", params: { days: 3650, limit: 2 }, headers: auth(pro_user)
      end
      expect(json["hashtags"].map { |h| h["tag"] }).to eq(%w[ancient Cooking])
    end
  end

  describe "/api/v1/app_settings" do
    let(:template) do
      [{ "text" => "One Win", "bold" => true }, { "text" => "\n\n" }, { "text" => "One Bit of Gratitude", "bold" => true, "italic" => false }]
    end

    it "is empty until something's set" do
      get "/api/v1/app_settings", headers: auth(free_user)
      expect(response).to have_http_status(:ok)
      expect(json).to eq("entry_template" => nil, "entry_template_auto" => nil, "entry_templates" => nil,
                         "reminder_template_id" => nil, "widget_content" => nil)
    end

    it "keeps the template for the next sign-in" do
      patch "/api/v1/app_settings", params: { entry_template: template, entry_template_auto: true }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(json["entry_template"]).to eq([{ "text" => "One Win", "bold" => true }, { "text" => "\n\n" },
                                            { "text" => "One Bit of Gratitude", "bold" => true }])
      expect(json["entry_template_auto"]).to be(true)

      get "/api/v1/app_settings", headers: auth(free_user)
      expect(json["entry_template"].first).to eq("text" => "One Win", "bold" => true)
    end

    it "changes only what's sent" do
      patch "/api/v1/app_settings", params: { entry_template: template }, headers: auth(pro_user), as: :json
      patch "/api/v1/app_settings", params: { widget_content: "memoryEntry" }, headers: auth(pro_user), as: :json
      expect(json["widget_content"]).to eq("memoryEntry")
      expect(json["entry_template"].size).to eq(3)
      expect(json["entry_template_auto"]).to be_nil
    end

    # The iOS encoder used to send unset optionals as null. Null is not a clear and not a widget choice.
    it "ignores nulls so one changed setting does not wipe or reject the others" do
      patch "/api/v1/app_settings", params: { entry_template: template, entry_template_auto: true },
                                    headers: auth(pro_user), as: :json
      patch "/api/v1/app_settings",
            params: { entry_template: nil, entry_template_auto: nil, widget_content: "memoryEntry" },
            headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(json["widget_content"]).to eq("memoryEntry")
      expect(json["entry_template"].size).to eq(3)
      expect(json["entry_template_auto"]).to be(true)

      patch "/api/v1/app_settings",
            params: { entry_template: template, entry_template_auto: nil, widget_content: nil },
            headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(json["entry_template"].size).to eq(3)
      expect(json["entry_template_auto"]).to be(true)
      expect(json["widget_content"]).to eq("memoryEntry")
    end

    it "keeps an emptied template as empty, not as never set" do
      patch "/api/v1/app_settings", params: { entry_template: template }, headers: auth(pro_user), as: :json
      patch "/api/v1/app_settings", params: { entry_template: [] }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(json["entry_template"]).to eq([])
    end

    it "refuses what isn't a template or a widget choice" do
      patch "/api/v1/app_settings", params: { widget_content: "everything" }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      patch "/api/v1/app_settings", params: { entry_template: [{ "bold" => true }] }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      patch "/api/v1/app_settings", params: { entry_template: [{ "text" => "x" * 10_001 }] }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(pro_user.reload.app_settings).to be_nil
    end

    describe "several templates" do
      let(:quad) { [{ "text" => "Body", "bold" => true }, { "text" => "\n\n" }] }
      let(:list) do
        [{ "id" => "a1", "name" => "One-One-One", "runs" => template, "library" => "one-one-one" },
         { "id" => "b2", "name" => "  Quad\nCheck ", "runs" => quad }]
      end

      it "shows a single template from an older build as a one-item list" do
        patch "/api/v1/app_settings", params: { entry_template: template }, headers: auth(pro_user), as: :json
        expect(json["entry_templates"]).to eq([{ "id" => "template", "name" => "My Template", "runs" => json["entry_template"], "library" => nil }])
      end

      it "keeps the list, and the first one where older builds look" do
        patch "/api/v1/app_settings", params: { entry_templates: list }, headers: auth(pro_user), as: :json
        expect(response).to have_http_status(:ok)
        expect(json["entry_templates"].map { |t| t["name"] }).to eq(["One-One-One", "Quad Check"])
        expect(json["entry_templates"].first["library"]).to eq("one-one-one")
        expect(json["entry_template"]).to eq(json["entry_templates"].first["runs"])
      end

      it "lets an older build change the first template without losing the rest" do
        patch "/api/v1/app_settings", params: { entry_templates: list }, headers: auth(pro_user), as: :json
        patch "/api/v1/app_settings", params: { entry_template: quad }, headers: auth(pro_user), as: :json
        expect(json["entry_templates"].map { |t| t["id"] }).to eq(%w[a1 b2])
        expect(json["entry_templates"].first["runs"]).to eq(quad)
        # Emptied (twice, as a retried save would): the first is kept with no words, the rest untouched.
        2.times { patch "/api/v1/app_settings", params: { entry_template: [] }, headers: auth(pro_user), as: :json }
        expect(json["entry_templates"].map { |t| [t["id"], t["runs"]] }).to eq([["a1", []], ["b2", quad]])
        expect(json["entry_template"]).to eq([])
      end

      it "refuses an older build's change that takes the list past the total" do
        big = Array.new(6) { |i| { "id" => "t#{i}", "name" => "T", "runs" => [{ "text" => "y" * 8_300 }] } }
        patch "/api/v1/app_settings", params: { entry_templates: big }, headers: auth(pro_user), as: :json
        patch "/api/v1/app_settings", params: { entry_template: [{ "text" => "z" * 8_600 }] }, headers: auth(pro_user), as: :json
        expect(response).to have_http_status(:unprocessable_content)
        expect(EntryTemplates.list(pro_user.reload.app_settings_hash).first["runs"]).to eq([{ "text" => "y" * 8_300 }])
      end

      it "keeps the reminder email's template only while it exists" do
        patch "/api/v1/app_settings", params: { entry_templates: list, reminder_template_id: "b2" }, headers: auth(pro_user), as: :json
        expect(json["reminder_template_id"]).to eq("b2")
        expect(EntryTemplates.reminder_template(pro_user.reload)["name"]).to eq("Quad Check")
        patch "/api/v1/app_settings", params: { entry_templates: list.first(1) }, headers: auth(pro_user), as: :json
        expect(json["reminder_template_id"]).to be_nil
        patch "/api/v1/app_settings", params: { reminder_template_id: "nope" }, headers: auth(pro_user), as: :json
        expect(response).to have_http_status(:unprocessable_content)
        patch "/api/v1/app_settings", params: { reminder_template_id: "a1" }, headers: auth(pro_user), as: :json
        patch "/api/v1/app_settings", params: { reminder_template_id: "" }, headers: auth(pro_user), as: :json
        expect(json["reminder_template_id"]).to be_nil
      end

      it "refuses lists that aren't templates" do
        too_many = Array.new(31) { |i| { "id" => "t#{i}", "name" => "T", "runs" => quad } }
        too_long = Array.new(6) { |i| { "id" => "t#{i}", "name" => "T", "runs" => [{ "text" => "x" * 9_000 }] } }
        [too_many, too_long, [list[0], list[0]], [{ "id" => "bad id!", "name" => "x", "runs" => quad }], [{ "id" => "ok", "runs" => [{ "bold" => true }] }]].each do |bad|
          patch "/api/v1/app_settings", params: { entry_templates: bad }, headers: auth(pro_user), as: :json
          expect(response).to have_http_status(:unprocessable_content)
        end
      end
    end

    it "lists the template library" do
      get "/api/v1/entry_template_library", headers: auth(free_user)
      expect(response).to have_http_status(:ok)
      one = json["templates"].find { |t| t["key"] == "one-one-one" }
      expect(one).to include("name" => "One-One-One", "credit" => "Sahil Bloom")
      expect(one["runs"].first).to eq("text" => "One win", "bold" => true)
      expect(one["runs"].map { |r| r["text"] }.join).to eq("One win\n\n\nOne point of tension\n\n\nOne thing I'm grateful for\n\n\n")
    end
  end

  describe "/api/v1/email_schedule" do
    it "keeps the days when the email is turned off, to turn it back on with" do
      pro_user.update!(frequency: %w[Mon Wed])
      patch "/api/v1/email_schedule", params: { days: [] }, headers: auth(pro_user), as: :json
      expect(json).to include("days" => [], "previous_days" => %w[Mon Wed])
      expect(pro_user.reload.frequency).to eq([])
      patch "/api/v1/email_schedule", params: { days: %w[Mon Wed] }, headers: auth(pro_user), as: :json
      expect(json["days"]).to eq(%w[Mon Wed])
    end

    it "shows the schedule with time zones" do
      get "/api/v1/email_schedule", headers: auth(free_user)
      expect(response).to have_http_status(:ok)
      expect(json).to include("days" => ["Sun"], "can_choose_days" => false, "timezone" => free_user.send_timezone)
      expect(json["hour"]).to eq(free_user.send_time.hour)
      expect(json["time_zones"]).to include(include("name" => "Pacific Time (US & Canada)", "iana" => "America/Los_Angeles"))
    end

    it "lets PRO choose days, hour and time zone" do
      patch "/api/v1/email_schedule", params: { days: %w[Fri Mon Wed], hour: 7, timezone: "Pacific Time (US & Canada)" },
                                      headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(json).to include("days" => %w[Mon Wed Fri], "hour" => 7, "timezone" => "Pacific Time (US & Canada)")
      pro_user.reload
      expect(pro_user.frequency).to eq(%w[Mon Wed Fri])
      expect(pro_user.send_time.hour).to eq(7)
    end

    it "keeps free accounts to Sunday, but lets them set the time, zone, or turn it off" do
      patch "/api/v1/email_schedule", params: { days: %w[Sun Mon] }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:forbidden)

      patch "/api/v1/email_schedule", params: { hour: 6, timezone: "Eastern Time (US & Canada)" }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(json).to include("hour" => 6, "timezone" => "Eastern Time (US & Canada)", "days" => ["Sun"])

      patch "/api/v1/email_schedule", params: { days: [] }, headers: auth(free_user), as: :json
      expect(json["days"]).to eq([])
    end

    it "rejects nonsense" do
      patch "/api/v1/email_schedule", params: { hour: 24 }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      patch "/api/v1/email_schedule", params: { timezone: "Mars/Olympus" }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      patch "/api/v1/email_schedule", params: { days: ["Funday"] }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "sets which past entries the email includes" do
      create(:entry, user: pro_user, date: 2.years.ago, body: "<p>A doctor visit</p>")
      create(:entry, user: pro_user, date: 3.days.ago, body: "<p>Hiking</p>")
      get "/api/v1/email_schedule", headers: auth(pro_user)
      expect(json).to include("include_past_entries" => true, "past_filter" => "", "filtered_count" => 0,
                              "include_old_entries" => true, "has_old_entries" => true)

      patch "/api/v1/email_schedule", params: { include_past_entries: false, past_filter: " doctor ,, work ", include_old_entries: false },
                                      headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(json).to include("include_past_entries" => false, "past_filter" => "doctor, work", "filtered_count" => 1, "include_old_entries" => false)
      expect(pro_user.reload).to have_attributes(send_past_entry: false, past_filter: "doctor, work", way_back_past_entries: false)

      patch "/api/v1/email_schedule", params: { past_filter: "" }, headers: auth(pro_user), as: :json
      expect(pro_user.reload.past_filter).to be_nil
    end

    it "lets free accounts include past entries, but not filter them" do
      patch "/api/v1/email_schedule", params: { include_past_entries: false }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:ok)
      expect(json["include_past_entries"]).to be(false)

      patch "/api/v1/email_schedule", params: { past_filter: "work" }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:forbidden)
      patch "/api/v1/email_schedule", params: { include_old_entries: false }, headers: auth(free_user), as: :json
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "/api/v1/dated_hashtags" do
    it "lists, adds, changes and removes dated hashtags, suggesting tags without a date" do
      create(:entry, user: pro_user, date: 2.days.ago, body: "<p>Park with #Leo and #Biscuit</p>")
      pro_user.original_hashtags.create!(tag: "Biscuit", date: Date.new(2023, 5, 1))

      get "/api/v1/dated_hashtags", headers: auth(pro_user)
      expect(response).to have_http_status(:ok)
      expect(json["hashtags"]).to contain_exactly(include("tag" => "Biscuit", "date" => "2023-05-01"))
      expect(json["suggestions"]).to eq(["Leo"])

      post "/api/v1/dated_hashtags", params: { tag: "#Leo", date: "2019-02-03" }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:created)
      expect(json).to include("tag" => "Leo", "date" => "2019-02-03")
      id = json["id"]

      patch "/api/v1/dated_hashtags/#{id}", params: { date: "2019-02-04" }, headers: auth(pro_user), as: :json
      expect(json["date"]).to eq("2019-02-04")

      post "/api/v1/dated_hashtags", params: { tag: "leo", date: "2020-01-01" }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content) # already dated
      post "/api/v1/dated_hashtags", params: { tag: "two words", date: "2020-01-01" }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      post "/api/v1/dated_hashtags", params: { tag: "Max", date: "soon" }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)

      delete "/api/v1/dated_hashtags/#{id}", headers: auth(pro_user)
      expect(response).to have_http_status(:no_content)
      expect(pro_user.original_hashtags.pluck(:tag)).to eq(["Biscuit"])
    end

    it "keeps each account's hashtags to itself, and is PRO" do
      theirs = free_user.original_hashtags.create!(tag: "Secret", date: Date.new(2020, 1, 1))
      delete "/api/v1/dated_hashtags/#{theirs.id}", headers: auth(pro_user)
      expect(response).to have_http_status(:not_found)

      get "/api/v1/dated_hashtags", headers: auth(free_user)
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "GET /api/v1/search" do
    before do
      create(:entry, user: pro_user, body: "<p>Went hiking today</p>")
      create(:entry, user: pro_user, date: 1.day.ago, body: "<p>Rainy</p>")
    end

    it "requires PRO" do
      get "/api/v1/search", params: { q: "hiking" }, headers: auth(free_user)
      expect(response).to have_http_status(:forbidden)
    end

    it "returns matches" do
      get "/api/v1/search", params: { q: "hiking" }, headers: auth(pro_user)
      expect(json["total_count"]).to eq(1)
      expect(json["entries"].first["excerpt"]).to include("hiking")
    end

    it "matches every all[] term, each in the usual syntax" do
      create(:entry, user: pro_user, date: 2.days.ago, body: "<p>Sophie and I landed in Hawaii</p>")
      create(:entry, user: pro_user, date: 3.days.ago, body: "<p>Sophie came over</p>")
      create(:entry, user: pro_user, date: 4.days.ago, body: "<p>Sophie at the beach</p>")

      get "/api/v1/search", params: { all: %w[sophie hawaii] }, headers: auth(pro_user)
      expect(json["total_count"]).to eq(1)

      get "/api/v1/search", params: { all: ["sophie", "hawaii OR beach"] }, headers: auth(pro_user)
      expect(json["total_count"]).to eq(2)

      get "/api/v1/search", params: { q: "came", all: ["sophie"] }, headers: auth(pro_user)
      expect(json["total_count"]).to eq(1)
    end

    it "narrows by date, and lists a date range with no words" do
      create(:entry, user: pro_user, date: Date.new(2024, 3, 10), body: "<p>Spring hike</p>")
      create(:entry, user: pro_user, date: Date.new(2024, 7, 4), body: "<p>Summer hike</p>")

      get "/api/v1/search", params: { q: "hike", from: "2024-03-01", to: "2024-05-31" }, headers: auth(pro_user)
      expect(json["entries"].map { |entry| entry["excerpt"] }).to eq(["Spring hike"])

      get "/api/v1/search", params: { from: "2024-07-04", to: "2024-07-04" }, headers: auth(pro_user)
      expect(json["total_count"]).to eq(1)
    end

    it "rejects a bad date" do
      get "/api/v1/search", params: { q: "hike", from: "spring" }, headers: auth(pro_user)
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe "OAuth for the iOS app" do
    let(:code_verifier) { SecureRandom.urlsafe_base64(48) }
    let(:code_challenge) { Base64.urlsafe_encode64(Digest::SHA256.digest(code_verifier), padding: false) }

    it "no longer signs in on the web" do
      sign_in free_user
      get oauth_authorization_path(
        response_type: "code", client_id: mobile_app.uid, redirect_uri: MobileApp::REDIRECT_URI,
        scope: MobileApp::SCOPE, state: "xyz", code_challenge: code_challenge, code_challenge_method: "S256"
      )
      expect(response).to have_http_status(:bad_request)
      expect(response.location).to be_nil
    end

    it "refuses to exchange a code for the app, even one issued before the change" do
      grant = Doorkeeper::AccessGrant.create!(
        application: mobile_app, resource_owner_id: free_user.id, redirect_uri: MobileApp::REDIRECT_URI,
        scopes: MobileApp::SCOPE, expires_in: 10.minutes, code_challenge: code_challenge, code_challenge_method: "S256"
      )
      post oauth_token_path, params: {
        grant_type: "authorization_code", code: grant.plaintext_token, client_id: mobile_app.uid,
        redirect_uri: MobileApp::REDIRECT_URI, code_verifier: code_verifier
      }
      expect(response).to have_http_status(:bad_request)
      expect(json["error"]).to eq("unauthorized_client")
      expect(Doorkeeper::AccessToken.where(application: mobile_app).count).to eq(0)
    end

    it "refuses the app's code even when the client authenticates with HTTP Basic" do
      grant = Doorkeeper::AccessGrant.create!(
        application: mobile_app, resource_owner_id: free_user.id, redirect_uri: MobileApp::REDIRECT_URI,
        scopes: MobileApp::SCOPE, expires_in: 10.minutes, code_challenge: code_challenge, code_challenge_method: "S256"
      )
      post oauth_token_path,
           params: { grant_type: "authorization_code", code: grant.plaintext_token, redirect_uri: MobileApp::REDIRECT_URI,
                     code_verifier: code_verifier },
           headers: { "Authorization" => "Basic #{Base64.strict_encode64("#{mobile_app.uid}:")}" }
      expect(response).to have_http_status(:bad_request)
      expect(json["error"]).to eq("unauthorized_client")
    end

    it "still renews the app's token with its refresh token" do
      token = MobileApp.issue_token!(free_user)
      post oauth_token_path, params: {
        grant_type: "refresh_token", refresh_token: token.plaintext_refresh_token, client_id: mobile_app.uid
      }
      expect(response).to have_http_status(:ok)
      expect(json["scope"]).to eq(MobileApp::SCOPE)
    end

    it "does not let MCP clients register the app's redirect scheme for a different scope" do
      app = Doorkeeper::Application.new(name: "Sneaky", redirect_uri: MobileApp::REDIRECT_URI, confidential: false, scopes: "mcp:access")
      expect(app).to be_valid # scheme is allowed, but the token would still only carry mcp:access
      expect(MobileApp.client?(app)).to be(false)
    end
  end

  describe "token revocation" do
    let(:mcp_app) { Doorkeeper::Application.create!(name: "Claude", redirect_uri: "https://claude.ai/callback", confidential: false, scopes: "mcp:access") }

    it "keeps the app signed in when PRO lapses but revokes MCP" do
      app_token = Doorkeeper::AccessToken.create!(application: mobile_app, resource_owner_id: pro_user.id, scopes: MobileApp::SCOPE)
      mcp_token = Doorkeeper::AccessToken.create!(application: mcp_app, resource_owner_id: pro_user.id, scopes: "mcp:access")

      pro_user.update!(plan: "Free")

      expect(app_token.reload.revoked_at).to be_nil
      expect(mcp_token.reload.revoked_at).to be_present
    end

    it "signs the app out when the password changes" do
      app_token = Doorkeeper::AccessToken.create!(application: mobile_app, resource_owner_id: free_user.id, scopes: MobileApp::SCOPE)
      free_user.update!(password: "a-brand-new-password-123")
      expect(app_token.reload.revoked_at).to be_present
    end
  end
end
