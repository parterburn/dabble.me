# frozen_string_literal: true

require "rails_helper"

RSpec.describe Inspiration do
  let!(:questions) { %w[One? Two? Three?].map { |body| described_class.create!(category: "Question", body: body) } }

  describe ".for_day" do
    it "is the same question all day, and another the next day" do
      shown = (1..3).map { |day| described_class.for_day(Date.new(2026, 3, day)) }

      expect(described_class.for_day(Date.new(2026, 3, 1))).to eq(shown.first)
      expect(shown).to match_array(described_class.writing_prompts)
    end

    it "is nil without any" do
      described_class.delete_all
      expect(described_class.for_day(Date.new(2026, 3, 1))).to be_nil
    end
  end

  describe ".for_writing" do
    it "leads with the one Today showed, and doesn't repeat it" do
      5.times do
        prompts = described_class.for_writing(2, first: questions.second.id.to_s)
        expect(prompts.first).to eq(questions.second)
        expect(prompts.uniq.size).to eq(2)
      end
    end

    it "gives as many without a usable one to lead with" do
      [nil, "", "0", "nonsense", "9" * 30].each do |first|
        expect(described_class.for_writing(2, first: first).size).to eq(2)
      end
    end
  end
end
