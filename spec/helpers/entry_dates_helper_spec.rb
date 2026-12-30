# frozen_string_literal: true

require "rails_helper"

RSpec.describe EntryDatesHelper, type: :helper do
  describe "#day_from_today" do
    let(:today) { Date.new(2026, 12, 25) }

    it "says how long ago a day was, in whole years on the same day of the year" do
      expect(helper.day_from_today(today, today)).to eq("Today")
      expect(helper.day_from_today(today - 1, today)).to eq("Yesterday")
      expect(helper.day_from_today(today - 12, today)).to eq("1 week and 5 days ago")
      expect(helper.day_from_today(Date.new(2025, 12, 25), today)).to eq("1 year ago")
      expect(helper.day_from_today(Date.new(2017, 12, 25), today)).to eq("9 years ago")
      expect(helper.day_from_today(today + 3, today)).to eq("in 3 days")
    end
  end

  describe "#other_year_line" do
    it "has the month it's from, and how long ago that was" do
      line = ->(date) { helper.strip_tags(helper.other_year_line(Entry.new(date: date), Date.new(2026, 12, 25))) }
      expect(line.call(Date.new(2023, 12, 25))).to eq("December 2023 • 3 years ago")
      expect(line.call(Date.new(2023, 7, 4))).to eq("July 2023 • 3 years and 5 months ago")
    end
  end

  describe "#look_back_line" do
    it "has how long ago it was, then the month, with a grayer dot between them" do
      line = helper.look_back_line(Entry.new(date: Date.new(2024, 10, 24)), Date.new(2026, 12, 30))
      expect(line).to eq('2 years and 2 months ago <span class="text-(--field-border)">•</span> October 2024')
      expect(line).to be_html_safe
    end
  end
end
