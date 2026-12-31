# frozen_string_literal: true

require "rails_helper"

RSpec.describe CrisisSupport do
  # Made-up entries, shared with the iPhone app's tests (CrisisSupportTests).
  examples = JSON.parse(Rails.root.join("spec/fixtures/crisis_examples.json").read)

  examples["shows"].each { |entry| it("shows for #{entry.inspect}") { expect(described_class).to be_suggested_by(entry) } }
  examples["quiet"].each { |entry| it("stays quiet for #{entry.inspect}") { expect(described_class).not_to be_suggested_by(entry) } }

  it "has a made-up entry for every phrase" do
    words = examples["shows"].map { |entry| entry.tr("’‘", "''").squish }
    expect(described_class::PHRASES.reject { |phrase| words.any? { |entry| phrase.match?(entry) } }).to be_empty
  end

  it "has nothing to say about an empty entry" do
    expect(described_class).not_to be_suggested_by(nil)
  end

  it "stays quick on a very long entry" do
    entry = "i really want to go home and thought about the day. " * 20_000
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    described_class.suggested_by?(entry)
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5
  end

  describe ".helpline_for" do
    {
      "America/New_York" => "988", "Eastern Time (US & Canada)" => "988", "America/Puerto_Rico" => "988",
      "America/Toronto" => "988", "Europe/London" => "116 123", "Dublin" => "116 123",
      "Australia/Perth" => "13 11 14", "Pacific/Auckland" => "1737"
    }.each { |zone, number| it("is #{number} in #{zone}") { expect(described_class.helpline_for(zone).call).to eq(number) } }

    it "goes by the first time zone it knows" do
      expect(described_class.helpline_for("Nowhere/Land", "", nil, "Europe/London", "America/Denver").call).to eq("116 123")
    end

    it "is nil in a country with none listed, even when the account's time zone has one" do
      expect(described_class.helpline_for("Asia/Tokyo", "America/Denver")).to be_nil
      expect(described_class.helpline_for("UTC")).to be_nil
      expect(described_class.helpline_for(nil)).to be_nil
    end

    it "offers the US chat only in the US" do
      expect(described_class.helpline_for("America/Chicago").chat).to be_present
      expect(described_class.helpline_for("America/Toronto").chat).to be_nil
    end
  end
end
