# frozen_string_literal: true

require "rails_helper"

# Today's entry as plain text (TodayEntriesController): the first page after sign-up, and Write on
# a Free account.
RSpec.describe "Today's entry", type: :request do
  let(:user) { FactoryBot.create(:user, plan: ProTrial::PLAN, pro_trial_ends_at: 14.days.from_now, frequency: User::EMAIL_DAYS) }
  let(:today) { Time.current.in_time_zone(user.send_timezone).to_date }

  def save(body, date: today.iso8601)
    post today_entry_path, params: { body: body, date: date }
  end

  it "needs a sign-in" do
    expect { save("Hello") }.not_to change(Entry, :count)
    expect(response).to redirect_to(new_user_session_path)
  end

  it "saves plain text as an entry for today, then shows it" do
    sign_in user
    save("Good day.\n\nI <3 coffee <script>alert(1)</script>")

    entry = user.entries.sole
    expect(entry.date.to_date).to eq today
    expect(entry.body).to include("<p>Good day.</p>", "I &lt;3 coffee")
    expect(entry.body).not_to include("<script>")
    expect(response).to redirect_to(day_entry_path(year: today.year, month: today.month, day: today.day))
    expect(flash[:notice]).to include("Your first entry is saved", "just reply")
  end

  it "doesn't promise an email to someone who gets none" do
    user.update!(frequency: [])
    sign_in user
    save("Hello")
    expect(flash[:notice]).to eq "Your first entry is saved."
  end

  it "uses the writer's own day when it's next to ours, and ours when it's not a likely date" do
    sign_in user
    save("Already tomorrow here", date: (today + 1).iso8601)
    expect(user.entries.sole.date.to_date).to eq(today + 1)

    ["1999-01-01", "nonsense", nil].each do |date|
      Entry.where(user: user).destroy_all
      save("Hello", date: date)
      expect(Entry.where(user: user).sole.date.to_date).to eq today
    end
  end

  it "saves nothing when there are no words" do
    sign_in user
    expect { save(" \n ") }.not_to change(Entry, :count)
    expect(response).to redirect_to(today_path)
    expect(flash[:alert]).to include("Write a few words")
  end

  it "adds to today's entry when their emailed one got there first" do
    FactoryBot.create(:entry, user: user, body: "<p>By email</p>", date: today)
    sign_in user
    save("And on the web")
    expect(user.entries.sole.body).to include("By email", "And on the web")
    expect(flash[:notice]).to eq "Entry saved."
  end

  context "with a Free account" do
    let(:question) { Inspiration.create!(category: "Question", body: "What surprised you today?") }

    before do
      user.update!(plan: "Free")
      sign_in user
    end

    def page
      Nokogiri::HTML(response.body)
    end

    it "saves today's entry from the Write page, whether or not it's the first" do
      FactoryBot.create(:entry, user: user, date: today - 7)
      get new_entry_path
      date = page.at_css("form[action='#{today_entry_path}'] input[name='date']")["value"]
      expect(date).to eq today.iso8601

      save("It snowed.\n\n<b>Everyone</b> was out shoveling. #snow", date: date)

      entry = user.existing_entry(today)
      expect(entry.body).to include("<p>It snowed.</p>", "&lt;b&gt;Everyone&lt;/b&gt;")
      expect(entry.hashtags).to eq ["snow"]
      expect(flash[:notice]).to eq "Entry saved."
    end

    it "offers no photos, formatting or other days, and says PRO has them" do
      get new_entry_path(day: (today - 3).iso8601)

      expect(page.css("input[type=file], .summernote, .pickadate")).to be_empty
      expect(page.at_css("input[name='date']")["value"]).to eq today.iso8601
      expect(page.at_css("#today-entry").text).to include("PRO adds photos, formatting and other days here")
    end

    it "says so when there's an entry already, and adds to the end of it" do
      get new_entry_path
      expect(response.body).not_to include("already written today")

      save("Morning")
      get new_entry_path
      expect(response.body).to include("already written today")

      save("Evening")
      expect(user.entries.sole.body).to match(/Morning.*<hr>.*Evening/m)
    end

    it "keeps an entry on the day it was started, past midnight, and puts older pages on today" do
      save("Started before midnight", date: (today - 1).iso8601)
      expect(user.entries.sole.date.to_date).to eq(today - 1)

      save("A tab left open all week", date: (today - 6).iso8601)
      expect(user.existing_entry(today).body).to include("A tab left open all week")
    end

    it "saves the prompt that was showing, and only a real one" do
      get new_entry_path
      expect(response.body).not_to include("today-entry-bulb") # no prompts yet

      question
      get new_entry_path
      expect(page.at_css("[data-prompt='#{question.id}']").text).to eq "What surprised you today?"

      post today_entry_path, params: { body: "A fox", date: today.iso8601, inspiration_id: question.id }
      expect(user.entries.sole.inspiration).to eq question

      user.entries.destroy_all
      post today_entry_path, params: { body: "A fox", date: today.iso8601, inspiration_id: "0" }
      expect(Entry.where(user: user).sole.inspiration).to be_nil
    end

    it "offers their templates as plain text" do
      settings = EntryTemplates.store({}, [{ "id" => "a", "name" => "Three things", "runs" => [{ "text" => "One\n", "bold" => true }, { "text" => "Two" }], "library" => nil }])
      user.update!(app_settings: settings.to_json)

      get new_entry_path
      option = page.css("#today-entry-template option").last
      expect(option.text).to eq "Three things"
      expect(option["value"]).to eq "One\nTwo"
    end

    it "goes back to the Write page when there are no words" do
      post today_entry_path, params: { body: " ", date: today.iso8601 }, headers: { "HTTP_REFERER" => new_entry_url }
      expect(response).to redirect_to(new_entry_url)
      expect(flash[:alert]).to include("Write a few words")
    end
  end
end
