import Foundation

/// Links for a moment's listening, which Apple's Journaling Suggestions hands over as names only
/// (no ID, no address). Songs, and other music played (often Spotify's), are looked up on Spotify
/// by dabble.me (`AppModel.spotifyLinks`): a Spotify song's link in an entry makes it one of the
/// entry's songs (Songs, the player, Rewind). Podcast episodes are looked up in Apple's own public
/// podcast directory. Only a sure match gets a link; anything else, or no answer in time, goes in
/// as plain text, as before.
enum MomentLinks {
    /// How long the lookups may hold up the moment going into the entry.
    static let deadline: Duration = .seconds(5)

    /// `moment` with its songs, other music and podcast episodes linked where they were found.
    static func adding(to moment: Moment, spotify: @escaping @Sendable ([Moment.Track]) async -> [URL?],
                       session: URLSession = .shared) async -> Moment {
        let music = moment.songs + moment.media
        let podcasts = moment.podcasts
        guard !music.isEmpty || !podcasts.isEmpty else { return moment }

        let found = await withTaskGroup(of: Found?.self) { group -> Found in
            group.addTask { Found.withMusic(await spotify(music)) }
            group.addTask {
                var links: [URL?] = []
                for podcast in podcasts { links.append(await podcastLink(show: podcast.by, episode: podcast.title, session: session)) }
                return Found.withPodcasts(links)
            }
            group.addTask {
                try? await Task.sleep(for: deadline)
                return nil
            }
            var found = Found.empty
            for await answer in group {
                guard let answer else { break } // out of time: what's in so far
                found.merge(answer)
                if found.music != nil, found.podcasts != nil { break }
            }
            group.cancelAll()
            return found
        }

        var linked = moment
        if let links = found.music, links.count == music.count {
            for (index, link) in links.enumerated() {
                if index < moment.songs.count { linked.songs[index].link = link } else { linked.media[index - moment.songs.count].link = link }
            }
        }
        if let links = found.podcasts, links.count == podcasts.count {
            for (index, link) in links.enumerated() { linked.podcasts[index].link = link }
        }
        return linked
    }

    private struct Found: Sendable {
        var music: [URL?]?
        var podcasts: [URL?]?
        static let empty = Found()
        static func withMusic(_ links: [URL?]) -> Found { Found(music: links) }
        static func withPodcasts(_ links: [URL?]) -> Found { Found(podcasts: links) }
        mutating func merge(_ other: Found) {
            music = other.music ?? music
            podcasts = other.podcasts ?? podcasts
        }
    }

    // MARK: - Podcasts (Apple's public podcast directory)

    /// The episode's page in Apple Podcasts, or nil.
    static func podcastLink(show: String?, episode: String?, session: URLSession = .shared) async -> URL? {
        guard let episode = episode?.trimmingCharacters(in: .whitespacesAndNewlines), !episode.isEmpty,
              let url = podcastSearchURL(show: show, episode: episode) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return podcastEpisode(in: data, show: show, episode: episode)
    }

    static func podcastSearchURL(show: String?, episode: String) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        let term = [show, episode].compactMap(\.self).joined(separator: " ")
        components?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcastEpisode"),
            URLQueryItem(name: "limit", value: "10")
        ]
        return components?.url
    }

    /// From the directory's answer, the episode with this name (on this show, when it's known).
    static func podcastEpisode(in data: Data, show: String?, episode: String) -> URL? {
        struct Answer: Decodable {
            let results: [Result]
            struct Result: Decodable {
                let trackName: String?
                let collectionName: String?
                let trackViewUrl: URL?
            }
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        let wanted = normalized(episode)
        let wantedShow = show.map(normalized).flatMap { $0.isEmpty ? nil : $0 }
        let match = answer.results.first { result in
            guard let name = result.trackName, normalized(name) == wanted else { return false }
            return wantedShow == nil || result.collectionName.map(normalized) == wantedShow
        }
        guard let link = match?.trackViewUrl, link.scheme == "https",
              let host = link.host, host == "apple.com" || host.hasSuffix(".apple.com") else { return nil }
        return link
    }

    /// Lowercased, without accents or punctuation, for comparing names.
    static func normalized(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "&", with: " and ")
        let words = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(words).split(separator: " ").joined(separator: " ")
    }
}
