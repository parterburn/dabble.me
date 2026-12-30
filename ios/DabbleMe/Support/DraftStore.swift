import Foundation

/// Unsaved entries, so writing survives the app closing or crashing. Kept on this device only,
/// with complete file protection (unreadable while the phone is locked), and cleared on save,
/// discard, or sign out. Each belongs to the account that wrote it, in a folder of its own: a
/// session the server ends leaves it there for that account's return, and nobody else's. A draft keeps its photos too: the prepared JPEGs (already downscaled,
/// with no location) in a folder beside it, and whether the entry's own photo was removed.
enum DraftStore {
    struct Draft: Codable, Equatable {
        var blocks: [DocumentBlock]
        /// The words as they were typed (`RichText.typedRuns`), blank lines and empty list items
        /// included: what's put back, so a template's unfilled places aren't lost with the app
        /// closing. (Drafts kept before this have only their blocks.)
        var typed: [DocumentRun]?
        /// YYYY-MM-DD for new entries.
        var date: String?
        var savedAt: Date
        /// The photos added, in order: names of files in the draft's photo folder (`savePhotos`).
        var photos: [String]? = nil
        /// Editing: the entry's own photo was removed.
        var removesPhoto: Bool? = nil
    }

    /// Nil before it's known whose it would be (just signed in, the account still loading): no
    /// draft is found or kept without that.
    static func key(forEntry id: Int?, account: Int?) -> String? {
        account.map { "\($0)/" + (id.map { "entry-\($0)" } ?? "new") }
    }

    static func load(_ key: String?) -> Draft? {
        guard let key, let data = try? Data(contentsOf: url(for: key)) else { return nil }
        return try? JSONDecoder().decode(Draft.self, from: data)
    }

    static func save(_ draft: Draft, key: String) {
        guard let data = try? JSONEncoder().encode(draft) else { return }
        let file = url(for: key)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtection])
    }

    static func clear(_ key: String?) {
        guard let key else { return }
        try? FileManager.default.removeItem(at: url(for: key))
        try? FileManager.default.removeItem(at: photoDirectory(for: key))
    }

    /// Keeps these photos with the draft: each written once (a file already there is left as it
    /// is), and any no longer among them removed.
    static func savePhotos(_ photos: [(name: String, photo: PreparedPhoto)], key: String) {
        let folder = photoDirectory(for: key)
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var kept: Set<String> = []
        for (name, photo) in photos {
            let full = folder.appending(path: "\(name).jpg"), thumb = folder.appending(path: "\(name)-thumb.jpg")
            kept.formUnion([full.lastPathComponent, thumb.lastPathComponent])
            if !fileManager.fileExists(atPath: full.path) { try? photo.data.write(to: full, options: [.atomic, .completeFileProtection]) }
            if !fileManager.fileExists(atPath: thumb.path) { try? photo.thumbnail.write(to: thumb, options: [.atomic, .completeFileProtection]) }
        }
        for file in (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [] where !kept.contains(file) {
            try? fileManager.removeItem(at: folder.appending(path: file))
        }
        if photos.isEmpty { try? fileManager.removeItem(at: folder) }
    }

    /// The draft's photos, in order; any whose files are gone are left out.
    static func loadPhotos(_ names: [String], key: String) -> [(name: String, photo: PreparedPhoto)] {
        let folder = photoDirectory(for: key)
        return names.compactMap { name in
            guard let data = try? Data(contentsOf: folder.appending(path: "\(name).jpg")),
                  let thumbnail = try? Data(contentsOf: folder.appending(path: "\(name)-thumb.jpg")) else { return nil }
            return (name, PreparedPhoto(data: data, contentType: "image/jpeg", filename: "photo.jpg", thumbnail: thumbnail))
        }
    }

    /// Signing out: this account's go, and any that aren't known to be anyone's.
    static func clearAll(account: Int?) {
        if let account { try? FileManager.default.removeItem(at: folder(of: account)) }
        for file in unowned() { try? FileManager.default.removeItem(at: file) }
    }

    /// Drafts kept before they had an account's folder go into `account`'s. (Not over one that's
    /// there already, which is newer.) With no account to give them to, they're deleted.
    static func settleUnowned(account: Int?) {
        let files = unowned()
        guard !files.isEmpty else { return }
        guard let account else { return files.forEach { try? FileManager.default.removeItem(at: $0) } }
        let folder = folder(of: account)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The photos before the words that name them.
        for file in files.sorted(by: { $0.pathExtension < $1.pathExtension }) {
            try? FileManager.default.moveItem(at: file, to: folder.appending(path: file.lastPathComponent))
        }
    }

    /// Drafts beside the accounts' folders, not in one: "new.json", "entry-12-photos".
    private static func unowned() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { Int($0.lastPathComponent) == nil }
    }

    static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "Drafts", directoryHint: .isDirectory)
    }

    private static func folder(of account: Int) -> URL {
        directory.appending(path: String(account), directoryHint: .isDirectory)
    }

    private static func url(for key: String) -> URL {
        directory.appending(path: "\(key).json")
    }

    private static func photoDirectory(for key: String) -> URL {
        directory.appending(path: "\(key)-photos", directoryHint: .isDirectory)
    }
}
