import SwiftUI

/// Every New Entry button's composer. A day holds one entry, so a new one is never started on a
/// day that has one: that entry opens to edit instead (for those who can edit; others write on,
/// and saving adds to the day's entry, as it always has). It decides right away for today, from
/// Today's own copy of its entry, and the composer checks the server for any day (a stale copy,
/// another day), and again whenever its date is changed before anything's written.
struct NewEntryComposer: View {
    /// What's showing: a day's entry to edit, or a new entry (for `day`, or today if nil).
    enum Page {
        case edit(EntryDetail)
        case new(JournalDay?)
        /// One written here for the day that's still to be sent: more goes in it.
        case unsent(UnsentEntry)
    }

    let withTemplate: Bool
    /// Today's prompt, tapped: it's in the entry when this opens, whichever page that is.
    private let prompt: String?
    let onSaved: (EntryDetail) -> Void
    @State private var page: Page
    /// Still the composer it opened as (a template only starts the page it was asked for).
    @State private var isFirstPage = true

    init(model: AppModel, day: JournalDay? = nil, withTemplate: Bool = false, prompt: String? = nil, onSaved: @escaping (EntryDetail) -> Void = { _ in }) {
        self.withTemplate = withTemplate
        self.onSaved = onSaved
        // A new entry's draft comes back here. One for another day isn't where today's prompt goes.
        let draftDay = Self.newDraft?.date
        self.prompt = draftDay == nil || draftDay == (day?.iso ?? model.today?.date) ? prompt : nil
        _page = State(initialValue: Self.opening(model: model, day: day))
    }

    private static var newDraft: DraftStore.Draft? {
        DraftStore.load(DraftStore.key(forEntry: nil, account: UnsentEntries.shared.accountID))
    }

    /// Today's entry, if that's the day and the app can edit it; otherwise a new entry. An
    /// unsaved new-entry draft comes first, as ever (whatever its day): the new composer puts it
    /// back, and saving it adds to the day's entry.
    private static func opening(model: AppModel, day: JournalDay?) -> Page {
        if newDraft == nil,
           let item = UnsentEntries.shared.newEntry(on: day?.iso ?? model.today?.date ?? JournalDay(localDate: .now).iso),
           item.canEdit, UnsentEntries.shared.sendingID != item.id { return .unsent(item) }
        guard newDraft == nil, model.me?.canEdit == true, let today = model.today, let entry = today.entry, entry.document != nil,
              (day ?? JournalDay(localDate: .now)).iso == today.date else { return .new(day) }
        return .edit(entry)
    }

    var body: some View {
        switch page {
        case .edit(let entry):
            ComposeView(mode: .edit(entry), prompt: prompt, onSaved: onSaved, dayChanged: switchTo, opensSettled: !isFirstPage)
                .id("edit|\(entry.id)|\(entry.updatedAt)")
        case .new(let day):
            ComposeView(mode: .new, day: day, withTemplate: isFirstPage && withTemplate, prompt: prompt, onSaved: onSaved, dayChanged: switchTo,
                        opensSettled: !isFirstPage)
                .id("new|\(day?.iso ?? "")")
        case .unsent(let item):
            ComposeView(mode: .new, prompt: prompt, unsent: item, onSaved: onSaved)
        }
    }

    private func switchTo(_ day: JournalDay, _ entry: EntryDetail?) {
        isFirstPage = false
        page = entry.map(Page.edit) ?? .new(day)
    }
}
