import Foundation
import Observation
import UIKit

/// The Share sheet's state: what was shared, read and readied for the entry, and the save.
/// Everything goes into today's entry (the phone's today): POST /api/v1/entries adds to the
/// day's entry when there is one, as the app's New Entry does, since a day has one entry.
@MainActor
@Observable
final class ShareModel {
    enum Phase: Equatable {
        case loading
        case ready
        /// No tokens here: the app has never been signed in (or not since it was updated).
        case signedOut
        case saving(String)
        case saved
    }

    var phase = Phase.loading
    var text = ""
    private(set) var photos: [PreparedPhoto] = []
    /// Photos past the most an entry holds, and photos that couldn't be read.
    private var photosUnread = 0
    /// Today's entry has a photo already: the new ones join it in a collage of at most `maxPhotos`.
    private(set) var hasPhotoToday = false
    private(set) var links: [ShareDocument.Link] = []
    private(set) var songs: [ShareDocument.Song] = []
    /// Photos still being read and readied (Save waits for them).
    private(set) var readingPhotos = 0
    private(set) var hasEntryToday: Bool?
    private(set) var me: Me?
    var error: String?

    let day = JournalDay(localDate: .now)
    /// The app's limit (AppModel.maxPhotos, the server's collage).
    static let maxPhotos = 8

    private let tokens = TokenProvider()
    private let api: APIClient
    private let finish: (_ cancelled: Bool) -> Void

    init(finish: @escaping (_ cancelled: Bool) -> Void) {
        self.finish = finish
        api = APIClient(tokens: tokens)
    }

    /// Free accounts can't add photos (PRO): they're shown, with a word, and left out.
    var photosAllowed: Bool { me?.canAddPhotos ?? true }

    /// How many of the shared photos go in: the server refuses a collage past `maxPhotos`,
    /// counting the photo today's entry already has.
    var photoCapacity: Int { hasPhotoToday ? Self.maxPhotos - 1 : Self.maxPhotos }

    /// Shared photos that won't go in (past the capacity, or unreadable).
    var photosLeftOut: Int { photosUnread + max(0, photos.count - photoCapacity) }

    var canSave: Bool {
        guard phase == .ready, readingPhotos == 0 else { return false }
        let hasWords = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasWords || !links.isEmpty || !songs.isEmpty || (!photos.isEmpty && photosAllowed)
    }

    func load(_ items: [NSExtensionItem]) async {
        guard await tokens.isSignedIn else { phase = .signedOut; return }

        // Whose journal, and whether today has an entry yet, while the shared things are read.
        async let account: Void = loadAccount()
        let found = await SharedItems.sort(items)
        text = found.texts.joined(separator: "\n\n")
        for url in found.urls { await add(url) }
        phase = .ready
        await readPhotos(found.photos)
        await account
    }

    func cancel() { finish(true) }

    func save() async {
        guard canSave else { return }
        error = nil
        phase = .saving("Saving…")
        do {
            if me == nil { me = try await api.get("api/v1/me") }
            let outgoing = photosAllowed ? Array(photos.prefix(photoCapacity)) : []
            if !outgoing.isEmpty { phase = .saving(outgoing.count == 1 ? "Adding the photo…" : "Adding photos…") }
            let keys = try await api.uploadPhotos(outgoing) { [weak self] done in
                guard outgoing.count > 1 else { return }
                self?.phase = .saving("Adding photos (\(done) of \(outgoing.count))…")
            }
            let document = ShareDocument.blocks(text: text, links: links, songs: songs, allowsLinks: me?.mayAddLinks == true)
            let _: EntryEnvelope = try await api.post("api/v1/entries", NewEntryRequest(date: day.iso, document: document, uploadedImageKeys: keys))
            phase = .saved
            try? await Task.sleep(for: .milliseconds(900))
            finish(false)
        } catch APIError.signedOut {
            phase = .signedOut
        } catch is CancellationError {
            phase = .ready
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Couldn't save. Please try again."
            phase = .ready
        }
    }

    // MARK: - Reading what was shared

    private func loadAccount() async {
        async let meRequest: Me = api.get("api/v1/me")
        async let todayRequest: TodaySummary = api.get("api/v1/today")
        me = try? await meRequest
        if let today = try? await todayRequest, today.date == day.iso {
            hasEntryToday = today.entry != nil
            hasPhotoToday = today.entry.map { $0.imageUrl != nil || $0.imageProcessing } ?? false
        }
    }

    private func add(_ shared: URL) async {
        var url = shared
        if ShareDocument.isSpotifyShortLink(url) { url = await SharedItems.following(url) }
        if let track = ShareDocument.spotifyTrack(url) {
            guard !songs.contains(where: { $0.url == track }) else { return }
            songs.append(.init(url: track))
            Task { [weak self] in
                guard let title = await SharedItems.songTitle(for: track),
                      let self, let index = self.songs.firstIndex(where: { $0.url == track }) else { return }
                self.songs[index].title = title
            }
        } else if url.scheme == "http" || url.scheme == "https" {
            guard !links.contains(where: { $0.url == url }) else { return }
            links.append(.init(url: url))
            Task { [weak self] in
                guard let title = await SharedItems.pageTitle(for: url),
                      let self, let index = self.links.firstIndex(where: { $0.url == url }) else { return }
                self.links[index].title = title
            }
        }
    }

    /// One at a time, so a share extension's small memory never holds more than one full-size photo.
    private func readPhotos(_ providers: [NSItemProvider]) async {
        photosUnread = max(0, providers.count - Self.maxPhotos)
        readingPhotos = min(providers.count, Self.maxPhotos)
        for provider in providers.prefix(Self.maxPhotos) {
            defer { readingPhotos -= 1 }
            guard let data = await SharedItems.photoData(from: provider),
                  let photo = await Task.detached(operation: { try? PhotoPreparer.prepare(data) }).value else {
                photosUnread += 1
                continue
            }
            photos.append(photo)
        }
    }
}
