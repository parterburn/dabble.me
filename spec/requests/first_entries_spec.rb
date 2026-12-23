# frozen_string_literal: true

require "rails_helper"

# The entry written on the first page after sign-up (FirstEntriesController).
RSpec.describe "First entry", type: :request do
  let(:user) { FactoryBot.create(:user, plan: ProTrial::PLAN, pro_trial_ends_at: 14.days.from_now, frequency: User::EMAIL_DAYS) }
  let(:today) { Time.current.in_time_zone(user.send_timezone).to_date }

  def save(body, date: today.iso8601)
    post first_entry_path, params: { body: body, date: date }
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

  it "takes a first entry from a Free account, and only the first" do
    user.update!(plan: "Free")
    sign_in user
    save("My first")
    expect(user.entries.count).to eq 1

    expect { save("My second") }.not_to(change { user.entries.sole.reload.body })
    expect(response).to redirect_to(today_path)
  end
end
