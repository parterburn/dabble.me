# frozen_string_literal: true

require "rails_helper"

RSpec.describe SignUpTimeZone do
  {
    "America/Denver" => "Mountain Time (US & Canada)",
    "America/New_York" => "Eastern Time (US & Canada)",
    "America/Detroit" => "Eastern Time (US & Canada)",
    "America/Toronto" => "Eastern Time (US & Canada)",
    "America/Phoenix" => "Arizona",
    "US/Pacific" => "Pacific Time (US & Canada)",
    "Europe/London" => "London",
    "Asia/Tokyo" => "Tokyo",
    "Asia/Calcutta" => "Kolkata",
    "Australia/Sydney" => "Sydney"
  }.each do |identifier, name|
    it("puts #{identifier} on #{name}") { expect(described_class.menu_zone(identifier).name).to eq name }
  end

  it "keeps the same time all year, to the minute, for all but a few remote places" do
    zones = Api::DeviceTimeZone.identifiers.select { |name| name.match?(%r{\A(Africa|America|Asia|Europe|Australia|Pacific)/}) }
    off = zones.reject do |name|
      described_class.offset_difference(ActiveSupport::TimeZone[name], described_class.menu_zone(name)).zero?
    end
    expect(off.size).to be < 30, off.join(", ")
  end

  it "guesses nothing from a hidden, missing or made-up zone" do
    ["UTC", "Etc/UTC", "Etc/GMT+7", "", nil, "Mars/Olympus"].each do |identifier|
      expect(described_class.menu_zone(identifier)).to be_nil
    end
  end
end
