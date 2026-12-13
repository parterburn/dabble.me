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
                       podcast: @escaping @Sendable (Moment.Track) async -> URL? = { await MomentLinks.podcastLink(show: $0.by, episode: $0.title) },
                       deadline: Duration = MomentLinks.deadline) async -> Moment {
        let music = moment.songs + moment.media
        let podcasts = moment.podcasts
        guard !music.isEmpty || !podcasts.isEmpty else { return moment }

        // A race the deadline always wins in time: nothing here waits on a lookup that's still
        // going (a token being refreshed on a slow connection, say). Whatever is in by then is
        // used, episode by episode.
        let lookups = Lookups(podcasts: podcasts.count)
        let found: Found = await withCheckedContinuation { continuation in
            var tasks: [Task<Void, Never>] = [Task { lookups.addMusic(await spotify(music)) }]
            for (index, episode) in podcasts.enumerated() {
                tasks.append(Task { lookups.addPodcast(await podcast(episode), at: index) })
            }
            tasks.append(Task {
                try? await Task.sleep(for: deadline)
                lookups.finish()
            })
            lookups.start(continuation, tasks: tasks)
        }
        lookups.cancel()

        var linked = moment
        if let links = found.music, links.count == music.count {
            for (index, link) in links.enumerated() {
                if index < moment.songs.count { linked.songs[index].link = link } else { linked.media[index - moment.songs.count].link = link }
            }
        }
        for (index, link) in found.podcasts.enumerated() where index < linked.podcasts.count {
            linked.podcasts[index].link = link
        }
        return linked
    }

    /// What the lookups found: Spotify's answer for the music (all at once, or nothing yet), and
    /// each podcast episode's link as it comes.
    private struct Found: Sendable {
        var music: [URL?]?
        var podcasts: [URL?]
        var podcastsLeft: Int
        var isComplete: Bool { music != nil && podcastsLeft == 0 }
    }

    /// The lookups' answers as they come in, handed over once: when all are in, or at the deadline.
    private final class Lookups: @unchecked Sendable {
        private let lock = NSLock()
        private var found: Found
        private var continuation: CheckedContinuation<Found, Never>?
        private var tasks: [Task<Void, Never>] = []

        init(podcasts: Int) {
            found = Found(music: nil, podcasts: Array(repeating: nil, count: podcasts), podcastsLeft: podcasts)
        }

        func start(_ continuation: CheckedContinuation<Found, Never>, tasks: [Task<Void, Never>]) {
            lock.lock()
            self.continuation = continuation
            self.tasks = tasks
            let ready = found.isComplete
            lock.unlock()
            if ready { finish() }
        }

        func addMusic(_ links: [URL?]) {
            update { $0.music = links }
        }

        func addPodcast(_ link: URL?, at index: Int) {
            update { found in
                guard found.podcasts.indices.contains(index) else { return }
                found.podcasts[index] = link
                found.podcastsLeft -= 1
            }
        }

        private func update(_ change: (inout Found) -> Void) {
            lock.lock()
            change(&found)
            let ready = found.isComplete
            lock.unlock()
            if ready { finish() }
        }

        func finish() {
            lock.lock()
            let waiting = continuation
            continuation = nil
            let answer = found
            lock.unlock()
            waiting?.resume(returning: answer)
        }

        func cancel() {
            lock.lock()
            let running = tasks
            tasks = []
            lock.unlock()
            running.forEach { $0.cancel() }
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
