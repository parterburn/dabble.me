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

  it "still saves an old second entry on its own day" do
    old = build(:entry, user: user, date: Time.utc(2026, 4, 21, 6), body: "<p>Old</p>")
    old.save!(validate: false)
    expect(old.update(body: "<p>Edited</p>")).to be(true)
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

RSpec.describe DuplicateDayMerger do
  let(:user) { create(:user) }

  def old_entry(date, body)
    build(:entry, user: user, date: date, body: body).tap { |entry| entry.save!(validate: false) }
  end

  before do
    @first = old_entry(Time.utc(2026, 4, 21), "<p>Morning</p>")
    @second = old_entry(Time.utc(2026, 4, 21, 6), "<p>Evening</p>")
    create(:entry, user: user, date: Time.utc(2026, 4, 22), body: "<p>Alone</p>")
  end

  it "counts the days with more than one entry" do
    expect(described_class.new.report).to eq(users: 1, days: 1, extra_entries: 1)
    expect(described_class.new.days).to eq([[user.id, Date.new(2026, 4, 21), 2]])
  end

  it "changes nothing without apply" do
    results = described_class.new.merge!(apply: false)
    expect(results.map(&:status)).to eq(["would merge"])
    expect(user.entries.count).to eq(3)
  end

  it "merges a day's text into its earliest entry, earliest written first" do
    results = described_class.new(user_ids: [user.id]).merge!(apply: true)
    expect(results.map(&:status)).to eq(["merged"])
    expect(Entry.exists?(@second.id)).to be(false)
    expect(@first.reload.body).to eq("<p>Morning</p><hr><p>Evening</p>")
    expect(described_class.new.report[:days]).to eq(0)
  end

  it "keeps the entry with the photo, with every entry's text in it" do
    @second.update_columns(image: "lake.jpg")
    described_class.new.merge!(apply: true)
    expect(Entry.exists?(@first.id)).to be(false)
    expect(@second.reload.body).to eq("<p>Morning</p><hr><p>Evening</p>")
    expect(@second[:image]).to eq("lake.jpg")
  end

  it "leaves a day with two photos for a person, and changes nothing" do
    @first.update_columns(image: "a.jpg")
    @second.update_columns(image: "b.jpg")
    results = described_class.new.merge!(apply: true)
    expect(results.map(&:status)).to eq(["skipped"])
    expect(user.entries.count).to eq(3)
  end

  it "keeps the same words once, as when an import ran twice" do
    old_entry(Time.utc(2026, 4, 21, 12), "<p>Morning</p>")
    expect(described_class.new.merge!(apply: false).first.note).to eq("same text, kept once")
    described_class.new.merge!(apply: true)
    expect(@first.reload.body).to eq("<p>Morning</p><hr><p>Evening</p>")
  end

  it "leaves a day with a mistyped year for a person" do
    old_entry(Time.utc(13, 5, 6), "<p>A</p>")
    old_entry(Time.utc(13, 5, 6, 5), "<p>B</p>")
    results = described_class.new.merge!(apply: true)
    expect(results.find { |r| r.date.year == 13 }.status).to eq("skipped")
    expect(Entry.unscoped.where(user: user).where("date < ?", Time.utc(1900)).count).to eq(2)
  end

  it "adds no empty text from an entry that was only a photo" do
    @second.update_columns(image: "lake.jpg")
    old_entry(Time.utc(2026, 4, 21, 9), "<p></p>")
    described_class.new.merge!(apply: true)
    expect(@second.reload.body).to eq("<p>Morning</p><hr><p>Evening</p>")
    expect(user.entries.where(date: Date.new(2026, 4, 21).all_day).count).to eq(1)
  end
end
