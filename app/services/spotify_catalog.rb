# frozen_string_literal: true

# Finds a song on Spotify from only its artist and title: what Apple's Journaling Suggestions
# hands the iOS app for a song (no ID, no link). A match must agree on both, after the usual
# noise is set aside ("Remastered 2011", "(feat. …)", accents, punctuation), so a near miss is
# no link rather than the wrong song. A matched song goes into the entry as an
# open.spotify.com/track link, which Entry#find_songs then makes one of the entry's songs.
class SpotifyCatalog
  Track = Struct.new(:spotify_id, :artists, :title, keyword_init: true) do
    def url = "https://open.spotify.com/track/#{spotify_id}"

    def as_json(*) = { spotify_id: spotify_id, artists: artists, title: title, url: url }
  end

  # Search results to look through for an exact match (Spotify allows at most 10).
  RESULTS = 10
  TOKEN_KEY = "spotify_catalog/token"
  TIMEOUT = 5

  def self.configured?
    ENV["SPOTIFY_API_CLIENT"].present? && ENV["SPOTIFY_API_SECRET"].present?
  end

  # The best match for `title` by `artist` (on `album`), or nil: none, a near miss, or Spotify
  # unreachable. Music played in another app (Spotify's own) often comes with only a title, or a
  # title and album: then the title must match (and the album, when there is one), and of those
  # the first, most played on Spotify, is taken.
  def self.find(artist:, title:, album: nil)
    wanted = Wanted.new(artist: artist.to_s.squish, title: title.to_s.squish, album: album.to_s.squish)
    return if normalized(wanted.title).blank? || !configured?

    key = ["spotify_catalog/find", normalized(wanted.artist), normalized(wanted.title), normalized(wanted.album)]
    Rails.cache.fetch(key, expires_in: 1.day, skip_nil: true) { search(wanted) }
  end

  Wanted = Struct.new(:artist, :title, :album, keyword_init: true)

  # Words that join one credited artist to the next ("A feat. B").
  CREDIT_WORDS = %w[and x with feat ft featuring].freeze

  # Lowercased, without accents, bracketed asides, "- Remastered"-style suffixes, "feat."
  # credits or punctuation: "Beyoncé" and "Beyonce", "Hey Jude - Remastered 2015" and
  # "Hey Jude" read the same. (No backtracking patterns: these are names from the device.)
  def self.normalized(text)
    text = without_brackets(text.to_s.squish).split(" - ", 2).first.to_s
    list = words(text)
    credit = list.index { |word| %w[feat ft featuring].include?(word) }
    list = list.first(credit) if credit&.positive?
    list.join(" ")
  end

  # The text's words: accents off, lowercased, other scripts kept ("봄날" and "불타오르네" are
  # different songs), "&" read as "and", punctuation dropped.
  def self.words(text)
    plain = text.to_s.unicode_normalize(:nfkd).gsub(/\p{Mn}/, "").unicode_normalize(:nfkc).downcase
    plain.gsub("&", " and ").split(/[^\p{L}\p{N}]+/).compact_blank
  end

  # The text without anything in (round) or [square] brackets.
  def self.without_brackets(text)
    depth = 0
    text.each_char.with_object(+"") do |char, kept|
      if "([".include?(char)
        depth += 1
      elsif ")]".include?(char)
        depth = [depth - 1, 0].max
      elsif depth.zero?
        kept << char
      end
    end
  end

  # Every artist Apple names is on Spotify's track ("Artist A & Artist B" against [A, B]), or
  # Apple's one name is Spotify's whole list.
  def self.same_artists?(apple, spotify)
    names = spotify.map { |name| normalized(name) }.compact_blank
    return false if names.empty?

    whole = normalized(apple)
    return true if names.include?(whole) || normalized(spotify.join(" & ")) == whole

    parts = artist_names(apple)
    parts.any? && parts.all? { |part| names.include?(part) }
  end

  # "A, B & C feat. D" as [a, b, c, d].
  def self.artist_names(text)
    text.to_s.split(",").flat_map do |part|
      words(without_brackets(part)).slice_when { |_, word| CREDIT_WORDS.include?(word) }
                                   .map { |name| (name - CREDIT_WORDS).join(" ") }
    end.compact_blank
  end

  def self.search(wanted)
    token = access_token or return
    best_match(search_results(token, wanted), wanted)
  rescue RestClient::Unauthorized
    Rails.cache.delete(TOKEN_KEY)
    nil
  rescue RestClient::Exception, JSON::ParserError, SocketError, Errno::ECONNREFUSED, Timeout::Error => e
    Rails.logger.warn("SpotifyCatalog search failed: #{e.class}")
    nil
  end
  private_class_method :search

  def self.search_results(token, wanted)
    query = { track: wanted.title, artist: wanted.artist, album: wanted.album }
            .filter_map { |field, value| %(#{field}:"#{value.delete('"')}") if normalized(value).present? }.join(" ")
    response = RestClient::Request.execute(method: :get, url: "https://api.spotify.com/v1/search",
                                           headers: { Authorization: "Bearer #{token}",
                                                      params: { q: query, type: "track", limit: RESULTS } },
                                           timeout: TIMEOUT)
    JSON.parse(response.body).dig("tracks", "items") || []
  end
  private_class_method :search_results

  # The first result with the same title, and the same artists (or, with no artist, the same
  # album when there is one), as a Track.
  def self.best_match(items, wanted)
    title = normalized(wanted.title)
    match = items.find { |item| normalized(item["name"]) == title && same_source?(item, wanted) }
    match && Track.new(spotify_id: match["id"], artists: match["artists"].map { |a| a["name"] }, title: match["name"])
  end

  def self.same_source?(item, wanted)
    if normalized(wanted.artist).present?
      same_artists?(wanted.artist, Array(item["artists"]).map { |a| a["name"].to_s })
    elsif normalized(wanted.album).present?
      normalized(item.dig("album", "name")) == normalized(wanted.album)
    else
      true
    end
  end

  # An app token (client credentials), kept until shortly before Spotify's hour is up.
  def self.access_token
    Rails.cache.fetch(TOKEN_KEY, expires_in: 50.minutes, skip_nil: true) do
      grant = Base64.strict_encode64("#{ENV.fetch('SPOTIFY_API_CLIENT')}:#{ENV.fetch('SPOTIFY_API_SECRET')}")
      response = RestClient::Request.execute(method: :post, url: "https://accounts.spotify.com/api/token",
                                             payload: { grant_type: "client_credentials" },
                                             headers: { Authorization: "Basic #{grant}" }, timeout: TIMEOUT)
      JSON.parse(response.body)["access_token"].presence
    end
  rescue RestClient::Exception, JSON::ParserError, SocketError, Errno::ECONNREFUSED, Timeout::Error => e
    Rails.logger.warn("SpotifyCatalog token failed: #{e.class}")
    nil
  end
  private_class_method :access_token
end
