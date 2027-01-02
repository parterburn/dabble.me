require "rails_helper"

RSpec.describe AdminStatsHelper, type: :helper do
  it "shows a dash for a missing count" do
    expect(helper.stats_count(nil)).to eq("—")
    expect(helper.stats_count(12_345)).to eq("12,345")
  end

  it "keeps a bar within its track" do
    expect(helper.stats_bar(0.256)).to include("width: 25.6%")
    expect(helper.stats_bar(1.4)).to include("width: 100%")
    expect(helper.stats_bar_label("Signed up", nil)).not_to include("stats-bar")
  end

  it "shows the empty message in place of a table with no rows" do
    expect(helper.stats_table("Sources", %w[Source Count], [], empty: "None yet.")).to include("None yet.")
  end

  it "draws dots only on short series" do
    short = helper.stats_chart({ "Jan 1" => 10 }, series: "MRR", unit: :money)
    long = helper.stats_chart((1..30).to_h { |day| ["Day #{day}", day] }, series: "MRR", unit: :money)

    expect(short).to include('"pointSize":5', 'data-points="1"')
    expect(long).to include('"pointSize":0', 'data-points="30"')
  end
end
