# frozen_string_literal: true

require "rails_helper"

RSpec.describe PhotoLink do
  let(:url) { "https://d10r8m94hrfowu.cloudfront.net/ukey/2026-01-02/lake.jpg" }

  def with_keys(id, key)
    stub_const("ENV", ENV.to_h.merge("PHOTO_LINK_KEY_ID" => id, "PHOTO_LINK_PRIVATE_KEY" => key))
  end

  it "leaves links alone until both variables are set" do
    [[nil, nil], ["KTEST", nil], [nil, PHOTO_LINK_SPEC_KEY.to_pem], ["KTEST", " "]].each do |id, key|
      with_keys(id, key)
      expect(described_class.sign(url)).to eq(url)
      expect(described_class.cache_stamp).to be_nil
    end
  end

  it "leaves links alone, and says so, when the key can't be read" do
    allow(Sentry).to receive(:capture_message)
    ["nonsense", PHOTO_LINK_SPEC_KEY.public_key.to_pem].each do |key|
      with_keys("KTEST", key)
      2.times { expect(described_class.sign(url)).to eq(url) }
    end
    expect(Sentry).to have_received(:capture_message).twice
  end

  it "takes the key as one line of Base64 too" do
    with_keys("KTEST", PHOTO_LINK_SPEC_KEY.to_pem)
    from_pem = described_class.sign(url)
    with_keys("KTEST", Base64.strict_encode64(PHOTO_LINK_SPEC_KEY.to_pem))
    expect(described_class.sign(url)).to eq(from_pem).and include("&Key-Pair-Id=KTEST")
    with_keys("KTEST", PHOTO_LINK_SPEC_KEY.to_pem.gsub("\n", '\n'))
    expect(described_class.sign(url)).to eq(from_pem).and include("&Key-Pair-Id=KTEST")
  end

  context "with a key" do
    include_context "signed photo links"

    it "keeps one address all month, then moves on" do
      links = %w[2026-12-01T00:00:00Z 2026-12-31T23:59:59Z 2027-01-01T00:00:00Z].map do |time|
        travel_to(Time.iso8601(time)) { [described_class.sign(url), described_class.cache_stamp] }
      end
      expect(links[0]).to eq(links[1])
      expect(links[2][0]).not_to eq(links[0][0])
      expect(links[2][1]).not_to eq(links[0][1])
    end

    it "gives back the address it signed" do
      expect(described_class.unsigned(described_class.sign(url))).to eq(url)
      expect(described_class.unsigned("https://x.test/a?name=IMG.heic")).to eq("https://x.test/a?name=IMG.heic")
    end

    it "lasts at least a week in the app, three months in email and an hour for an AI app" do
      travel_to(Time.utc(2026, 12, 31, 23)) do
        expiries = %i[app email ai].index_with { |kind| verified_expiry(described_class.sign(url, expires: kind)) }
        expect(expiries).to eq(app: Time.utc(2027, 1, 8), email: Time.utc(2027, 4, 1), ai: Time.utc(2027, 1, 1))
      end
    end
  end
end
