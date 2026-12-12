require "rails_helper"

RSpec.describe Entry, ".dated_tag_age" do
  def age(tag_date, entry_date)
    described_class.dated_tag_age(Date.parse(tag_date), Date.parse(entry_date))
  end

  it "reads an exact anniversary as whole years, whatever leap days fall between" do
    expect(age("2017-03-05", "2026-03-05")).to eq("9 years")
    expect(age("2016-02-01", "2024-02-01")).to eq("8 years")
  end

  it "gives the two largest calendar units" do
    expect(age("2017-03-03", "2026-03-05")).to eq("9 years, 2 days")
    expect(age("2023-01-20", "2026-03-05")).to eq("3 years, 1 month")
    expect(age("2026-01-05", "2026-03-15")).to eq("2 months, 1 week")
    expect(age("2026-01-31", "2026-02-27")).to eq("3 weeks, 6 days")
    expect(age("2026-02-05", "2026-03-05")).to eq("1 month")
  end

  it "says 'in' (lowercase) for a date after the entry, and 'today' on the day" do
    expect(age("2025-11-15", "2025-11-07")).to eq("in 1 week, 1 day")
    expect(age("2027-03-05", "2026-03-05")).to eq("in 1 year")
    expect(age("2026-03-06", "2026-03-05")).to eq("in 1 day")
    expect(age("2026-03-04", "2026-03-05")).to eq("1 day")
    expect(age("2026-03-05", "2026-03-05")).to eq("today")
  end
end
