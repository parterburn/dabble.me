# frozen_string_literal: true

require "rails_helper"

RSpec.describe AppleJournalDate do
  def parse(header, filename_date)
    described_class.parse(header, filename_date && Date.parse(filename_date))
  end

  it "trusts the page over the file name, which can be a day off" do
    expect(parse("Friday, January 30, 2026", "2026-01-31")).to eq(Date.new(2026, 1, 30))
    expect(parse("Sunday, 3 November 2024", "2024-11-04")).to eq(Date.new(2024, 11, 3))
  end

  it "reads the day from pages in other languages" do
    expect(parse("miércoles, 15 de enero de 2020", "2020-01-16")).to eq(Date.new(2020, 1, 15))
    expect(parse("Samstag, 31. Januar 2026", "2026-02-01")).to eq(Date.new(2026, 1, 31))
    expect(parse("2024年11月10日 星期日", "2024-11-11")).to eq(Date.new(2024, 11, 10))
    expect(parse("الجمعة، ٣٠ يناير ٢٠٢٦", "2026-01-31")).to eq(Date.new(2026, 1, 30))
  end

  it "falls back to the file name" do
    expect(parse(nil, "2026-01-31")).to eq(Date.new(2026, 1, 31))
    expect(parse("Undated", "2026-01-31")).to eq(Date.new(2026, 1, 31))
    expect(parse("February 31, 2026", "2026-03-01")).to eq(Date.new(2026, 3, 1))
  end

  it "is nil when neither gives a date" do
    expect(parse("miércoles", nil)).to be_nil
  end
end
