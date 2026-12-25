require "rails_helper"

RSpec.describe ApplicationHelper, type: :helper do
  describe ".years_running" do
    it "counts whole years since the September 29, 2014 launch" do
      expect(ApplicationHelper.years_running(Date.new(2026, 9, 28))).to eq(11)
      expect(ApplicationHelper.years_running(Date.new(2026, 9, 29))).to eq(12)
      expect(ApplicationHelper.years_running(Date.new(2027, 9, 28))).to eq(12)
      expect(ApplicationHelper.years_running(Date.new(2027, 9, 29))).to eq(13)
    end
  end

  describe "#entries_since_launch" do
    it "rounds down to the thousand, and leaves out a number too small to show" do
      expect(helper.entries_since_launch(473_999)).to eq("Home to 473,000+ entries since 2014")
      expect(helper.entries_since_launch(999)).to eq("Home to entries since 2014")
    end
  end

  describe ".faq_plain_text" do
    it "strips tags, keeps list items apart and decodes entities" do
      html = "<span>Don&#39;t worry.</span><ul><li>One</li><li>Two</li></ul><div>Done</div>"
      expect(ApplicationHelper.faq_plain_text(html)).to eq("Don't worry. One Two Done")
    end
  end

  describe "#distance_of_time_in_words" do
    it "keeps our two-date wording" do
      expect(helper.distance_of_time_in_words(Date.new(2024, 1, 1), Date.new(2026, 4, 1))).to eq("2 years and 3 months")
    end

    it "leaves time_ago_in_words to Rails" do
      expect(helper.time_ago_in_words(3.hours.ago)).to eq("about 3 hours")
    end
  end

  describe "#dated_tag_relative_date" do
    let(:entry_date) { Date.new(2026, 12, 12) }

    it "counts the day before the entry as 1 day, never Yesterday" do
      expect(helper.dated_tag_relative_date(Date.new(2026, 12, 11), entry_date)).to eq("1 day since entry")
    end

    it "counts the day after the entry as 1 day from it" do
      expect(helper.dated_tag_relative_date(Date.new(2026, 12, 13), entry_date)).to eq("1 day from entry")
    end

    it "keeps the longer ages as they were" do
      expect(helper.dated_tag_relative_date(Date.new(2026, 12, 9), entry_date)).to eq(helper.tag_relative_date(Date.new(2026, 12, 9), entry_date))
    end
  end

  # As the iOS app's pills (HashtagPill.shortAge in DabbleMeTests.swift).
  describe "#short_tag_age" do
    def short(age)
      Capybara.string(helper.short_tag_age(age)).find("[aria-hidden]").text
    end

    it "shortens the units, with a narrow space before each" do
      expect(short("9 years and 11 months")).to eq("9\u202fyrs, 11\u202fmos")
      expect(short("1 year and 1 month")).to eq("1\u202fyr, 1\u202fmo")
      expect(short("3 weeks and 1 day")).to eq("3\u202fwks, 1\u202fday")
      expect(short("in 1 week and 5 days")).to eq("in 1\u202fwk, 5\u202fdays")
    end

    it "keeps the whole words for screen readers" do
      expect(helper.short_tag_age("9 years and 11 months")).to include('<span class="sr-only">9 years, 11 months</span>')
    end

    it "leaves Today as it is" do
      expect(helper.short_tag_age("Today")).to eq("Today")
    end
  end
end
