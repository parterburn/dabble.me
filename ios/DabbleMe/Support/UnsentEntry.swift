import Foundation

/// An entry (or an edit to one) saved on this iPhone and still to reach dabble.me. Made at every
/// save, before anything's sent, so the words are kept whatever happens to the connection, and gone
/// once the server has them.
struct UnsentEntry: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    /// The `client_key` the save goes under: sent again with it, the server adds nothing twice.
    /// New whenever the words are changed, or it would take the change for the save it has.
    var key = UUID()
    /// Editing: the entry, and what it said when the edit began (`EntryDetail.bodyVersion`, and
    /// its blocks). Nil for a new entry, which joins the day's entry if there is one by then.
    var entryID: Int?
    var baseVersion: String?
    var baseBlocks: [DocumentBlock]?
    /// The entry's day (YYYY-MM-DD).
    var date: String
    var blocks: [DocumentBlock]
    /// The words as they were typed (see `DraftStore.Draft`), for opening it again.
    var typed: [DocumentRun]?
    /// Its photos, by name, in the item's folder.
    var photos: [String] = []
    var savedAt: Date
    /// It was sent and no answer came back, so it may be on dabble.me already. Until that's known
    /// it can't be changed: the server would take the change for the same save, and skip it.
    var mayHaveArrived = false
    /// Why it isn't being sent: something for the writer to look at first.
    var problem: String?

    var isNew: Bool { entryID == nil }
    var day: JournalDay? { JournalDay(date) }
    /// Can be opened and changed.
    var canEdit: Bool { !mayHaveArrived }

    /// A line of it, for the row that says it's waiting.
    var excerpt: String {
        let words = blocks.filter { $0.type != .rule }.map { ($0.runs ?? []).map(\.text).joined() }.joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if words.isEmpty { return photos.count == 1 ? "Photo" : "\(photos.count) photos" }
        return words
    }

    var plainText: String { RichText.segments(for: blocks).map(\.text).joined() }

    static let changedProblem = "This entry was changed somewhere else too. Both versions are here: keep what you want, then save."
    static let addedProblem = "More was added to this entry somewhere else. It's at the end now: check it, then save."
    static let deletedProblem = "This entry was deleted somewhere else. Save to add it back, or delete it here too."

    /// The entry on dabble.me isn't the one this edit began from. Words only added to the end of it
    /// since (an email reply, something said to Siri) go on the end of the edit, and it can be sent.
    /// Anything else isn't guessed at: the entry as it is now, a divider, and all that was
    /// written here, for the writer to sort out.
    func rebased(on current: EntryDetail) -> UnsentEntry {
        var rebased = self
        let now = current.document ?? []
        rebased.baseVersion = current.bodyVersion
        rebased.baseBlocks = now
        if now == blocks { return rebased }
        rebased.typed = nil
        if let baseBlocks, now.starts(with: baseBlocks), !baseBlocks.isEmpty, current.documentSimplified != true {
            rebased.blocks = blocks + now.dropFirst(baseBlocks.count)
        } else {
            rebased.blocks = now + (now.isEmpty || blocks.isEmpty ? [] : [DocumentBlock(type: .rule, runs: nil)]) + blocks
            rebased.problem = Self.changedProblem
        }
        return rebased
    }

    /// The entry it edited is gone: what was written, as a new entry, if the writer says so.
    func withoutItsEntry() -> UnsentEntry {
        var item = self
        item.entryID = nil
        item.baseVersion = nil
        item.baseBlocks = nil
        item.problem = Self.deletedProblem
        return item
    }

    /// The entry as it'll read once this edit has gone in.
    func applied(to entry: EntryDetail) -> EntryDetail {
        var entry = entry
        entry.document = blocks
        entry.bodyText = Self.markdown(blocks)
        entry.excerpt = String(excerpt.prefix(200))
        return entry
    }

    /// Blocks as the light Markdown the server's previews are in.
    static func markdown(_ blocks: [DocumentBlock]) -> String {
        let numbers = RichText.listNumbers(for: blocks)
        var text = ""
        for (index, block) in blocks.enumerated() {
            if index > 0 { text += block.type.isList && blocks[index - 1].type.isList ? "\n" : "\n\n" }
            let indent = String(repeating: "    ", count: block.depth)
            switch block.type {
            case .rule:
                text += "* * *"
                continue
            case .bullet: text += indent + "- "
            case .number: text += "\(indent)\(numbers[index]). "
            case .paragraph: break
            }
            text += (block.runs ?? []).map(markdown).joined()
        }
        return text
    }

    private static func markdown(_ run: DocumentRun) -> String {
        let words = run.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let range = run.text.range(of: words) else { return run.text }
        var marked = words.replacingOccurrences(of: "*", with: "\\*")
        if run.isItalic { marked = "*\(marked)*" }
        if run.isBold { marked = "**\(marked)**" }
        if let link = run.link { marked = "[\(marked)](\(link))" }
        // Marks go against the words, never against a space.
        return run.text[..<range.lowerBound] + marked + run.text[range.upperBound...]
    }
}

/// The files behind the entries still to be sent: a folder for each, in one for each account, on
/// this device only and unreadable while it's locked (complete file protection), as drafts are.
struct UnsentFiles: Sendable {
    let directory: URL

    static let root = URL.applicationSupportDirectory.appending(path: "Unsent", directoryHint: .isDirectory)

    init(accountID: Int, root: URL = Self.root) {
        directory = root.appending(path: String(accountID), directoryHint: .isDirectory)
    }

    /// All of them, oldest first, and whether that's really all: a file that's there and can't be
    /// read (the phone is locked) means it isn't.
    func load() -> (items: [UnsentEntry], isComplete: Bool) {
        guard FileManager.default.fileExists(atPath: directory.path) else { return ([], true) }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return ([], false) }
        var items: [UnsentEntry] = []
        var isComplete = true
        for name in names {
            let file = directory.appending(path: name).appending(path: "entry.json")
            // (A folder without one: a save cut off before its words were in, still in the draft.)
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            if let data = try? Data(contentsOf: file), let item = try? JSONDecoder().decode(UnsentEntry.self, from: data) {
                items.append(item)
            } else {
                isComplete = false
            }
        }
        return (items.sorted { $0.savedAt < $1.savedAt }, isComplete)
    }

    /// `dropsOthers`: photos no longer among its own go.
    /// The photos first: once the words are there, so is everything they need.
    func save(_ item: UnsentEntry, photos: [(name: String, photo: PreparedPhoto)]? = nil, dropsOthers: Bool = true) throws {
        let folder = folder(for: item.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, photo) in photos ?? [] {
            let full = folder.appending(path: "\(name).jpg"), thumb = folder.appending(path: "\(name)-thumb.jpg")
            if !FileManager.default.fileExists(atPath: full.path) { try photo.data.write(to: full, options: Self.protected) }
            if !FileManager.default.fileExists(atPath: thumb.path) { try photo.thumbnail.write(to: thumb, options: Self.protected) }
        }
        try JSONEncoder().encode(item).write(to: folder.appending(path: "entry.json"), options: Self.protected)
        guard photos != nil, dropsOthers else { return }
        let kept = Set(item.photos.flatMap { ["\($0).jpg", "\($0)-thumb.jpg"] } + ["entry.json"])
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !kept.contains(file) {
            try? FileManager.default.removeItem(at: folder.appending(path: file))
        }
    }

    /// Its photos, in order. Throws if any can't be read: it's never sent without one.
    func photos(of item: UnsentEntry) throws -> [(name: String, photo: PreparedPhoto)] {
        let folder = folder(for: item.id)
        return try item.photos.map { name in
            (name, PreparedPhoto(data: try Data(contentsOf: folder.appending(path: "\(name).jpg")), contentType: "image/jpeg",
                                 filename: "photo.jpg", thumbnail: try Data(contentsOf: folder.appending(path: "\(name)-thumb.jpg"))))
        }
    }

    func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder(for: id))
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func folder(for id: UUID) -> URL {
        directory.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    private static let protected: Data.WritingOptions = [.atomic, .completeFileProtection]
}

extension EntrySummary {
    /// The row as it'll be once the edit has gone in.
    func showing(_ edit: UnsentEntry) -> EntrySummary {
        EntrySummary(id: id, date: date, excerpt: String(edit.excerpt.prefix(200)), imageUrl: imageUrl, imageProcessing: imageProcessing,
                     hashtags: hashtags, updatedAt: updatedAt, previewText: UnsentEntry.markdown(edit.blocks), yearsAgo: yearsAgo,
                     datedHashtags: datedHashtags, songs: songs, previewTruncated: false)
    }
}
