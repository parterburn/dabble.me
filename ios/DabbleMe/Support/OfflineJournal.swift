import CryptoKit
import Foundation

/// The last month of the journal as it was last loaded, for reading without a connection: the
/// entries in full, Today, and the account. Kept on this device only, unreadable while it's locked
/// (complete file protection), left out of backups, and gone at sign-out. The rest of the journal
/// isn't kept.
struct OfflineJournal: Codable, Sendable {
    var savedAt: Date
    var me: Me
    var today: TodaySummary
    /// The first day it covers (YYYY-MM-DD).
    var since: String
    /// Newest first.
    var entries: [EntryDetail]
    /// The days written this year (YYYY-MM-DD), as last fetched: for Today's five dots and what
    /// they open. (Nil until they've been fetched once.)
    var writtenDays: [String]?

    static let message = "You're offline. This is the last month, kept on this iPhone."

    /// The Journal's months, with only what's here in them.
    var months: [MonthCount] {
        Dictionary(grouping: entries.compactMap(\.day), by: \.monthKey)
            .compactMap { MonthCount(key: $0.key, count: $0.value.count) }
            .sorted { $0.key > $1.key }
    }

    var monthEntries: [String: [EntrySummary]] {
        Dictionary(grouping: entries.map(\.summary)) { String($0.date.prefix(7)) }
    }

    /// The days known to be written: those fetched, and by its own entries for the days it covers.
    var knownWrittenDays: [String] {
        Set((writtenDays ?? []).filter { $0 < since } + entries.map(\.date)).sorted()
    }

    /// Today as just loaded, which its entry here has to agree with: the rest may have been
    /// fetched a while before.
    mutating func loaded(_ today: TodaySummary) {
        self.today = today
        guard let entry = today.entry else { return entries.removeAll { $0.date == today.date } }
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: entries.firstIndex { $0.date <= entry.date } ?? entries.endIndex)
    }

    /// Deleted from the journal: gone from here too.
    mutating func remove(entry id: Int) {
        entries.removeAll { $0.id == id }
        if today.entry?.id == id { today = today.withoutEntry }
    }

    func entry(id: Int) -> EntryDetail? {
        entries.first { $0.id == id } ?? (today.entry?.id == id ? today.entry : nil)
    }

    /// Today on `date`: as it was kept, or, if that was another day, what's known of this one.
    func today(on date: String) -> TodaySummary {
        guard today.date != date else { return today }
        let sameYear = today.date.prefix(4) == date.prefix(4)
        return TodaySummary(date: date, entry: entries.first { $0.date == date }, onThisDay: [], onThisDayAvailable: false,
                            prompt: today.prompt, entriesThisYear: sameYear ? today.entriesThisYear : nil)
    }

    /// A day it covers, for an open entry's arrows (nil for one it doesn't).
    func day(_ day: JournalDay) -> DayPage? {
        guard day.iso >= since else { return nil }
        let entry = entries.first { $0.date == day.iso }
        let earlier = entries.first { $0.date < day.iso }, later = entries.last { $0.date > day.iso }
        return DayPage(date: day.iso, entry: entry,
                       previousEntry: entry == nil ? earlier.map { EntryNeighbour(id: $0.id, date: $0.date) } : nil,
                       nextEntry: entry == nil ? later.map { EntryNeighbour(id: $0.id, date: $0.date) } : nil,
                       // (Available, with none: no line about them, nor about PRO.)
                       sameDay: SameDayEntries(available: true, count: 0, entries: []))
    }

    // MARK: - On disk

    static let directory = URL.applicationSupportDirectory.appending(path: "Offline", directoryHint: .isDirectory)

    static func load(from directory: URL = directory) -> OfflineJournal? {
        guard let data = try? Data(contentsOf: directory.appending(path: "journal.json")) else { return nil }
        return try? JSONDecoder().decode(OfflineJournal.self, from: data)
    }

    func save(to directory: URL = directory) {
        guard let data = try? JSONEncoder().encode(self), Self.makeDirectory(directory) else { return }
        try? data.write(to: directory.appending(path: "journal.json"), options: [.atomic, .completeFileProtection])
    }

    static func clear(_ directory: URL = directory) {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Not in backups: it's a copy, and dabble.me has the journal.
    private static func makeDirectory(_ directory: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            #if canImport(UIKit)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var directory = directory
            try directory.setResourceValues(values)
            #endif
            return true
        } catch {
            return false
        }
    }

    // MARK: - Photos

    /// The entries' photos at the size the Journal shows them, a file each.
    private static func photoDirectory(in directory: URL) -> URL {
        directory.appending(path: "photos", directoryHint: .isDirectory)
    }

    /// A photo's file name, the same whatever size it's asked for in.
    static func photoName(for url: URL) -> String {
        // (Without its signature, which changes each time the link is made.)
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.query = nil
        let original = (parts?.string ?? url.absoluteString).replacingOccurrences(of: #"/cdn-cgi/image/[^/]+/"#, with: "/", options: .regularExpression)
        return SHA256.hash(data: Data(original.utf8)).map { String(format: "%02x", $0) }.joined() + ".photo"
    }

    static func photo(for url: URL, in directory: URL = directory) -> Data? {
        try? Data(contentsOf: photoDirectory(in: directory).appending(path: photoName(for: url)))
    }

    /// Fetches the photos that aren't here yet (not in Low Data Mode), and drops the ones no
    /// longer among them.
    static func keepPhotos(_ urls: [URL], in directory: URL = directory) async {
        let folder = photoDirectory(in: directory)
        let names = Set(urls.map(photoName))
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !names.contains(file) {
            try? FileManager.default.removeItem(at: folder.appending(path: file))
        }
        for url in urls {
            let file = folder.appending(path: photoName(for: url))
            guard !FileManager.default.fileExists(atPath: file.path) else { continue }
            var request = URLRequest(url: url)
            request.allowsConstrainedNetworkAccess = false
            guard let (data, response) = try? await APIClient.uncached.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  // Signed out meanwhile: nothing's written after that.
                  !Task.isCancelled, FileManager.default.fileExists(atPath: directory.path) else { continue }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file, options: [.atomic, .completeFileProtection])
        }
    }
}
