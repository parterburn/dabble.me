# frozen_string_literal: true

require "rails_helper"

RSpec.describe SpotifyCatalog do
  let(:token_response) { instance_double(RestClient::Response, body: { access_token: "tok" }.to_json) }

  def search_response(*items)
    instance_double(RestClient::Response, body: { tracks: { items: items } }.to_json)
  end

  def item(id, name, *artists, album: "An Album")
    { id: id, name: name, artists: artists.map { |artist| { name: artist } }, album: { name: album } }
  end

  def with_env(values)
    saved = values.keys.to_h { |key| [key, ENV.fetch(key, nil)] }
    values.each { |key, value| ENV[key] = value }
    yield
  ensure
    saved.each { |key, value| ENV[key] = value }
  end

  around do |example|
    with_env("SPOTIFY_API_CLIENT" => "client", "SPOTIFY_API_SECRET" => "secret") { example.run }
  end

  def stub_search(*items)
    allow(RestClient::Request).to receive(:execute) do |args|
      args[:method] == :post ? token_response : search_response(*items)
    end
  end

  describe ".find" do
    it "returns the track whose title and artist both match" do
      stub_search(item("wrong", "Bloom (Live)", "Someone Else"), item("abc123", "Bloom", "The Paper Kites"))
      track = described_class.find(artist: "The Paper Kites", title: "Bloom")
      expect(track.spotify_id).to eq("abc123")
      expect(track.url).to eq("https://open.spotify.com/track/abc123")
      expect(track.as_json).to eq(spotify_id: "abc123", artists: ["The Paper Kites"], title: "Bloom",
                                  url: "https://open.spotify.com/track/abc123")
    end

    it "sets aside remaster suffixes, features, accents and joined artists" do
      stub_search(item("hj", "Hey Jude - Remastered 2015", "The Beatles"))
      expect(described_class.find(artist: "The Beatles", title: "Hey Jude")&.spotify_id).to eq("hj")

      stub_search(item("cl", "Crazy In Love (feat. Jay-Z)", "Beyoncé", "JAY-Z"))
      expect(described_class.find(artist: "Beyonce & JAY-Z", title: "Crazy in Love")&.spotify_id).to eq("cl")
    end

    it "keeps names in other scripts apart" do
      expect(described_class.normalized("봄날")).to eq("봄날")
      expect(described_class.normalized("불타오르네 (FIRE)")).to eq("불타오르네")
      expect(described_class.normalized("Beyoncé")).to eq("beyonce")
      stub_search(item("fire", "불타오르네", "BTS"), item("spring", "봄날", "BTS"))
      expect(described_class.find(artist: "방탄소년단 BTS", title: "봄날")).to be_nil
      expect(described_class.find(artist: "BTS", title: "봄날")&.spotify_id).to eq("spring")
      expect(described_class.find(artist: "BTS", title: "불타오르네")&.spotify_id).to eq("fire")
    end

    it "reads credits and asides the same however they're written" do
      expect(described_class.normalized("Crazy In Love (feat. Jay-Z) [Live]")).to eq("crazy in love")
      expect(described_class.normalized("Hey Jude - Remastered 2015")).to eq("hey jude")
      expect(described_class.normalized("Run This Town ft. Rihanna")).to eq("run this town")
      expect(described_class.normalized("Feat of Clay")).to eq("feat of clay")
      expect(described_class.artist_names("A, B & C feat. D")).to eq(%w[a b c d])
      expect(described_class.normalized("#{' ' * 5000}(#{'(' * 5000}")).to eq("")
    end

    it "matches music with only a title (another app's) by title, and album when there is one" do
      stub_search(item("cover", "Heart of the Matter", "Someone", album: "Covers"),
                  item("henley", "Heart of the Matter", "Don Henley", album: "The End of the Innocence"))
      expect(described_class.find(artist: nil, title: "Heart of the Matter", album: "The End of the Innocence")&.spotify_id)
        .to eq("henley")
      # No album either: the first with that title (Spotify lists the most played first).
      expect(described_class.find(artist: "", title: "Heart of the Matter")&.spotify_id).to eq("cover")
      # An album Spotify names differently: still the first with that title.
      expect(described_class.find(artist: nil, title: "Heart of the Matter", album: "Elsewhere")&.spotify_id).to eq("cover")
      expect(described_class.find(artist: nil, title: "Another Song")).to be_nil
    end

    it "asks Spotify by every field it has" do
      queries = []
      allow(RestClient::Request).to receive(:execute) do |args|
        queries << args.dig(:headers, :params, :q) if args[:method] == :get
        args[:method] == :post ? token_response : search_response
      end
      described_class.find(artist: nil, title: %(Radio's "Talkin'"), album: "Live")
      described_class.find(artist: "Big Thief", title: "Vampire Empire")
      expect(queries).to eq([%(track:"Radio's Talkin'"), %(track:"Vampire Empire" artist:"Big Thief")])
    end

    it "splits an artist off a title when there's no artist (Spotify plays)" do
      queries = []
      allow(RestClient::Request).to receive(:execute) do |args|
        queries << args.dig(:headers, :params, :q) if args[:method] == :get
        args[:method] == :post ? token_response : search_response(item("moak", "How Have We Never", "Steve Moakler"))
      end
      expect(described_class.find(artist: nil, title: "How Have We Never · Steve Moakler")&.spotify_id).to eq("moak")
      expect(queries).to eq([%(track:"How Have We Never" artist:"Steve Moakler")])
      split = described_class.credit_split(SpotifyCatalog::Wanted.new(artist: "", title: "Life With You (Acoustic Mix) • Kelsey Hart", album: ""))
      expect(split.to_h).to eq(artist: "Kelsey Hart", title: "Life With You (Acoustic Mix)", album: "")
      kept = SpotifyCatalog::Wanted.new(artist: "Someone", title: "A · B", album: "")
      expect(described_class.credit_split(kept)).to eq(kept)
    end

    it "gives no link for a near miss" do
      stub_search(item("cover", "Bloom", "Some Cover Band"), item("other", "Bloom Again", "The Paper Kites"))
      expect(described_class.find(artist: "The Paper Kites", title: "Bloom")).to be_nil
    end

    it "gives no link without a title, or without Spotify keys" do
      expect(RestClient::Request).not_to receive(:execute)
      expect(described_class.find(artist: "The Paper Kites", title: " ")).to be_nil
      with_env("SPOTIFY_API_CLIENT" => nil) do
        expect(described_class.find(artist: "The Paper Kites", title: "Bloom")).to be_nil
      end
    end

    it "gives no link when Spotify can't be reached" do
      allow(RestClient::Request).to receive(:execute).and_raise(RestClient::Exceptions::OpenTimeout)
      expect(described_class.find(artist: "The Paper Kites", title: "Bloom")).to be_nil
    end
  end
end
