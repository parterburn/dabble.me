import LinkPresentation
import UIKit
import UniformTypeIdentifiers

/// Reads what was shared out of the Share Sheet's items: each attachment is a photo, a link or
/// some text (the first of those it can be, in that order: a photo file is also a file link).
@MainActor
enum SharedItems {
    struct Found {
        var photos: [NSItemProvider] = []
        var urls: [URL] = []
        var texts: [String] = []
    }

    static func sort(_ items: [NSExtensionItem]) async -> Found {
        var found = Found()
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                found.photos.append(provider)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                if let url = await url(from: provider), !found.urls.contains(url) { found.urls.append(url) }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                      let text = await text(from: provider) {
                // Text that's only a link (some apps share a song or page that way) is a link.
                if let url = webURL(in: text) {
                    if !found.urls.contains(url) { found.urls.append(url) }
                } else {
                    found.texts.append(text)
                }
            }
        }
        return found
    }

    /// The photo's bytes (read while the shared file is still there), or nil when it can't be read.
    static func photoData(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { item, _ in
                switch item {
                case let url as URL: continuation.resume(returning: try? Data(contentsOf: url))
                case let data as Data: continuation.resume(returning: data)
                case let image as UIImage: continuation.resume(returning: image.jpegData(compressionQuality: 0.95))
                default: continuation.resume(returning: nil)
                }
            }
        }
    }

    /// A web page's title, as Messages shows it on a link (nil after a few seconds without one).
    static func pageTitle(for url: URL) async -> String? {
        let provider = LPMetadataProvider()
        provider.timeout = 6
        provider.shouldFetchSubresources = false
        let title = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            provider.startFetchingMetadata(for: url) { metadata, _ in
                continuation.resume(returning: metadata?.title)
            }
        }
        withExtendedLifetime(provider) {}
        return title
    }

    /// A Spotify song's name, from Spotify's oEmbed (no sign-in needed).
    nonisolated static func songTitle(for track: URL) async -> String? {
        var components = URLComponents(string: "https://open.spotify.com/oembed")!
        components.queryItems = [URLQueryItem(name: "url", value: track.absoluteString)]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        guard let reply = try? await URLSession.shared.data(for: request),
              (reply.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONDecoder().decode(SpotifyEmbed.self, from: reply.0))?.title
    }

    /// Where a Spotify short link (spotify.link/…) goes: a song's address when it's a song,
    /// otherwise the page it lands on (or the short link, when it can't be followed).
    nonisolated static func following(_ shortLink: URL) async -> URL {
        var request = URLRequest(url: shortLink)
        request.timeoutInterval = 6
        guard let reply = try? await URLSession.shared.data(for: request) else { return shortLink }
        if let landed = reply.1.url, let track = ShareDocument.spotifyTrack(landed) { return track }
        // Some short links land on a page that sends the browser on with a script.
        if let track = ShareDocument.spotifyTrack(inPage: String(decoding: reply.0.prefix(1_000_000), as: UTF8.self)) { return track }
        return reply.1.url ?? shortLink
    }

    private static func url(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                let found: URL? = switch item {
                case let link as URL: link
                case let data as Data: URL(dataRepresentation: data, relativeTo: nil)
                case let text as String: URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
                default: nil
                }
                // Web pages and songs; a file shared as a link isn't one.
                continuation.resume(returning: found.flatMap { isWeb($0) || $0.scheme == "spotify" ? $0 : nil })
            }
        }
    }

    private static func text(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                let text: String? = switch item {
                case let plain as String: plain
                case let styled as NSAttributedString: styled.string
                case let data as Data: String(data: data, encoding: .utf8)
                default: nil
                }
                let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: trimmed?.isEmpty == false ? trimmed : nil)
            }
        }
    }

    /// The text's link when the text is nothing but one.
    private static func webURL(in text: String) -> URL? {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text), isWeb(url) || url.scheme == "spotify" else { return nil }
        return url
    }

    private nonisolated static func isWeb(_ url: URL) -> Bool {
        (url.scheme == "https" || url.scheme == "http") && url.host() != nil
    }
}

/// Spotify's oEmbed answer: only the song's name is used.
private struct SpotifyEmbed: Decodable, Sendable {
    let title: String?
}
