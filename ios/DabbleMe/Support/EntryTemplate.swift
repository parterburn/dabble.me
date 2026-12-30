import Foundation
import SwiftUI // (AttributedString's underline, in the preview)

/// One of the writer's templates (Settings → Entry Templates): a name, and the headings or
/// questions an entry can start from, formatted as an entry is. `library` is the key of the
/// library template it was added from, if any.
struct SavedTemplate: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var runs: [DocumentRun]
    var library: String?

    /// A new one, with an id of its own.
    static func new(name: String, runs: [DocumentRun], library: String? = nil) -> SavedTemplate {
        SavedTemplate(id: EntryTemplate.newID(), name: name, runs: runs, library: library)
    }
}

/// The writer's templates (Settings → Entry Templates). Kept on this device and on the account
/// (`AccountSettings`). They come with PRO: a Free account's are kept, on both, and not offered
/// (`offered`). A new entry's empty page offers the one used last in a row over the bar
/// (with two or more, a menu picks another); a held Write button on Today starts an entry with
/// the one used last.
enum EntryTemplate {
    static let listKey = "templates.list"
    static let lastUsedKey = "templates.lastUsed"
    /// The template the reminder emails offer to start from (Settings → Entry Templates).
    static let reminderKey = "templates.reminder"
    static let syncedKey = "templates.synced"
    /// The list as the account last refused it (too long), so it isn't sent again unchanged.
    static let refusedKey = "templates.refused"
    static let needsProKey = "templates.needsPro"
    /// Where builds before several templates kept the one template.
    static let runsKey = "template.runs"
    /// Where builds before 87 kept it, without its blank lines.
    static let blocksKey = "template.blocks"
    /// Where builds before "Swipe →" kept "Start New Entries with It", now gone. Only ever cleared.
    static let legacyAutoKey = "template.auto"
    /// The name of a template made before templates had names.
    static let defaultName = "My Template"
    /// The id of that template (the account's too, for one an older build saved).
    static let legacyID = "template"
    /// How many can be added here (the account takes a few more, so a list merged with ones
    /// added elsewhere is never cut).
    static let maxTemplates = 20
    /// The account's limits: one template's characters, and all of them together.
    static let maxCharacters = 10_000
    static let maxTotalCharacters = 50_000
    /// Posted when the list is stored (here, or by a sync), so a page showing it can redraw.
    static let didChange = Notification.Name("DabbleMeEntryTemplatesDidChange")

    /// The writer's templates, in their order.
    static var templates: [SavedTemplate] {
        get {
            #if DEBUG
            // UI tests: `-DabbleDebugTemplate "words"` is the template for that launch ("One|Two": several, named so).
            if let words = UserDefaults.standard.string(forKey: "DabbleDebugTemplate"), !words.isEmpty {
                let several = words.split(separator: "|").map(String.init)
                if several.count > 1 { return several.map { SavedTemplate(id: $0, name: $0, runs: [DocumentRun($0, bold: true)]) } }
                return [SavedTemplate(id: legacyID, name: defaultName, runs: [DocumentRun(words, bold: true)])]
            }
            #endif
            return storedTemplates
        }
        set {
            // One made here counts as known from now: if it reached the account but the reply
            // was lost, and it's deleted here before the next sync, the account's copy is a
            // deletion to send, not one "added elsewhere" to bring back.
            let before = Set(storedTemplates.map(\.id))
            let made = newValue.map(\.id).filter { !before.contains($0) }
            if !made.isEmpty { syncedIDs.formUnion(made) }
            let defaults = UserDefaults.standard
            defaults.removeObject(forKey: runsKey)
            defaults.removeObject(forKey: blocksKey)
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: listKey)
            }
            if let reminder = reminderID, !newValue.contains(where: { $0.id == reminder }) { reminderID = nil }
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    /// Whether the account that's signed in is Free, as last heard: false until it's known,
    /// and again on signing out.
    static var needsPro: Bool {
        get { UserDefaults.standard.bool(forKey: needsProKey) }
        set { UserDefaults.standard.set(newValue, forKey: needsProKey) }
    }

    /// The templates an entry can start from: those with words, and none on a Free account.
    static var offered: [SavedTemplate] {
        #if DEBUG
        // (UI tests: a template given at launch is offered whatever the account.)
        if UserDefaults.standard.string(forKey: "DabbleDebugTemplate") != nil { return templates.filter { !$0.runs.isEmpty } }
        #endif
        return needsPro ? [] : templates.filter { !$0.runs.isEmpty }
    }

    /// The templates as kept on this phone (also on the account: `AccountSettings`), including
    /// the one template an earlier build kept.
    static var storedTemplates: [SavedTemplate] {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: listKey), let list = try? JSONDecoder().decode([SavedTemplate].self, from: data) {
            return list
        }
        let runs = legacyRuns
        return runs.isEmpty ? [] : [SavedTemplate(id: legacyID, name: defaultName, runs: runs)]
    }

    /// The ids in the account's list when this phone last had it (sent or fetched), plus any made
    /// here since: one the account has that isn't among them was added elsewhere.
    static var syncedIDs: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: syncedKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: syncedKey) }
    }

    static func markRefused(_ list: [SavedTemplate]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: refusedKey)
    }

    /// The account refused this very list (too long): it isn't sent again until it changes.
    static func isRefused(_ list: [SavedTemplate]) -> Bool {
        guard let data = UserDefaults.standard.data(forKey: refusedKey),
              let refused = try? JSONDecoder().decode([SavedTemplate].self, from: data) else { return false }
        return refused == list
    }

    /// Characters in a template's words, as the account counts them.
    static func characters(_ runs: [DocumentRun]) -> Int {
        runs.reduce(0) { $0 + $1.text.unicodeScalars.count }
    }

    /// Whether the list is past what the account keeps.
    static func isTooLong(_ list: [SavedTemplate]) -> Bool {
        list.contains { characters($0.runs) > maxCharacters }
            || list.reduce(0) { $0 + characters($1.runs) } > maxTotalCharacters
    }

    /// Whether the list is kept here yet (false: nothing, or only an earlier build's one template).
    static var hasList: Bool {
        UserDefaults.standard.data(forKey: listKey) != nil
    }

    /// The one template earlier builds kept.
    private static var legacyRuns: [DocumentRun] {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: runsKey), let runs = try? JSONDecoder().decode([DocumentRun].self, from: data) { return runs }
        if let data = defaults.data(forKey: blocksKey), let blocks = try? JSONDecoder().decode([DocumentBlock].self, from: data) {
            return RichText.typedRuns(from: RichText.attributedString(from: blocks, style: .journal))
        }
        return []
    }

    /// The template the empty page shows and a swipe puts in: the one used last, or the first.
    static var preferred: SavedTemplate? {
        let list = offered
        let last = UserDefaults.standard.string(forKey: lastUsedKey)
        return list.first { $0.id == last } ?? list.first
    }

    /// Put in an entry: it's the one the next empty page shows.
    static func markUsed(_ template: SavedTemplate) {
        UserDefaults.standard.set(template.id, forKey: lastUsedKey)
    }

    static var reminderID: String? {
        get { UserDefaults.standard.string(forKey: reminderKey) }
        set {
            if let newValue { UserDefaults.standard.set(newValue, forKey: reminderKey) } else { UserDefaults.standard.removeObject(forKey: reminderKey) }
        }
    }

    static func newID() -> String {
        let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String((0..<12).map { _ in letters.randomElement()! })
    }

    /// The template as a new entry's empty page shows it: its words and formatting, without the
    /// blank lines and empty list items left for writing, so a few lines show as much of it as
    /// they can.
    static func preview(_ runs: [DocumentRun]) -> AttributedString {
        // Each line as its pieces of formatted text.
        var lines: [[DocumentRun]] = [[]]
        for run in runs {
            for (index, piece) in run.text.components(separatedBy: "\n").enumerated() {
                if index > 0 { lines.append([]) }
                if !piece.isEmpty {
                    var part = run
                    part.text = piece
                    lines[lines.count - 1].append(part)
                }
            }
        }
        // A line with no words of its own (blank, or a bare "•" or "1.") is room to write.
        let kept = lines.filter { !isRoomToWrite($0.map(\.text).joined()) }
        var preview = AttributedString()
        for (index, line) in kept.enumerated() {
            if index > 0 { preview.append(AttributedString("\n")) }
            for run in line {
                var part = AttributedString(run.text)
                var intent: InlinePresentationIntent = []
                if run.isBold { intent.insert(.stronglyEmphasized) }
                if run.isItalic { intent.insert(.emphasized) }
                if !intent.isEmpty { part.inlinePresentationIntent = intent }
                if run.isUnderlined { part.underlineStyle = .single }
                preview.append(part)
            }
        }
        return preview
    }

    /// The template's words on one line, for a list row.
    static func summary(_ runs: [DocumentRun]) -> String {
        String(preview(runs).characters).split(separator: "\n").joined(separator: " · ")
    }

    /// Its headings (the lines that are all bold) on one line, "One win · One point of tension";
    /// a template without any is summed up by all its words, as `summary`.
    static func headings(_ runs: [DocumentRun]) -> String {
        var lines: [(text: String, bold: Bool)] = [("", true)]
        for run in runs {
            let parts = run.text.split(separator: "\n", omittingEmptySubsequences: false)
            for (index, part) in parts.enumerated() {
                if index > 0 { lines.append(("", true)) }
                if !part.trimmingCharacters(in: .whitespaces).isEmpty {
                    lines[lines.count - 1].text += part
                    if run.bold != true { lines[lines.count - 1].bold = false }
                }
            }
        }
        let headings = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty && $0.bold }
            .map { $0.text.trimmingCharacters(in: .whitespaces) }
        return headings.isEmpty ? summary(runs) : headings.joined(separator: " · ")
    }

    /// A line with nothing of its own: blank, or only a list's marker ("•", "-", "*", "1.", "2)").
    /// A line of other figures or symbols ("1-10", "2025") is words.
    private static func isRoomToWrite(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || ["•", "-", "*"].contains(trimmed) { return true }
        guard let last = trimmed.last, last == "." || last == ")" else { return false }
        let number = trimmed.dropLast()
        return !number.isEmpty && number.allSatisfy(\.isASCII) && number.allSatisfy(\.isNumber)
    }

    /// Signing out: the next account doesn't inherit them (this one's come back from the account).
    /// (Not `needsPro`: another account's are cleared once this one, and its plan, has loaded.)
    static func clear() {
        for key in [listKey, lastUsedKey, reminderKey, syncedKey, refusedKey, runsKey, blocksKey, legacyAutoKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
