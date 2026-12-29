# frozen_string_literal: true

require "rails_helper"

# Every place that hands out a photo link, once PhotoLink has a key.
RSpec.describe "Signed photo links", type: :request do
  include_context "has all objects"
  include_context "signed photo links"

  let(:now) { Time.utc(2026, 12, 24, 15) }
  let!(:photo_entry) do
    create(:entry, user: paid_user, body: "<p>At the lake</p>", date: Date.new(2026, 1, 2)).tap { |e| e.update_columns(image: "lake.jpg") }
  end

  before { travel_to(now) }

  def photo_links(html)
    Nokogiri::HTML(html).css("img[src*='lake.jpg'], a[href*='lake.jpg']").map { |node| node["src"] || node["href"] }
  end

  it "signs the resized photo and the full-size link on an entry's page" do
    sign_in paid_user
    get day_entry_path(year: 2026, month: 1, day: 2)

    links = photo_links(response.body)
    expect(links).to include(a_string_starting_with("https://dabble.me/cdn-cgi/image/"), a_string_starting_with("https://d10r8m94hrfowu.cloudfront.net/"))
    expect(links.map { |link| verified_expiry(link) }.uniq).to eq([Time.utc(2027, 1, 8)])
  end

  it "keeps the signature on the web's smaller copies" do
    thumbnail = Nokogiri::HTML(ApplicationController.helpers.photo_thumbnail(photo_entry.reload)).at("img")["src"]
    expect(thumbnail).to start_with("https://dabble.me/cdn-cgi/image/width=480")
    expect(verified_expiry(thumbnail)).to eq(Time.utc(2027, 1, 8))
  end

  it "caps an email's photo and keeps its signature" do
    photo = Nokogiri::HTML(ApplicationController.helpers.email_photo_tag(photo_entry.reload.image_url_cdn(expires: :email))).at("img")
    expect(photo["src"]).to start_with("https://dabble.me/cdn-cgi/image/width=960,height=960,fit=scale-down,")
    expect(photo["style"]).to include("max-width: 100%; max-height: 480px;")
    expect(verified_expiry(photo["src"])).to eq(Time.utc(2027, 4, 1))
  end

  it "signs the app's links" do
    expect(verified_expiry(Api::EntrySerializer.full(photo_entry.reload)[:image_url])).to eq(Time.utc(2027, 1, 8))
  end

  it "gives AI apps a link that lasts an hour" do
    row = Mcp::EntrySearch.new(user: paid_user).list[:entries].find { |entry| entry[:id] == photo_entry.id }
    expect(row[:image_url]).to start_with("https://d10r8m94hrfowu.cloudfront.net/")
    expect(verified_expiry(row[:image_url])).to eq(now + 1.hour)
  end

  it "emails a longer link, and a tap opens the entry" do
    (3..8).each { |day| create(:entry, user: paid_user, date: Date.new(2026, 1, day)) } # enough to look back on
    allow(paid_user).to receive_messages(random_entry: photo_entry.reload, days_since_last_post: 1)
    email = EntryMailer.send_entry(paid_user, nil, send_day: now.in_time_zone(paid_user.send_timezone))
    html = email.html_part.body.decoded

    expect(photo_links(html).map { |link| verified_expiry(link) }).to eq([Time.utc(2027, 4, 1)])
    expect(Nokogiri::HTML(html).at("a:has(img[src*='lake.jpg'])")["href"]).to end_with("/entries/2026/1/2")
    expect(email.text_part.body.decoded).to match(%r{^Image: \S+/entries/2026/1/2$})
  end

  it "keeps an ignored image's plain address and signs it to show it" do
    allow(ImageFingerprint).to receive(:from_url)
    link = photo_entry.reload.image_url_cdn(cloudflare: false)
    rule = IgnoredEmailImage.new(kind: "image", value: link)

    expect(ImageFingerprint).to have_received(:from_url).with(link)
    expect(rule.image_url).to eq(PhotoLink.unsigned(link)).and end_with("/lake.jpg")
    expect(verified_expiry(rule.image_link)).to eq(Time.utc(2027, 1, 8))
  end

  it "still sees that a signed photo is a HEIC" do
    link = PhotoLink.sign("https://d10r8m94hrfowu.cloudfront.net/ukey/2026-01-02/IMG_1.HEIC")
    expect(ImageCollageJob.new.send(:heic_like_url?, link)).to be(true)
  end
end
