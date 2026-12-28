# frozen_string_literal: true

require "rails_helper"

RSpec.describe SendPushRemindersWorker do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { FactoryBot.create(:user, send_timezone: "Mountain Time (US & Canada)") }
  let!(:reminder) { reminder_for(user) }
  let(:eight_pm) { ActiveSupport::TimeZone["Mountain Time (US & Canada)"].local(2026, 12, 28, 20, 0, 5) }

  before { with_vapid_keys }

  def reminder_for(user, **details)
    session = user.user_sessions.create!(kind: "web", last_active_at: Time.current)
    PushReminder.turn_on(session, push_details(**details)).tap { |saved| expect(saved).to be_persisted }
  end

  def run_at(time)
    travel_to(time) { described_class.new.perform }
  end

  it "sends at the chosen hour in the account's time zone, once a day" do
    push = stub_request(:post, reminder.endpoint).to_return(status: 201)

    expect(run_at(eight_pm - 1.hour)).to eq 0
    expect(run_at(eight_pm)).to eq 1
    expect(run_at(eight_pm + 10.minutes)).to eq 0
    expect(run_at(eight_pm + 1.day)).to eq 1
    expect(push).to have_been_requested.twice
  end

  it "skips a day that's already written" do
    user.entries.create!(date: Date.new(2026, 12, 28), body: "Written")
    expect(run_at(eight_pm)).to eq 0

    stub_request(:post, reminder.endpoint).to_return(status: 201)
    expect(run_at(eight_pm + 1.day)).to eq 1
  end

  it "forgets a phone that no longer takes them, and still sends the others" do
    other = reminder_for(FactoryBot.create(:user, send_timezone: user.send_timezone), path: "two")
    stub_request(:post, reminder.endpoint).to_return(status: 410)
    stub_request(:post, other.endpoint).to_return(status: 201)

    expect(run_at(eight_pm)).to eq 1
    expect(PushReminder.all).to eq [other]
  end

  it "keeps going, and keeps the reminder, when the push service fails" do
    other = reminder_for(FactoryBot.create(:user, send_timezone: user.send_timezone), path: "two")
    stub_request(:post, reminder.endpoint).to_timeout
    stub_request(:post, other.endpoint).to_return(status: 201)

    expect(run_at(eight_pm)).to eq 1
    expect(PushReminder.count).to eq 2
  end

  it "sends nothing without keys, once Dabble Me has closed, or to an account being deleted" do
    user.update_columns(deleted_at: Time.current)
    expect(run_at(eight_pm)).to eq 0
    user.update_columns(deleted_at: nil)

    SiteClosure.announce(closes_on: SiteClosure.today, announced_by: nil).update_columns(closes_on: Date.new(2026, 12, 1))
    expect(run_at(eight_pm)).to be_nil
    SiteClosure.reopen!

    stub_const("ENV", ENV.to_h.except("VAPID_PRIVATE_KEY"))
    expect(run_at(eight_pm)).to be_nil
  end

  it "says the day's prompt and opens the day's entry with it" do
    day = Date.new(2026, 12, 28)
    expect(reminder.message(day)).to include(title: "How was your day?", url: "/entries/new?day=2026-12-28")

    prompt = Inspiration.create!(category: "Question", body: "What&#39;s <b>new</b> &amp; good?")
    expect(reminder.message(day)).to eq(title: "Today's prompt", body: "What's new & good?",
                                        url: "/entries/new?answer=1&day=2026-12-28&prompt=#{prompt.id}")
  end
end
