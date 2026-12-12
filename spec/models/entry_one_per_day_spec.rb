# frozen_string_literal: true

require "rails_helper"

RSpec.describe Entry, "one entry per day" do
  let(:user) { create(:user) }
  let!(:entry) { create(:entry, user: user, date: Time.utc(2026, 4, 21), body: "<p>First</p>") }

  it "refuses a second entry on a day that has one, at any time of the day" do
    second = build(:entry, user: user, date: Time.utc(2026, 4, 21, 18, 30), body: "<p>Second</p>")
    expect(second).not_to be_valid
    expect(second.errors[:date].first).to include("already has an entry")
  end

  it "lets another account write that day, and this one write the next" do
    expect(build(:entry, user: create(:user), date: Time.utc(2026, 4, 21))).to be_valid
    expect(build(:entry, user: user, date: Time.utc(2026, 4, 22))).to be_valid
  end

  it "refuses moving an entry onto a day that has one" do
    other = create(:entry, user: user, date: Time.utc(2026, 4, 23), body: "<p>Other</p>")
    expect(other.update(date: Time.utc(2026, 4, 21))).to be(false)
  end

  it "is held by the database too, when two saves race past the check" do
    second = build(:entry, user: user, date: Time.utc(2026, 4, 21, 6), body: "<p>Second</p>")
    expect { second.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "refuses a date before 1900 (a mistyped year)" do
    entry = build(:entry, user: user, date: Date.new(24, 7, 21))
    expect(entry).not_to be_valid
    expect(entry.errors[:date]).to include("must be in 1900 or later")
    expect(build(:entry, user: user, date: Date.new(1900, 1, 1))).to be_valid
  end
end

RSpec.describe User, "#add_entry_to_day" do
  let(:user) { create(:user) }

  it "starts the day's entry, then adds to it" do
    first = user.add_entry_to_day("2026-04-21", "<p>One</p>", inspiration_id: nil)
    expect(first).to be_persisted
    expect { user.add_entry_to_day(Time.utc(2026, 4, 21, 15), "<p>Two</p>") }.not_to(change { user.entries.count })
    expect(first.reload.body).to eq("<p>One</p><hr><p>Two</p>")
  end
end
