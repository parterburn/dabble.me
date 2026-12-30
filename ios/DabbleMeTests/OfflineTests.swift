import Foundation
import Testing
@testable import DabbleMe

private func blocks(_ texts: String...) -> [DocumentBlock] { texts.map { .paragraph(DocumentRun($0)) } }

private func entry(id: Int = 1, date: String = "2026-12-20", _ document: [DocumentBlock], version: String = "v1",
                   image: String? = nil) -> EntryDetail {
    EntryDetail(id: id, date: date, excerpt: "", imageUrl: image, imageProcessing: false, hashtags: [], updatedAt: "2026-12-20T10:00:00Z",
                bodyText: UnsentEntry.markdown(document), document: document, bodyVersion: version, songs: [],
                webUrl: URL(string: "https://dabble.me/entries/2026/12/20")!, previousEntry: nil, nextEntry: nil)
}

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "offline-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
}

@MainActor
struct UnsentEntriesTests {
    private let root = temporaryFolder()
    private let photo = PreparedPhoto(data: Data("full".utf8), contentType: "image/jpeg", filename: "photo.jpg", thumbnail: Data("small".utf8))

    private func store(account: Int = 1) -> UnsentEntries {
        let store = UnsentEntries(root: root)
        store.use(accountID: account)
        store.fetch = { _ in throw APIError.network("") }
        return store
    }

    private func item(_ text: String = "On the train", date: String = "2026-12-30") -> UnsentEntry {
        UnsentEntry(id: UUID(), date: date, blocks: blocks(text), savedAt: Date(timeIntervalSince1970: 1_000))
    }

    @Test func comesBackAfterTheAppCloses() throws {
        var kept = item()
        kept.photos = ["a"]
        #expect(store().keep(kept, photos: [("a", photo)]))
        let again = store()
        #expect(again.items == [kept])
        #expect(again.photos(of: kept).map(\.photo) == [photo])
        #expect(again.days == ["2026-12-30"])
    }

    @Test func staysWithItsAccount() {
        let mine = store()
        #expect(mine.keep(item()))
        #expect(store(account: 2).items.isEmpty)
        mine.use(accountID: 2)
        #expect(mine.items.isEmpty)
        mine.removeAll() // the other account signs out
        #expect(store().items.count == 1)
        let back = store()
        back.removeAll()
        #expect(store().items.isEmpty)
    }

    @Test func isntKeptSignedOut() {
        #expect(!UnsentEntries(root: root).keep(item()))
    }

    @Test func goesOnceUnderItsOwnKey() async {
        let store = store(), kept = item()
        var sent: [UUID] = []
        store.deliver = { item, _, _ in
            sent.append(item.key)
            return EntryEnvelope(entry: entry(item.blocks), merged: false)
        }
        #expect(store.keep(kept))
        await store.sendAll()
        await store.sendAll()
        #expect(sent == [kept.key])
        #expect(store.items.isEmpty)
    }

    @Test func waitsWithoutAConnectionAndCanStillBeChanged() async {
        let store = store(), kept = item()
        store.deliver = { _, _, _ in throw APIError.network("") }
        #expect(store.keep(kept))
        guard case .waiting = await store.send(kept.id) else { Issue.record("It waits"); return }
        #expect(store.items == [kept])
        #expect(store.hold(kept.id))
    }

    /// Its answer was lost: it may be there, so it can't change until that's known.
    @Test func isntChangedWhenItMayHaveArrived() async {
        let store = store(), kept = item()
        store.deliver = { _, _, _ in throw APIError.unanswered("") }
        #expect(store.keep(kept))
        _ = await store.send(kept.id)
        #expect(store.items.first?.mayHaveArrived == true)
        #expect(!store.hold(kept.id))
        // No connection the next time says nothing about the first.
        store.deliver = { _, _, _ in throw APIError.network("") }
        _ = await store.send(kept.id)
        #expect(store.items.first?.mayHaveArrived == true)
    }

    @Test func aRefusalIsKeptWithItsReasonAndNotSentAgain() async {
        let store = store(), kept = item()
        var tries = 0
        store.deliver = { _, _, _ in
            tries += 1
            throw APIError.server(status: 422, code: "invalid", message: "Too long.")
        }
        #expect(store.keep(kept))
        await store.sendAll()
        await store.sendAll()
        #expect(tries == 1)
        #expect(store.items.first?.problem == "Too long.")
        #expect(store.items.first?.mayHaveArrived == false)
        #expect(store.listed.count == 1)
    }

    @Test func isntSentWhileOpen() async {
        let store = store(), kept = item()
        var tries = 0
        store.deliver = { item, _, _ in
            tries += 1
            return EntryEnvelope(entry: entry(item.blocks), merged: false)
        }
        #expect(store.keep(kept))
        #expect(store.hold(kept.id))
        await store.sendAll()
        #expect(tries == 0)
    }

    @Test func anEditGoesAroundWordsAddedMeanwhile() async {
        let store = store()
        var edit = item(date: "2026-12-20")
        edit.entryID = 1
        edit.baseVersion = "v1"
        edit.baseBlocks = blocks("First")
        edit.blocks = blocks("First, again")
        store.fetch = { _ in entry(blocks("First", "By email"), version: "v2") }
        var saved: [DocumentBlock] = []
        store.deliver = { item, _, _ in
            guard item.baseVersion == "v2" else { throw APIError.server(status: 409, code: "changed", message: "") }
            saved = item.blocks
            return EntryEnvelope(entry: entry(item.blocks), merged: false)
        }
        #expect(store.keep(edit))
        await store.sendAll()
        #expect(saved == blocks("First, again", "By email"))
        #expect(store.items.isEmpty)
    }

    /// The first edit's answer was lost, and a second was made on top of it: never the second first.
    @Test func editsOfAnEntryGoInOrder() async {
        let store = store()
        var first = item("a b"), second = item("a b c")
        first.entryID = 1
        second.entryID = 1
        var sent: [UUID] = []
        store.deliver = { _, _, _ in throw APIError.unanswered("") }
        #expect(store.keep(first))
        _ = await store.send(first.id)
        #expect(store.keep(second))
        guard case .waiting = await store.send(second.id, patience: .seconds(5), onProgress: { _ in }) else { Issue.record("Both wait"); return }
        store.deliver = { item, _, _ in
            sent.append(item.id)
            return EntryEnvelope(entry: entry(item.blocks), merged: false)
        }
        guard case .sent = await store.send(second.id, patience: .seconds(5), onProgress: { _ in }) else { Issue.record("Both go"); return }
        #expect(sent == [first.id, second.id])
    }

    @Test func oneTheServerFailsOnDoesntHoldUpTheRest() async {
        let store = store(), bad = item("Bad", date: "2026-12-28"), good = item("Good")
        store.deliver = { item, _, _ in
            if item.id == bad.id { throw APIError.server(status: 500, code: "", message: "") }
            return EntryEnvelope(entry: entry(item.blocks), merged: false)
        }
        #expect(store.keep(bad))
        #expect(store.keep(good))
        await store.sendAll()
        #expect(store.items.map(\.id) == [bad.id])
    }

    @Test func signingOutWhileOneIsSentLeavesNothing() async {
        let store = store(), kept = item()
        store.deliver = { [root] _, _, _ in
            store.removeAll()
            #expect(!FileManager.default.fileExists(atPath: root.appending(path: "1").path))
            throw APIError.signedOut
        }
        #expect(store.keep(kept))
        await store.sendAll()
        #expect(self.store().items.isEmpty)
    }

    @Test func isntSentAgainForAnotherAccount() async {
        let store = store()
        var edit = item()
        edit.entryID = 1
        edit.baseVersion = "v1"
        edit.baseBlocks = blocks("First")
        var tries = 0
        store.deliver = { _, _, _ in
            tries += 1
            throw APIError.server(status: 409, code: "changed", message: "")
        }
        // Someone else signs in while the entry's looked up.
        store.fetch = { _ in
            store.use(accountID: 2)
            return entry(blocks("First", "By email"), version: "v2")
        }
        #expect(store.keep(edit))
        _ = await store.send(edit.id)
        #expect(tries == 1)
        #expect(store.items.isEmpty)
        #expect(self.store().items.map(\.id) == [edit.id])
    }

    @Test func openedWhileWaitingItsTurnItStays() async {
        let store = store(), kept = item()
        var tries = 0
        store.deliver = { item, _, _ in
            tries += 1
            return EntryEnvelope(entry: entry(item.blocks), merged: false)
        }
        #expect(store.keep(kept))
        guard case .waiting = await store.send(kept.id, mayGo: { false }) else { Issue.record("It stays"); return }
        #expect(tries == 0)
        #expect(store.items == [kept])
    }

    @Test func anEditOfADeletedEntryAsksFirst() async {
        let store = store()
        var edit = item()
        edit.entryID = 9
        store.deliver = { _, _, _ in throw APIError.server(status: 404, code: "not_found", message: "") }
        #expect(store.keep(edit))
        await store.sendAll()
        #expect(store.items.first?.isNew == true)
        #expect(store.items.first?.problem == UnsentEntry.deletedProblem)
        #expect(store.items.first?.blocks == edit.blocks)
    }

    @Test func alreadyThereAndDeletedSinceIsDone() async {
        let store = store()
        store.deliver = { _, _, _ in throw APIError.server(status: 410, code: "already_saved", message: "") }
        #expect(store.keep(item()))
        await store.sendAll()
        #expect(store.items.isEmpty)
    }

    @Test func tellsWhatAFailureMeans() {
        func failure(_ error: Error) -> UnsentEntries.Failure { .init(error) }
        #expect(failure(APIError.network("")).waits && !failure(APIError.network("")).mayHaveArrived)
        #expect(failure(APIError.decoding).mayHaveArrived)
        #expect(failure(CancellationError()).mayHaveArrived)
        #expect(failure(APIError.server(status: 502, code: "", message: "")).mayHaveArrived)
        #expect(failure(APIError.server(status: 429, code: "", message: "")).waits)
        #expect(failure(APIError.server(status: 409, code: "try_again", message: "")).waits)
        #expect(!failure(APIError.server(status: 422, code: "invalid", message: "")).waits)
        #expect(failure(APIError.signedOut).waits)
        #expect(failure(URLError(.notConnectedToInternet)).waits)
    }
}

struct UnsentEntryTests {
    private func edit(_ document: [DocumentBlock], from base: [DocumentBlock]) -> UnsentEntry {
        UnsentEntry(id: UUID(), entryID: 1, baseVersion: "v1", baseBlocks: base, date: "2026-12-20", blocks: document, savedAt: .now)
    }

    @Test func keepsBothWhenTheEntryChangedAnotherWay() {
        let rebased = edit(blocks("Mine"), from: blocks("First")).rebased(on: entry(blocks("Theirs"), version: "v2"))
        #expect(rebased.blocks == blocks("Theirs") + [DocumentBlock(type: .rule, runs: nil)] + blocks("Mine"))
        #expect(rebased.problem == UnsentEntry.changedProblem)
        #expect(rebased.baseVersion == "v2")
    }

    /// A first edit went in after all, and another was made on top of it.
    @Test func anEditOnAnEditNeedsNothing() {
        let rebased = edit(blocks("Third"), from: blocks("Second")).rebased(on: entry(blocks("Second"), version: "v2"))
        #expect(rebased.blocks == blocks("Third"))
        #expect(rebased.problem == nil)
    }

    @Test func readsAsMarkdown() {
        let document = [
            DocumentBlock(type: .paragraph, runs: [DocumentRun("Hi "), DocumentRun("there ", bold: true), DocumentRun("2*2")]),
            DocumentBlock(type: .bullet, runs: [DocumentRun("One")]), DocumentBlock(type: .number, runs: [DocumentRun("Two")]),
            DocumentBlock(type: .rule, runs: nil),
            DocumentBlock(type: .paragraph, runs: [DocumentRun("site", link: "https://example.com")]),
        ]
        #expect(UnsentEntry.markdown(document) == "Hi **there** 2\\*2\n\n- One\n1. Two\n\n* * *\n\n[site](https://example.com)")
    }

    @Test func aPhotoAloneSaysSo() {
        var item = UnsentEntry(id: UUID(), date: "2026-12-20", blocks: [], savedAt: .now)
        item.photos = ["a", "b"]
        #expect(item.excerpt == "2 photos")
    }
}

struct OfflineJournalTests {
    private func journal() throws -> OfflineJournal {
        let me = """
        {"id":1,"email":"a@example.com","first_name":"A","plan":"PRO","is_pro":true,"timezone":null,"today":"2026-12-29","entry_count":3,
        "can_write":true,"can_add_photos":true,"can_edit":true,"can_search":true,"settings_url":"https://dabble.me/settings",
        "security_url":"https://dabble.me/security"}
        """
        let entries = [entry(id: 3, date: "2026-12-29", blocks("Third")), entry(id: 2, date: "2026-12-02", blocks("Second")),
                       entry(id: 1, date: "2026-11-30", blocks("First"))]
        return OfflineJournal(savedAt: Date(timeIntervalSince1970: 1_000), me: try APIClient.decoder.decode(Me.self, from: Data(me.utf8)),
                              today: TodaySummary(date: "2026-12-29", entry: entries[0], onThisDay: [entries[2].summary], onThisDayAvailable: true,
                                                  prompt: "Well?", entriesThisYear: 3),
                              since: "2026-11-28", entries: entries)
    }

    @Test func comesBackAsItWasKept() throws {
        let folder = temporaryFolder()
        let kept = try journal()
        kept.save(to: folder)
        let loaded = try #require(OfflineJournal.load(from: folder))
        #expect(loaded.entries == kept.entries)
        #expect(loaded.me == kept.me)
        #expect(loaded.today.onThisDay == kept.today.onThisDay)
        OfflineJournal.clear(folder)
        #expect(OfflineJournal.load(from: folder) == nil)
    }

    @Test func hasOnlyItsOwnMonths() throws {
        let journal = try journal()
        #expect(journal.months == [MonthCount(year: 2026, month: 12, count: 2), MonthCount(year: 2026, month: 11, count: 1)])
        #expect(journal.monthEntries["2026-12"]?.map(\.id) == [3, 2])
    }

    @Test func knowsTheDaysWritten() throws {
        var journal = try journal()
        #expect(journal.knownWrittenDays == ["2026-11-30", "2026-12-02", "2026-12-29"])
        // Its own entries say it for the days it covers (the 15th's has been deleted since).
        journal.writtenDays = ["2026-01-05", "2026-12-02", "2026-12-15"]
        #expect(journal.knownWrittenDays == ["2026-01-05", "2026-11-30", "2026-12-02", "2026-12-29"])
    }

    @Test func agreesWithTodayAsLoaded() throws {
        var journal = try journal()
        // Deleted on the website since the entries were fetched.
        journal.loaded(journal.today.withoutEntry)
        #expect(journal.entries.map(\.id) == [2, 1])
        // Then written again.
        let written = entry(id: 4, date: "2026-12-29", blocks("Fourth"))
        journal.loaded(TodaySummary(date: "2026-12-29", entry: written, onThisDay: [], onThisDayAvailable: true, prompt: nil, entriesThisYear: 3))
        #expect(journal.entries.map(\.id) == [4, 2, 1])
        journal.remove(entry: 4)
        #expect(journal.entries.map(\.id) == [2, 1] && journal.today.entry == nil)
    }

    @Test func todayMovesOnWithTheDate() throws {
        let journal = try journal()
        #expect(journal.today(on: "2026-12-29").entry?.id == 3)
        let next = journal.today(on: "2026-12-30")
        #expect(next.entry == nil && next.onThisDay.isEmpty && next.entriesThisYear == 3)
        #expect(journal.today(on: "2027-01-01").entriesThisYear == nil)
    }

    @Test func stepsThroughItsDaysOnly() throws {
        let journal = try journal()
        let written = try #require(JournalDay("2026-12-02")), empty = try #require(JournalDay("2026-12-10"))
        let tooFar = try #require(JournalDay("2026-11-01"))
        #expect(journal.day(written)?.entry?.id == 2)
        let blank = try #require(journal.day(empty))
        #expect(blank.entry == nil && blank.previousEntry?.id == 2 && blank.nextEntry?.id == 3)
        #expect(journal.day(tooFar) == nil)
    }

    @Test func aPhotoIsTheSameAtAnySize() throws {
        let large = try #require(URL(string: "https://dabble.me/cdn-cgi/image/quality=100/uploads/a.jpg?expires=1&sig=x"))
        let small = try #require(URL(string: "https://dabble.me/cdn-cgi/image/width=1000,quality=85,fit=cover/uploads/a.jpg"))
        let other = try #require(URL(string: "https://dabble.me/cdn-cgi/image/quality=100/uploads/b.jpg"))
        #expect(OfflineJournal.photoName(for: large) == OfflineJournal.photoName(for: small))
        #expect(OfflineJournal.photoName(for: large) != OfflineJournal.photoName(for: other))
    }
}
