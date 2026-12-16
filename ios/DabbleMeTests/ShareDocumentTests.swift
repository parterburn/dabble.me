import Foundation
import Testing
@testable import DabbleMe

/// What the Share Sheet extension saves into an entry.
struct ShareDocumentTests {
    private let track = URL(string: "https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC")!

    @Test func findsTheSongInEverySpotifyAddress() {
        let forms = [
            "https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC?si=abc123",
            "https://open.spotify.com/intl-de/track/4uLU6hMCjMI75M1A2tKUQC",
            "http://play.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC",
            "spotify:track:4uLU6hMCjMI75M1A2tKUQC",
        ]
        for form in forms { #expect(ShareDocument.spotifyTrack(URL(string: form)!) == track, "\(form)") }
    }

    @Test func albumsPlaylistsAndOtherSitesAreNotSongs() {
        for form in ["https://open.spotify.com/album/4uLU6hMCjMI75M1A2tKUQC",
                     "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M",
                     "https://open.spotify.com/track/short",
                     "https://example.com/track/4uLU6hMCjMI75M1A2tKUQC"] {
            #expect(ShareDocument.spotifyTrack(URL(string: form)!) == nil, "\(form)")
        }
        #expect(ShareDocument.isSpotifyShortLink(URL(string: "https://spotify.link/AbCdEf")!))
        #expect(!ShareDocument.isSpotifyShortLink(track))
    }

    @Test func readsTheSongOutOfAShortLinksPage() {
        let page = #"<a href="https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC?si=x">Open</a>"#
        #expect(ShareDocument.spotifyTrack(inPage: page) == track)
        #expect(ShareDocument.spotifyTrack(inPage: "<html>nothing</html>") == nil)
    }

    @Test func proEntryLinksThePageAndSongAfterTheWords() {
        let page = URL(string: "https://www.example.com/story")!
        let blocks = ShareDocument.blocks(text: "Read this today.\n\nMade me think.", links: [.init(url: page, title: "A Story")],
                                          songs: [.init(url: track, title: "Mr. Brightside")], allowsLinks: true)
        #expect(blocks.map { $0.runs?.map(\.text).joined() } == ["Read this today.", "Made me think.", "🔗 A Story", "🎶 Mr. Brightside"])
        #expect(blocks[2].runs?.last?.link == page.absoluteString)
        #expect(blocks[3].runs?.last?.link == track.absoluteString)
        // Songs last: the entry's page lists them under the text, not in it.
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: true, from: blocks).count == 3)
    }

    @Test func freeEntryWritesTheAddressesOut() {
        let page = URL(string: "https://example.com/story")!
        let blocks = ShareDocument.blocks(text: "", links: [.init(url: page, title: "A Story")],
                                          songs: [.init(url: track, title: nil)], allowsLinks: false)
        #expect(blocks.map { $0.runs?.map(\.text).joined() } == ["🔗 A Story", page.absoluteString, "🎶 \(track.absoluteString)"])
        #expect(blocks.allSatisfy { $0.runs?.allSatisfy { $0.link == nil } == true })
    }

    @Test func untitledLinkShowsItsAddress() {
        let page = URL(string: "https://www.example.com/a/b/")!
        let blocks = ShareDocument.blocks(text: "  ", links: [.init(url: page)], songs: [], allowsLinks: true)
        #expect(blocks.count == 1)
        #expect(blocks[0].runs?.last?.text == "example.com/a/b")
    }
}
