import Foundation

/// What the Share extension (Dabble Me in the Share Sheet) puts in an entry: the words typed in
/// its sheet, then a line for each web page shared, then a line for each Spotify song. Songs go
/// last, so the entry's own page shows them in its list of songs and not again in its text
/// (`RichText.droppingTrailing`). The server finds a song in an entry by its open.spotify.com
/// track address (Entry#find_songs).
///
/// Built here, in the app's sources, so the app's tests cover it; the extension compiles it too.
enum ShareDocument {
    struct Link: Equatable, Sendable {
        var url: URL
        var title: String?
    }

    struct Song: Equatable, Sendable {
        /// Always https://open.spotify.com/track/<id> (`spotifyTrack`).
        var url: URL
        var title: String?
    }

    static let linkMark = "🔗"
    static let songMark = "🎶"

    /// The entry's blocks. `allowsLinks` is PRO's: a Free account's links would lose their
    /// address on the server (it keeps only the words), so the address is written out instead.
    static func blocks(text: String, links: [Link], songs: [Song], allowsLinks: Bool) -> [DocumentBlock] {
        var blocks = RichText.blocks(from: NSAttributedString(string: text))
        for link in links {
            let title = cleaned(link.title)
            let address = link.url.absoluteString
            if allowsLinks {
                blocks.append(.paragraph(DocumentRun("\(linkMark) "), DocumentRun(title ?? displayAddress(link.url), link: address)))
            } else if let title {
                blocks.append(.paragraph(DocumentRun("\(linkMark) \(title)")))
                blocks.append(.paragraph(DocumentRun(address)))
            } else {
                blocks.append(.paragraph(DocumentRun("\(linkMark) \(address)")))
            }
        }
        for song in songs {
            let address = song.url.absoluteString
            if allowsLinks {
                blocks.append(.paragraph(DocumentRun("\(songMark) "), DocumentRun(cleaned(song.title) ?? "Spotify song", link: address)))
            } else {
                // The address alone: the server still finds the song, and the entry's page hides it.
                blocks.append(.paragraph(DocumentRun("\(songMark) \(address)")))
            }
        }
        return blocks
    }

    /// A Spotify song's address, as the server looks for it (https://open.spotify.com/track/<id>,
    /// no ?si= or locale), from any form Spotify shares: open.spotify.com/track/…,
    /// open.spotify.com/intl-de/track/…, or spotify:track:…. Nil for anything else (an album, a
    /// playlist, a podcast episode are links, not songs).
    static func spotifyTrack(_ url: URL) -> URL? {
        if url.scheme == "spotify" {
            let parts = url.absoluteString.split(separator: ":")
            guard parts.count == 3, parts[1] == "track" else { return nil }
            return trackURL(String(parts[2]))
        }
        guard let host = url.host()?.lowercased(), host == "open.spotify.com" || host == "play.spotify.com" else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        guard let index = path.firstIndex(of: "track"), index + 1 < path.count else { return nil }
        return trackURL(path[index + 1])
    }

    /// Spotify's short links (spotify.link/…, spotify.app.link/…) lead to a song or anything
    /// else: they're followed before deciding.
    static func isSpotifyShortLink(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return host == "spotify.link" || host == "spotify.app.link"
    }

    /// The first song address in a page (a short link's landing page, when it isn't a redirect).
    static func spotifyTrack(inPage html: String) -> URL? {
        guard let range = html.range(of: #"open\.spotify\.com/(?:intl-[a-zA-Z-]+/)?track/[A-Za-z0-9]{22}"#, options: .regularExpression) else { return nil }
        return URL(string: "https://" + html[range]).flatMap(spotifyTrack)
    }

    /// "nytimes.com/2026/12/16/…" for a link with no title: the address without its scheme or "www.".
    static func displayAddress(_ url: URL) -> String {
        var text = url.absoluteString
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        if text.hasPrefix("www.") { text.removeFirst(4) }
        if text.hasSuffix("/") { text.removeLast() }
        return text
    }

    private static func trackURL(_ id: String) -> URL? {
        guard id.count == 22, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return URL(string: "https://open.spotify.com/track/\(id)")
    }

    private static func cleaned(_ title: String?) -> String? {
        let words = title?.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return words?.isEmpty == false ? words : nil
    }
}
