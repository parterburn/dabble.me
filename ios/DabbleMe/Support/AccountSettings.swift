import Foundation

/// Settings that belong to the account rather than the phone, kept on dabble.me as well
/// (GET/PATCH /api/v1/app_settings), so signing out, reinstalling or a new phone doesn't lose
/// them: the entry templates (and which one the reminder emails offer), and what the Home Screen widget
/// shows next to today's date (Settings → Home Screen Widget; a widget's own Edit Widget choice
/// is the phone's alone).
///
/// The phone keeps its own copy, which is what the composer and the widget read (offline too).
/// This keeps the two in step:
/// - a change made here is marked pending and sent up; it stays pending until the server has it,
///   so a send that fails is tried again on the next refresh instead of being overwritten by the
///   server's older copy;
/// - on each refresh, what the server has replaces the phone's copy (another phone may have
///   changed it), except where a change made here is still pending;
/// - what the server has never had, the phone's own is sent up (a template written before this
///   build).
/// The phone's copy is for one account: a different account signing in starts from that
/// account's settings, never from what the last one left here.
@MainActor
enum AccountSettings {
    enum Field: String, CaseIterable {
        // (Raw value from builds with one template, so a change still pending from one is sent.)
        case entryTemplates = "entryTemplate"
        case reminderTemplate, widgetContent
    }

    static let pendingKey = "accountSettings.pending"
    /// The account the phone's copy belongs to.
    static let accountKey = "accountSettings.account"

    private static var isSyncing = false
    private static var needsSync = false

    /// A setting was changed on this phone: keep it on the account too.
    static func changed(_ field: Field, model: AppModel) {
        markPending(field)
        sync(with: model)
    }

    /// Changed here, to be sent with the next sync (the template, while it's being typed).
    static func markPending(_ field: Field) {
        pending.insert(field)
    }

    /// Brings the phone's copy and the account's into step (each refresh, and after a change).
    /// One sync at a time; a request for another while one runs makes it go round again.
    static func sync(with model: AppModel) {
        guard !isSyncing else {
            needsSync = true
            return
        }
        isSyncing = true
        Task {
            defer { isSyncing = false }
            repeat {
                needsSync = false
                await syncOnce(model)
            } while needsSync
        }
    }

    /// Signing out: the next account starts from its own settings.
    static func clear() {
        UserDefaults.standard.removeObject(forKey: pendingKey)
        UserDefaults.standard.removeObject(forKey: accountKey)
    }

    /// The account the phone's copy belongs to.
    static var owner: Int? { UserDefaults.standard.object(forKey: accountKey) as? Int }

    /// What another account left on the phone isn't this one's: gone as soon as it's known who
    /// this is, not only once their settings have come.
    static func dropAnotherAccounts(than account: Int) {
        guard let owner, owner != account else { return }
        EntryTemplate.clear()
        WidgetSnapshot.defaults?.removeObject(forKey: WidgetSnapshot.contentKey)
        WidgetSnapshot.defaults?.removeObject(forKey: WidgetSnapshot.showMemoriesKey)
        clear()
    }

    // MARK: - Sync

    private static func syncOnce(_ model: AppModel) async {
        guard model.isSignedIn, let account = model.me?.id else { return }
        let server: AppSettings
        do {
            server = try await model.api.get("api/v1/app_settings")
        } catch {
            return // Tried again on the next refresh.
        }
        guard model.isSignedIn, model.me?.id == account else { return }

        dropAnotherAccounts(than: account)
        let defaults = UserDefaults.standard
        defaults.set(account, forKey: accountKey)

        let pending = self.pending
        var update = AppSettingsUpdate()

        // The templates. (The account also keeps the first one as entry_template, for builds
        // that know only one; the server does that.)
        var localTemplates = EntryTemplate.storedTemplates
        // A change to the one template, made on a build before several and not yet sent: it's
        // the account's first template, not the whole list (others may have been added since).
        if pending.contains(.entryTemplates), !EntryTemplate.hasList, var merged = server.entryTemplates, !merged.isEmpty {
            merged[0].runs = localTemplates.first?.runs ?? []
            EntryTemplate.templates = merged
            localTemplates = merged
        }
        // A change made here goes up as the whole list. Templates added elsewhere (the web,
        // another phone) since this phone last had the account's list are kept in it, not
        // dropped by it.
        if pending.contains(.entryTemplates), EntryTemplate.hasList, let list = server.entryTemplates {
            let synced = EntryTemplate.syncedIDs
            let here = Set(localTemplates.map(\.id))
            let added = list.filter { !here.contains($0.id) && !synced.contains($0.id) }
            if !added.isEmpty {
                // (All of them, even past the 20 that can be added here: the account takes a
                // few more, so nothing saved elsewhere is cut.)
                localTemplates += added
                EntryTemplate.templates = localTemplates
            }
        }
        if EntryTemplate.isRefused(localTemplates) {
            // The account refused these (too long): kept here as written, neither sent again
            // nor replaced by the account's older copy, until they're changed.
        } else if pending.contains(.entryTemplates) || (server.entryTemplates == nil && !localTemplates.isEmpty) {
            update.entryTemplates = localTemplates
        } else if let list = server.entryTemplates {
            if list != localTemplates { EntryTemplate.templates = list }
            EntryTemplate.syncedIDs = Set(list.map(\.id))
        }

        // The template the reminder emails offer ("" for none).
        if pending.contains(.reminderTemplate) {
            update.reminderTemplateId = EntryTemplate.reminderID ?? ""
        } else if server.reminderTemplateId != EntryTemplate.reminderID {
            EntryTemplate.reminderID = server.reminderTemplateId
        }

        // (The account's entry_template_auto, from builds with "Start New Entries with It", is
        // left as it is for those builds, and not read here: that setting's gone.)
        defaults.removeObject(forKey: EntryTemplate.legacyAutoKey)

        // What the widget shows.
        let localContent = WidgetSnapshot.hasChosenContent ? WidgetSnapshot.content : nil
        if pending.contains(.widgetContent) || (server.widgetContent == nil && localContent != nil) {
            update.widgetContent = WidgetSnapshot.content.rawValue
        } else if let raw = server.widgetContent, let content = WidgetContent(rawValue: raw), content != localContent {
            WidgetSync.setContent(content, model: model)
        }

        guard !update.isEmpty else { return }
        do {
            let _: AppSettings = try await model.api.patch("api/v1/app_settings", update)
        } catch let APIError.server(status, _, _) where status == 422 {
            if let sent = update.entryTemplates {
                // The templates were refused (too long to keep). They stay here as written and
                // Entry Templates says so; the other settings go round again without them.
                EntryTemplate.markRefused(sent)
                needsSync = true
            } else {
                // A reminder choice the account no longer has: the account's own comes back.
                var stillPending = self.pending
                stillPending.remove(.reminderTemplate)
                stillPending.remove(.widgetContent)
                self.pending = stillPending
            }
            return
        } catch {
            return // Still pending: sent again on the next refresh.
        }
        if let sent = update.entryTemplates { EntryTemplate.syncedIDs = Set(sent.map(\.id)) }
        // Saved: no longer pending, unless it was changed again while it was on its way.
        var stillPending = self.pending
        if let sent = update.entryTemplates, sent == EntryTemplate.storedTemplates { stillPending.remove(.entryTemplates) }
        if let sent = update.reminderTemplateId, sent == (EntryTemplate.reminderID ?? "") { stillPending.remove(.reminderTemplate) }
        if let sent = update.widgetContent, sent == WidgetSnapshot.content.rawValue { stillPending.remove(.widgetContent) }
        self.pending = stillPending
    }

    private static var pending: Set<Field> {
        get { Set((UserDefaults.standard.stringArray(forKey: pendingKey) ?? []).compactMap(Field.init(rawValue:))) }
        set {
            if newValue.isEmpty {
                UserDefaults.standard.removeObject(forKey: pendingKey)
            } else {
                UserDefaults.standard.set(newValue.map(\.rawValue).sorted(), forKey: pendingKey)
            }
        }
    }
}

/// GET/PATCH /api/v1/app_settings. Each is nil when the account has never had it set.
struct AppSettings: Decodable, Sendable {
    var entryTemplates: [SavedTemplate]?
    var reminderTemplateId: String?
    var widgetContent: String?
}

/// Only what's set is sent (an empty template is `[]`, not left out). A nil optional is left
/// out of the JSON: the synthesized encoder would send it as null, and the server would treat
/// that as a value.
struct AppSettingsUpdate: Encodable, Sendable {
    var entryTemplates: [SavedTemplate]? = nil
    var reminderTemplateId: String? = nil
    var widgetContent: String? = nil

    var isEmpty: Bool { entryTemplates == nil && reminderTemplateId == nil && widgetContent == nil }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(entryTemplates, forKey: .entryTemplates)
        try container.encodeIfPresent(reminderTemplateId, forKey: .reminderTemplateId)
        try container.encodeIfPresent(widgetContent, forKey: .widgetContent)
    }

    private enum CodingKeys: String, CodingKey {
        case entryTemplates, reminderTemplateId, widgetContent
    }
}
