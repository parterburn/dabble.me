import AppIntents
import CoreTransferable
import Foundation
import UIKit

// Siri and Shortcuts: write to the journal by voice, and let Siri see the entry that's open
// (so "reflect on this" or "share this entry" work while reading it).
//
// Conforming to `ToolIntent` (the extensions at the bottom) makes an intent a tool Siri AI can
// call from a natural request ("add to my journal: great day at the lake"). It's the Siri AI
// Developer Preview (iOS 27.3): it works in Xcode and internal TestFlight builds only, and the
// system ignores it in App Store and external TestFlight builds, where the App Shortcuts phrases
// below do the job. While a tool intent exists, Siri (preview) stops using the App Shortcuts
// phrases; Spotlight and the Action button keep them.
//
// Nothing here goes into Spotlight: no IndexedEntity, no CSSearchableIndex, and the open entry's
// NSUserActivity is kept out of search and predictions. Siri finds an entry only because it's on
// screen, or by asking the server (the entity query), never from an index iOS keeps.

/// The app's model, for intents that run in the app's own process (iOS starts the app, in the
/// background, to run them). Set when the app starts, as `NotificationRouter`'s is.
@MainActor
enum SiriBridge {
    static weak var model: AppModel?
    /// The entry open on screen (`EntryDetailView`), the one entry Siri may read with the app's
    /// Face ID lock on, and only while the app is in front and unlocked.
    static var onScreenEntryID: Int?

    /// The signed-in app, or the error Siri says.
    static func signedInModel() throws -> AppModel {
        guard let model, model.isSignedIn else { throw SiriError.signedOut }
        return model
    }

    /// Entries by id, from the server (the one on screen, or one Shortcuts kept).
    static func entries(ids: [Int]) async throws -> [JournalEntryEntity] {
        let model = try signedInModel()
        var allowed = Array(ids.prefix(10))
        // Behind Face ID, a saved shortcut can't read an entry: only the one open and unlocked.
        if model.lock.isEnabled {
            let inFront = UIApplication.shared.applicationState == .active && !model.lock.isLocked
            allowed = allowed.filter { inFront && $0 == onScreenEntryID }
            if allowed.isEmpty { throw SiriError.locked }
        }
        var found: [JournalEntryEntity] = []
        for id in allowed {
            if let entry = try? await model.entry(id: id) { found.append(JournalEntryEntity(entry)) }
        }
        return found
    }

    /// The journal's own search, on the server. Not with the app's Face ID lock on: behind it,
    /// the journal isn't searched from outside the app.
    static func search(_ words: String) async throws -> (entries: [JournalEntryEntity], total: Int) {
        let model = try signedInModel()
        if model.lock.isEnabled { throw SiriError.locked }
        let query = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return ([], 0) }
        let page = try await model.search(query)
        return (page.entries.prefix(10).map(JournalEntryEntity.init), page.totalCount)
    }
}

enum SiriError: Error, CustomLocalizedStringResourceConvertible {
    case signedOut
    case locked
    case editing

    /// What Siri says for it, as a result rather than an error.
    var dialog: IntentDialog { IntentDialog(localizedStringResource) }

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .signedOut: "Open Dabble Me and sign in first."
        case .locked: "Your journal is locked. Open Dabble Me to unlock it."
        case .editing: "Today's entry is open for editing in Dabble Me. Save it first, then try again."
        }
    }
}

// MARK: - Add to my journal

/// "Add to my journal: great day at the lake." Today's entry gets it: a new entry, or a new
/// paragraph on the one already written (the server appends; one entry per day).
struct AddToJournalIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Journal"
    static let description = IntentDescription("Adds what you say to today's entry in Dabble Me. If you've already written today, it goes at the end.")
    /// Someone holding a locked phone can't write in it.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Text", description: "The words to write in today's journal entry, as the person said them: everything after \"add to my journal\". Never empty.",
               inputOptions: String.IntentInputOptions(capitalizationType: .sentences, multiline: true),
               requestValueDialog: "What would you like to add?")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) to today's entry")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing came with the request (Siri AI can call this with empty words): ask for them.
        guard !words.isEmpty else { throw $text.needsValueError("What would you like to add?") }
        // Said, not thrown: Siri shows a thrown error with its raw error code in front.
        guard let model = SiriBridge.model, model.isSignedIn else { return .result(dialog: SiriError.signedOut.dialog) }
        let document = RichText.blocks(from: NSAttributedString(string: words))
        // The phone's today (the server reads the same zone from X-Time-Zone).
        let today = JournalDay(localDate: .now)
        // Today's entry open in Edit would save over what's added: finish that first.
        if model.editingEntryDay == today.iso { return .result(dialog: SiriError.editing.dialog) }
        // Kept on the phone first, as the composer does: said once is enough, connection or not.
        let item = UnsentEntry(id: UUID(), date: today.iso, blocks: document, savedAt: .now)
        guard UnsentEntries.shared.keep(item) else {
            do {
                let envelope = try await model.createEntry(day: today, document: document, photos: [], clientKey: item.id)
                return .result(dialog: envelope.merged == true ? "Added to today's entry." : "Saved as today's entry.")
            } catch {
                return .result(dialog: IntentDialog("Couldn't save that: \(error.localizedDescription)"))
            }
        }
        switch await UnsentEntries.shared.send(item.id) {
        case .sent(let envelope):
            return .result(dialog: envelope?.merged == true ? "Added to today's entry." : "Saved as today's entry.")
        case .waiting, .needsLook:
            return .result(dialog: "On this iPhone for now. It'll save to Dabble Me when you're back online.")
        case .refused(let message):
            UnsentEntries.shared.remove(item.id)
            return .result(dialog: IntentDialog("Couldn't save that: \(message)"))
        }
    }
}

// MARK: - The entry on screen

/// One journal entry, as Siri and Shortcuts see it. Its text goes to Siri only when Siri asks
/// for this entry (it's on screen, or picked in Shortcuts), as plain text.
struct JournalEntryEntity: AppEntity, Transferable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Journal Entry"
    static let defaultQuery = JournalEntryQuery()
    /// A journal: Siri shows or reads none of it on a locked phone.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    let id: Int
    /// YYYY-MM-DD.
    @Property(title: "Date")
    var date: String
    /// The entry's words (from search, a capped preview of them).
    @Property(title: "Text")
    var text: String

    init(id: Int, date: String, text: String) {
        self.id = id
        self.date = date
        self.text = text
    }

    init(_ entry: EntryDetail) {
        self.init(id: entry.id, date: entry.date, text: entry.bodyText)
    }

    init(_ summary: EntrySummary) {
        self.init(id: summary.id, date: summary.date, text: summary.previewText ?? summary.excerpt)
    }

    var dateLine: String {
        JournalDay(date)?.localDate.formatted(.dateTime.weekday(.wide).month(.wide).day().year()) ?? date
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(dateLine)", subtitle: "\(String(text.prefix(80)))")
    }

    /// Shared or handed on as the date, then the entry.
    var sharedText: String { "\(dateLine)\n\n\(text)" }

    /// The open entry's activity (also in Info.plist's NSUserActivityTypes).
    static let activityType = "me.dabble.ios.entry"

    /// Names this entry as what's on screen, for Siri alone.
    @MainActor
    func describe(_ activity: NSUserActivity) {
        activity.title = dateLine
        activity.isEligibleForSearch = false
        activity.isEligibleForPrediction = false
        activity.isEligibleForHandoff = false
        activity.isEligibleForPublicIndexing = false
        if #available(iOS 18.2, *) {
            activity.appEntityIdentifier = EntityIdentifier(for: self)
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.sharedText)
    }
}

/// Finds entries by asking the server, never an index on the phone: by id (the one on screen),
/// or by words (Shortcuts' picker), through the journal's own search.
struct JournalEntryQuery: EntityStringQuery {
    func entities(for identifiers: [Int]) async throws -> [JournalEntryEntity] {
        try await SiriBridge.entries(ids: identifiers)
    }

    func entities(matching string: String) async throws -> [JournalEntryEntity] {
        try await SiriBridge.search(string).entries
    }

    func suggestedEntities() async throws -> [JournalEntryEntity] { [] }
}

/// Opens an entry in the app ("open this entry", or one picked in Shortcuts).
struct OpenJournalEntryIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Entry"
    static let description = IntentDescription("Opens a journal entry in Dabble Me.")

    @Parameter(title: "Entry")
    var target: JournalEntryEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        let model = try SiriBridge.signedInModel()
        model.selectedTab = .journal
        model.openEntryRequest = target.id
        return .result()
    }
}

/// "Reflect on this": opens the entry and its Reflection, the app's own (Apple Intelligence, on
/// the phone, PRO), as pulling the entry down does.
struct ReflectOnEntryIntent: AppIntent {
    static let title: LocalizedStringResource = "Reflect on Entry"
    static let description = IntentDescription("Opens a journal entry in Dabble Me with a Reflection on it.")
    static let openAppWhenRun = true

    @Parameter(title: "Entry")
    var entry: JournalEntryEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Reflect on \(\.$entry)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let model = try SiriBridge.signedInModel()
        model.selectedTab = .journal
        model.openEntryRequest = entry.id
        model.reflectRequest = ReflectRequest(entryID: entry.id)
        return .result()
    }
}

// MARK: - What did I write about…

/// "What did I write about the lake?" The journal's own search, on the server (as the Search
/// tab's), at the moment it's asked: nothing about the entries is kept on the phone for it.
struct SearchJournalIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Journal"
    static let description = IntentDescription("Finds entries in your Dabble Me journal that mention something.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Words", description: "The word or phrase to look for in the person's journal entries, such as \"lake\" from \"what did I write about the lake\". Never empty.",
               requestValueDialog: "What should I look for?")
    var words: String

    static var parameterSummary: some ParameterSummary {
        Summary("Search journal for \(\.$words)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[JournalEntryEntity]> & ProvidesDialog {
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw $words.needsValueError("What should I look for?")
        }
        let found: [JournalEntryEntity], total: Int
        do {
            (found, total) = try await SiriBridge.search(words)
        } catch let error as SiriError {
            return .result(value: [], dialog: error.dialog)
        } catch {
            return .result(value: [], dialog: IntentDialog("Couldn't search your journal: \(error.localizedDescription)"))
        }
        guard let first = found.first else {
            return .result(value: [], dialog: "Nothing in your journal mentions that.")
        }
        // Said aloud: the newest match, briefly; the first ten are in the result for Siri to go on with.
        let count = max(total, found.count)
        let more = count > 1 ? " It's in \(count) entries; that's the latest." : ""
        let dialog = IntentDialog("On \(first.dateLine): \(String(first.text.prefix(240)))\(more)")
        return .result(value: found, dialog: dialog)
    }
}

// MARK: - Phrases

/// What Siri listens for without any setup. Each phrase has to name the app; Siri asks for the
/// words to add ("What would you like to add?"). With Siri AI (iOS 27.3 and later), natural
/// requests like "add to my journal: great day at the lake" reach the same intent.
struct DabbleMeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddToJournalIntent(), phrases: [
            "Add to my \(.applicationName) journal",
            "Add to \(.applicationName)",
            "Add to my journal in \(.applicationName)",
            "Write in \(.applicationName)",
            "Journal in \(.applicationName)",
        ], shortTitle: "Add to Journal", systemImageName: "square.and.pencil")
        AppShortcut(intent: SearchJournalIntent(), phrases: [
            "Search \(.applicationName)",
            "Search my \(.applicationName) journal",
            "What did I write in \(.applicationName)",
        ], shortTitle: "Search Journal", systemImageName: "magnifyingglass")
        AppShortcut(intent: NewEntryIntent(), phrases: [
            "New \(.applicationName) entry",
            "New entry in \(.applicationName)",
        ], shortTitle: "New Entry", systemImageName: "book")
    }
}

/// "Reflect on this" from Siri, for the entry page to act on once that entry has loaded. Only
/// for a minute: one that wasn't taken up (the entry couldn't load) doesn't pop up later.
struct ReflectRequest: Equatable {
    let entryID: Int
    var at = Date.now

    func isFresh(for id: Int, now: Date = .now) -> Bool {
        entryID == id && now.timeIntervalSince(at) < 60
    }
}

// Siri AI tools (Developer Preview, iOS 27.3). Same as `@AppIntent(.tool)`, which can't be used
// while the app still runs on iOS 18: the macro is 27.3-only and can't be marked available.
// Only with Xcode 27.3's compiler (Swift 6.4.4) or later: an older Xcode (Xcode Cloud before it
// moves to 27.3) has no ToolIntent, and builds the app without the tools.
#if compiler(>=6.4.4)
@available(iOS 27.3, *) extension AddToJournalIntent: ToolIntent {}
@available(iOS 27.3, *) extension OpenJournalEntryIntent: ToolIntent {}
@available(iOS 27.3, *) extension ReflectOnEntryIntent: ToolIntent {}
@available(iOS 27.3, *) extension SearchJournalIntent: ToolIntent {}
#endif
