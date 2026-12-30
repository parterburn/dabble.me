import AVFoundation
import PhotosUI
import SwiftUI
#if canImport(JournalingSuggestions)
import JournalingSuggestions
#endif

struct ComposeView: View {
    enum Mode {
        case new
        /// Only for entries with a `document` (see EntryDetail).
        case edit(EntryDetail)
    }

    let mode: Mode
    var onSaved: (EntryDetail) -> Void = { _ in }
    /// Opened as a new entry (`NewEntryComposer`), which keeps to one entry a day: while nothing's
    /// been written, a date that has an entry opens that entry to edit instead, and from there a
    /// date without one opens a new entry for it again (the day, and its entry or nil).
    private var dayChanged: ((JournalDay, EntryDetail?) -> Void)?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editor: RichTextEditorModel
    @State private var date = Date()
    @State private var choosingDate = false
    @State private var heldPhotoStack = false
    /// The lightbulb row's content, as tall as it is: the row is that tall, up to `askRowMaxHeight`,
    /// and scrolls past it. Nothing until it's measured, each time the row opens: a height kept
    /// from the last time would be an empty band over the entry while this one's content (its
    /// question, the day's events) is still coming in.
    @State private var askRowHeight: CGFloat = 0
    /// The row's heading, which stays put over what scrolls.
    @State private var askHeadingHeight: CGFloat = 30
    /// "Moments from your iPhone", the row's foot, which stays put under what scrolls too.
    @State private var momentsFootHeight: CGFloat = 0
    /// The most the row ever takes, whatever's in it (a long prompt with no events under it).
    private static let askRowMaxHeight: CGFloat = 212
    /// On a busy day: the prompt, two events and the top half of a third, which says there's more
    /// to scroll to. Counted in events, not points, so a one-line prompt doesn't make room for a
    /// fourth (any more and a busy day takes too much of the page being written on).
    private static let visibleEvents: CGFloat = 2.5
    /// Where the day's first event starts in the row's scrolling content, and how tall it is:
    /// what `visibleEvents` is measured with. Nil while there are none.
    @State private var firstEvent: CGRect?
    private static let askRowSpace = "askRowContent"
    /// The entry's day has events on the calendar (they're listed under the prompt).
    @State private var hasAgenda = false
    /// Bumped when the calendar row's contents change, so the bar over the keyboard resizes.
    @State private var calendarRowKey = 0
    /// The tag icon was held (so the tap that ends the hold doesn't also open its row), and
    /// what that did, said for a moment over the entry: "Tagged #Leo and #Sam".
    @State private var heldTagIcon = false
    /// Bold was held: the bar shows the format buttons with nothing selected, for what's typed
    /// next, until the cursor's put somewhere else.
    @State private var showsFormatBar = false
    @State private var boldHeldAt: Date?
    @State private var autoTagNotice: String?
    /// Space between a notice floating over the text and the bar's buttons under it.
    private static let noticeGap: CGFloat = 12
    @State private var photoItems: [PhotosPickerItem] = []
    /// Prepared photos keyed by picker item, so re-selecting doesn't redo the work.
    @State private var prepared: [PhotosPickerItem: PreparedPhoto] = [:]
    /// Decoded once from each photo's small thumbnail, never from the full-size data.
    @State private var previews: [PhotosPickerItem: Image] = [:]
    @State private var isLoadingPhotos = false
    @State private var isSaving = false
    @State private var uploadedCount: Int?
    @State private var error: String?
    /// Moving the entry onto a day that has one: the server's words for it, while asking to merge.
    @State private var mergeQuestion: String?
    /// A new entry with something in it, moved to a day that has an entry: saving adds to it.
    @State private var dayTakenNotice: String?
    /// The day `followDay` last looked at (nil until it first has): a notice is only for a change.
    @State private var followedDay: String?
    /// `followDay` is still finding out whether the day picked has an entry.
    @State private var isLookingUpDay = false
    /// The date calendar closed during that: the keyboard comes up once it's known whether this
    /// composer stays (rather than up, down as it gives way to the day's entry, and up again).
    @State private var focusAfterLookup = false
    /// Swapped in for another composer (`NewEntryComposer`), in a sheet that's already up: the
    /// keyboard comes straight up, with no wait for the sheet to settle.
    private let opensSettled: Bool
    /// An unsaved draft from an earlier session was put back in the editor.
    @State private var restoredDraft: DraftStore.Draft?
    @State private var draftSave: Task<Void, Never>?
    @State private var isDiscarded = false
    /// The hashtag bar ("+" → Hashtags): AI suggestions first, then the most recently used tags.
    @State private var showsHashtagBar = false
    /// Prompt (Apple Intelligence, the sparkles): a row with one question about the draft. Closing
    /// and opening it again asks a new one.
    @State private var showsAskRow = false
    /// Speaking the entry (the bar's microphone): recorded, then written in where the cursor is.
    @State private var dictation = Dictation()

    @State private var question: String?
    @State private var askedQuestions: [String] = []
    @State private var isAsking = false
    @State private var askError: String?
    /// The newest few entries (dated lines), as background for prompts; loaded with the first one.
    @State private var recentForPrompts: [String]?
    @State private var curatedPrompts: [String] = []
    /// The photo drawer (thumbnails, Add More, remove): closed unless opened from the photo stack,
    /// so the writing area keeps its room.
    @State private var showsPhotoDrawer = false
    @State private var recentTags: [String] = []
    /// Every hashtag the writer has used, to offer the ones the entry's words match.
    @State private var allTags: [String] = []
    @State private var suggestedTags: [String] = []
    @State private var isSuggestingTags = false
    @State private var pickingPhotos = false
    /// A free account tapped Photos: a note that they're part of PRO.
    @State private var explainingProPhotos = false
    /// Apple's Journaling Suggestions sheet is open ("Moments from your iPhone", iPhone only).
    @State private var pickingMoment = false
    /// A moment picked from another day than the entry's, with that day: which one it goes on
    /// is asked first.
    @State private var momentFromAnotherDay: (moment: Moment, day: Date)?
    /// A one-time tip about a touch-and-hold shortcut (`showTipOnce`).
    @State private var tip: String?
    @State private var takingPhoto = false
    /// Photos taken with the camera: they ride along in `photoItems` under made-up identifiers,
    /// which the photo picker doesn't know, so the picker works on `libraryItems` instead.
    @State private var cameraItems: [PhotosPickerItem] = []
    @State private var removesExistingPhoto = false
    /// Each added photo's name in the draft's photo folder (given when the draft first keeps it).
    @State private var draftPhotoNames: [PhotosPickerItem: String] = [:]
    /// The restored draft's photos are being put back, or have been (once: they're read from disk).
    @State private var restoredDraftPhotos = false
    /// They're back: until then the draft isn't saved over, which would leave them out.
    @State private var draftPhotosLoaded = false
    /// A draft of this has been kept, so a change back to nothing (a photo added, then taken
    /// out) is kept too, rather than leaving the draft as it was.
    @State private var keptDraft = false
    @Environment(\.scenePhase) private var scenePhase
    /// Whose draft it is: the account signed in when this opened (or, if that wasn't known yet,
    /// once it is), whatever happens to the session while it's open.
    @State private var draftAccount: Int?
    private let entryID: Int?
    private var draftKey: String? { DraftStore.key(forEntry: entryID, account: draftAccount) }
    /// Written before and still to be sent, open here to change: as it was when it opened. What's
    /// changed is kept with it, in place of a draft, and it isn't sent meanwhile.
    @State private var unsent: UnsentEntry?
    @State private var heldID: UUID?
    /// What's written here goes under a key of its own (see `UnsentEntry.key`).
    @State private var saveKey = UUID()
    /// What was last sent, or kept to be sent, under `saveKey`.
    @State private var lastSent: SentSave?
    /// Opened for a day of its own, which today's date doesn't then replace.
    private let startsOnDay: Bool
    private let originalBlocks: [DocumentBlock]
    /// The writer's templates (Settings → Entry Templates), as they were when this opened (and
    /// again after Entry Templates is opened from the empty page's hint).
    @State private var templates: [SavedTemplate]
    /// The one the empty page shows and a swipe puts in: the one used last.
    @State private var preferredTemplate: SavedTemplate?
    private var template: [DocumentRun] { preferredTemplate?.runs ?? [] }
    /// A new entry started from the template (a held Write button).
    private let startsWithTemplate: Bool
    /// What the page has in it when it opens, without a draft: the template, or the entry (if there's
    /// one) with Today's prompt under it. Nil for a blank page, or the entry as it is.
    private let startingText: [DocumentRun]?
    /// The editor holds that and nothing else yet (a new entry started from it):
    /// there's nothing to save until something's written.
    @State private var isUntouchedStart: Bool
    /// No templates yet: the empty page's row says they can add one, until it's closed (then
    /// never again) or opened (not again in this entry).
    @AppStorage("tips.templateHint.dismissed") private var templateHintDismissed = false
    @State private var openedTemplateHint = false
    @State private var showingTemplates = false
    /// The lightbulb button was held (so the tap that ends the hold doesn't also open its row).
    @State private var heldAskIcon = false

    /// `day`: a new entry for that day (Stats' grid), not today. `withTemplate`: a new entry
    /// that starts from the writer's template (a held Write button). `prompt`: Today's, to answer at
    /// the end of what's there.
    init(mode: Mode, day: JournalDay? = nil, withTemplate: Bool = false, prompt: String? = nil, unsent: UnsentEntry? = nil,
         onSaved: @escaping (EntryDetail) -> Void = { _ in }, dayChanged: ((JournalDay, EntryDetail?) -> Void)? = nil, opensSettled: Bool = false) {
        self.mode = mode
        self.onSaved = onSaved
        self.dayChanged = dayChanged
        self.opensSettled = opensSettled
        startsOnDay = day != nil
        let entry: EntryDetail? = if case .edit(let entry) = mode { entry } else { nil }
        let original = entry?.document ?? []
        let account = UnsentEntries.shared.accountID
        let key = DraftStore.key(forEntry: entry?.id, account: account)
        // Restore an unsaved draft, unless the entry has changed since (e.g. edited on the web).
        var draft = DraftStore.load(key)
        if let saved = draft, let entry,
           let updated = try? Date(entry.updatedAt, strategy: .iso8601), updated > saved.savedAt {
            draft = nil
            DraftStore.clear(key)
        }
        // An edit of it from before that's still to be sent is what's changed now.
        let waiting = unsent ?? entry.flatMap { UnsentEntries.shared.edit(of: $0.id) }.flatMap { $0.canEdit ? $0 : nil }
        if let waiting {
            draft = DraftStore.Draft(blocks: waiting.blocks, typed: waiting.typed, date: waiting.isNew ? waiting.date : nil,
                                     savedAt: waiting.savedAt, photos: waiting.photos.isEmpty ? nil : waiting.photos)
        }
        _unsent = State(initialValue: waiting)
        entryID = entry?.id
        _draftAccount = State(initialValue: account)
        // A new entry started from the template (a held Write button) has it from the outset,
        // and again after Start Over. A draft, as ever, comes first.
        let (templates, preferred) = Self.currentTemplates()
        _templates = State(initialValue: templates)
        _preferredTemplate = State(initialValue: preferred)
        let template = preferred?.runs ?? []
        let startsWithTemplate = entry == nil && !template.isEmpty && withTemplate
        self.startsWithTemplate = startsWithTemplate
        originalBlocks = original
        var startingText: [DocumentRun]? = startsWithTemplate ? template : nil
        if let prompt {
            let written = RichText.typedRuns(from: RichText.attributedString(from: original, style: .journal))
            startingText = RichText.typed(startingText ?? written, adding: prompt)
            if let saved = draft {
                let words = saved.typed ?? RichText.typedRuns(from: RichText.attributedString(from: saved.blocks, style: .journal))
                draft?.typed = RichText.typed(words, adding: prompt)
            }
        }
        self.startingText = startingText
        _isUntouchedStart = State(initialValue: startingText != nil && draft == nil)
        _restoredDraft = State(initialValue: draft)
        _removesExistingPhoto = State(initialValue: entry != nil && draft?.removesPhoto == true)
        if let date = day ?? draft?.date.flatMap(JournalDay.init) ?? entry?.day { _date = State(initialValue: date.localDate) }
        // Picked up at its end, but for a template, which has room to write further up.
        let typed = draft == nil ? startingText : draft?.typed
        _editor = State(initialValue: typed.map { RichTextEditorModel(typed: $0, atFirstBlank: draft == nil && startsWithTemplate) }
            ?? RichTextEditorModel(blocks: draft?.blocks ?? originalBlocks))
    }

    private var isNew: Bool {
        if case .new = mode { true } else { false }
    }

    /// In the order the user picked them.
    private var photos: [PreparedPhoto] { photoItems.compactMap { prepared[$0] } }
    /// Editing: the day the entry is being moved to, when the date's been changed.
    private var movedTo: JournalDay? {
        guard case .edit(let entry) = mode else { return nil }
        let picked = JournalDay(localDate: date)
        return picked.iso == entry.date ? nil : picked
    }
    /// Nothing written, added or taken away yet (a date change aside): the composer can give way
    /// to the day's own entry, or (editing) to a new one, without losing anything.
    private var isUntouched: Bool {
        guard !dictation.isActive, photoItems.isEmpty, restoredDraft == nil, !keptDraft else { return false }
        return isNew ? (editor.isEmpty || isUntouchedStart) : (!editor.isDirty && !removesExistingPhoto)
    }

    /// (Speech still being recorded or written counts: closing would drop it.)
    private var hasChanges: Bool { dictation.isActive || editor.isDirty || !photoItems.isEmpty || restoredDraft != nil || removesExistingPhoto || movedTo != nil }
    private var canSave: Bool {
        guard !isSaving, !isLoadingPhotos else { return false }
        // Opened from New Entry, a date change alone switches days (followDay), never moves the
        // entry: no saving that, even while the day's being looked up or when it can't be.
        if !isNew, dayChanged != nil, isUntouched { return false }
        return isNew ? ((!editor.isEmpty && !isUntouchedStart) || !photos.isEmpty)
            : ((!editor.isEmpty || keepsAPhoto) && (editor.isDirty || restoredDraft != nil || !photos.isEmpty || removesExistingPhoto || movedTo != nil))
    }

    /// Editing: the entry will still have a photo (its own, or one being added), so it can be
    /// saved with no words, as a new entry can.
    private var keepsAPhoto: Bool {
        guard case .edit(let entry) = mode else { return !photos.isEmpty }
        return !photos.isEmpty || (!removesExistingPhoto && (entry.imageURL != nil || entry.imageProcessing))
    }

    /// There's something to keep as a draft: words, photos, or a removed photo.
    private var canSaveDraft: Bool {
        dictation.isActive
            || ((!editor.isEmpty || !photoItems.isEmpty || removesExistingPhoto)
                && (editor.isDirty || restoredDraft != nil || !photoItems.isEmpty || removesExistingPhoto))
    }

    /// Editing: the entry's photo (or collage) as it is now, unless removed. New photos join it in a collage.
    private var existingPhotoURL: URL? {
        guard case .edit(let entry) = mode, !removesExistingPhoto, !entry.imageProcessing else { return nil }
        return entry.summary.thumbnailURL(width: 168)
    }

    /// How many more photos fit (a collage holds `AppModel.maxPhotos`, counting the entry's own).
    private var photoLimit: Int { AppModel.maxPhotos - (existingPhotoURL == nil ? 0 : 1) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if unsent != nil { unsentBanner } else if restoredDraft != nil { draftBanner }
                if isSimplified { simplifiedBanner }
                Divider()
                // (Its own property: in one expression with the rest, it was too much for the compiler to type-check.)
                editorPage
            }
            .overlay {
                if isSaving { savingOverlay }
            }
            .navigationTitle(isNew ? "New Entry" : "Edit Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { composerToolbar }
            .interactiveDismissDisabled(hasChanges || isSaving)
            // An alert, for its Cancel button (a confirmation dialog shows none here): Cancel puts
            // the date back to the entry's own day.
            .alert(mergeQuestion ?? "", isPresented: .present($mergeQuestion)) {
                Button("Merge", role: .destructive) { Task { await save(merging: true) } } // red: it can't be undone
                Button("Cancel", role: .cancel) {
                    if case .edit(let entry) = mode, let day = entry.day { date = day.localDate }
                }
            } message: {
                Text("Merging adds this entry to the end of that one, photo included. The two become one entry, which can't be undone.")
            }
            .alert("Couldn't save", isPresented: .present($error)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
            .fullScreenCover(isPresented: $takingPhoto) {
                CameraPicker { image in Task { await addCameraPhoto(image) } }
                    .ignoresSafeArea()
            }
            // (In a function of its own: one chain this long was too much for the compiler to type-check.)
            .composed { rowsAndDictation($0) }
            .composed { photosMomentsAndDrafts($0) }
        }
        // On iPad a plain sheet is a small form floating over the page, too cramped to write in
        // with the keyboard up: page-sized instead. (No change on iPhone, where a sheet is full width.)
        .presentationSizing(.page)
    }

    /// The date as the title, Cancel (or Save Draft and Discard), and Save.
    @ToolbarContentBuilder private var composerToolbar: some ToolbarContent {
        // The date is the title, which leaves more room to write.
        ToolbarItem(placement: .principal) { dateTitle }
        ToolbarItem(placement: .cancellationAction) {
            Group {
            // With something to lose, Cancel drops down Save Draft and Discard, no
            // question around them: a tap outside it is Keep Writing.
            if let unsent {
                Menu("Cancel") {
                    Button("Keep as It Was") {
                        isDiscarded = true
                        draftSave?.cancel()
                        _ = UnsentEntries.shared.keep(unsent, photos: [])
                        dismiss()
                    }
                    Button(unsent.isNew ? "Delete Entry" : "Discard Edit", role: .destructive) {
                        isDiscarded = true
                        draftSave?.cancel()
                        model.discardUnsent(unsent)
                        dismiss()
                    }
                }
            } else if hasChanges {
                Menu("Cancel") {
                    // A draft is kept on this device and comes back the next time this is opened.
                    if canSaveDraft {
                        Button("Save Draft") {
                            // What's still being said goes in first.
                            Task {
                                await dictation.finish()
                                draftSave?.cancel()
                                saveDraftNow()
                                dismiss()
                            }
                        }
                    }
                    Button("Discard", role: .destructive) {
                        discardDraft()
                        dismiss()
                    }
                }
            } else {
                Button("Cancel") {
                    discardDraft()
                    dismiss()
                }
            }
            }
            .disabled(isSaving) // it's on its way
        }
        ToolbarItem(placement: .confirmationAction) {
            if isSaving {
                TypingDots(size: .small)
                    .accessibilityLabel("Saving")
                    .padding(.horizontal, 8)
            } else {
                Button("Save") { Task { await save() } }
                    .disabled(!canSave)
            }
        }
    }

    /// Photos, hashtags, moments and the draft: the rest of the composer's modifiers, apart from
    /// `body` so the compiler type-checks them on their own.
    private func photosMomentsAndDrafts<Content: View>(_ content: Content) -> some View {
        content
            .photosPicker(isPresented: $pickingPhotos, selection: libraryItems, maxSelectionCount: photoLimit - cameraItems.count,
                          selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current)
            .onChange(of: photoItems) { old, new in
                // Newly added photos go into the stack; the drawer closes to keep room for writing.
                if new.count > old.count { showsPhotoDrawer = false }
                Task { await preparePhotos() }
            }
            #if DEBUG
            .task { await attachDebugPhotos() }
            #endif
            // A hashtag's being typed: the writer's tags, to offer the ones that start that way
            // (fetched the first time, unless the hashtag row has brought them already).
            .onChange(of: editor.typedHashtag != nil) { _, typing in
                guard typing else { return }
                if recentTags.isEmpty { Task { recentTags = (try? await model.recentHashtags()) ?? [] } }
                if allTags.isEmpty { Task { allTags = ((try? await model.allHashtags()) ?? []).map(\.tag) } }
            }
            .alert("Tip", isPresented: .present($tip)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(tip ?? "")
            }
            // Photos are PRO: what PRO adds, with the plans to subscribe right there.
            .sheet(isPresented: $explainingProPhotos) { ProInfoView(feature: .photos) }
            // Settings → Entry Templates, from the empty page's "Start from a template" row.
            .sheet(isPresented: $showingTemplates, onDismiss: reloadTemplates) {
                NavigationStack {
                    EntryTemplatesView(showsBack: false)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showingTemplates = false }
                            }
                        }
                }
            }
            #if canImport(JournalingSuggestions)
            .momentPicker { view in
                AnyView(view.journalingSuggestionsPicker(isPresented: $pickingMoment) { suggestion in
                    await addMoment(suggestion)
                })
            }
            #endif
            .confirmationDialog(momentFromAnotherDay.map { "This moment is from \(Self.momentDayName($0.day, weekday: true))." } ?? "",
                                isPresented: .present($momentFromAnotherDay), titleVisibility: .visible) {
                if let pending = momentFromAnotherDay {
                    Button("Add to \(Self.momentDayName(pending.day))") {
                        date = pending.day
                        insertMoment(pending.moment)
                    }
                    Button("Add Here") { insertMoment(pending.moment) }
                    Button("Cancel", role: .cancel) {}
                }
            } message: {
                Text("Adding it to that day moves this entry there.")
            }
            .onChange(of: editor.revision) {
                isUntouchedStart = false
                scheduleDraftSave()
            }
            .onChange(of: date) { scheduleDraftSave() }
            // One entry a day: the day picked (or opened on) may have one already.
            .task(id: JournalDay(localDate: date).iso) { await followDay() }
            .alert(dayTakenNotice ?? "", isPresented: .present($dayTakenNotice)) {
                Button("Add to It", role: .cancel) {}
                Button("Pick Another Day") {
                    // Once the alert has gone: the calendar can't open over it.
                    editor.unfocus()
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        choosingDate = true
                    }
                }
            } message: {
                Text("Saving adds what you've written to the end of that day's entry.")
            }
            .onChange(of: removesExistingPhoto) { scheduleDraftSave() }
            .task { await restoreDraftPhotos() }
            .onChange(of: scenePhase) { _, phase in scenePhaseChanged(to: phase) }
            .onAppear { prepareOnAppear() }
            .task { await focusThenPrewarm() }
    }

    /// The templates to offer, and the one to show: the one used last.
    private static func currentTemplates() -> ([SavedTemplate], SavedTemplate?) {
        (EntryTemplate.offered, EntryTemplate.preferred)
    }

    /// Back from Entry Templates (the hint): what was added there is offered on this page now.
    private func reloadTemplates() {
        let (current, preferred) = Self.currentTemplates()
        templates = current
        preferredTemplate = preferred
    }

    /// On opening: links allowed or not, and the day to write.
    private func closeDown() {
        // (Only covered, by the camera.)
        guard !takingPhoto else { return }
        dictation.cancel()
        if let heldID { UnsentEntries.shared.release(heldID) }
        if case .edit(let entry) = mode, model.editingEntryDay == entry.date { model.editingEntryDay = nil }
    }

    private func prepareOnAppear() {
        editor.allowsLinks = model.me?.mayAddLinks == true
        if let unsent, heldID == nil, !hold(unsent.id) {
            // It started being sent as this opened.
            isDiscarded = true
            model.notice = "This entry is being saved. Open it again in a moment."
            dismiss()
            return
        }
        // Siri won't add to an entry while it's open here (saving would write over what it added).
        if case .edit(let entry) = mode { model.editingEntryDay = entry.date }
        if startsWithTemplate, let preferredTemplate { EntryTemplate.markUsed(preferredTemplate) }
        // Today's date in the journal's time zone, preferring the freshest source.
        guard isNew, !startsOnDay, restoredDraft?.date == nil else { return }
        let fromAccount: JournalDay? = model.me.flatMap { JournalDay($0.today) }
        if let today = model.today?.day ?? fromAccount {
            date = today.localDate
        }
    }

    /// The keyboard up once the sheet's settled, then the speech model loaded.
    private func focusThenPrewarm() async {
        // Give the sheet a moment to settle so the keyboard animates in with it (unless it's
        // already up: this composer took another's place in it).
        if !opensSettled { try? await Task.sleep(for: .milliseconds(350)) }
        editor.focus()
        // Then, once the keyboard's up, the speech model loads, so the mic records at its
        // tap. Nothing that slows the composer: no microphone, and the loading is iOS's.
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        dictation.prewarm()
    }

    private func scenePhaseChanged(to phase: ScenePhase) {
        if phase != .active { saveDraftNow() }
        // Leaving mid-recording: what was said is written in, then the draft saved again
        // (if iOS suspends the app first, that finishes when it's back).
        if phase == .background, dictation.isActive {
            Task {
                await dictation.finish()
                saveDraftNow()
            }
        }
    }

    /// The editor and what floats over it: notices low over the bar, and the empty page's
    /// question or template.
    private var editorPage: some View {
        // The bar's icons are olive, not black: there are a lot of them, next to the writing.
        RichTextEditor(model: editor, leading: barLeading, trailing: barTrailing, trailingEnd: barTrailingEnd,
                       barKey: barKey,
                       row: openRow ?? (trayInBar ? trayRow : nil))
            // With the keyboard down on an iPhone the bar's gone with it: the tray waits at the
            // page's foot instead (nothing to measure, nothing covering it).
            .overlay(alignment: .bottom) {
                if !trayInBar, openRow == nil, let trayRow {
                    trayRow.background(Color("Paper")).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: trayInBar)
            // Low in the page, over the bar: clear of the entry's first lines.
            .overlay(alignment: .bottom) {
                if let autoTagNotice {
                    Text(autoTagNotice)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: .capsule)
                        .padding(.bottom, noticeBottom)
                        .padding(.horizontal, 24)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            // Why dictation couldn't listen: a toast over the bar, not in the row.
            .overlay(alignment: .bottom) {
                if let problem = dictation.problem {
                    DictationProblemToast(problem: problem) { dictation.clearProblem() }
                        .padding(.bottom, noticeBottom)
                        .padding(.horizontal, 24)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: dictation.problem)
            .animation(.easeOut(duration: 0.2), value: editor.barCover)
            .overlay(alignment: .topLeading) {
                if editor.isEmpty {
                    Group {
                        // A question about the day being written: today, yesterday, or another by
                        // name. (A template waits in the tray over the bar, not on the page.)
                        Text(JournalDay(localDate: date).writingQuestion(today: model.today?.day ?? JournalDay(localDate: .now)))
                            .font(Font(RichText.Style.journal.baseFont))
                            .foregroundStyle(.tertiary)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .padding(.top, 16)
                    .padding(.leading, 17)
                    .padding(.trailing, 17)
                }
            }
    }

    /// The bar's left end: a selection's link buttons, or photos. (The bar's icons are the text's
    /// color, and olive only while they're on: `barIconStyle`.)
    private var barLeading: AnyView? {
        if isFormattingSelection { return linkButtons }
        return model.me?.canAddPhotos == true ? AnyView(photosButton) : AnyView(proPhotosButton)
    }

    /// The bar's right side: a selection's format buttons, or tags and links.
    private var barTrailing: AnyView {
        isFormattingSelection ? AnyView(selectionButtons) : AnyView(tagAndLinkButtons)
    }

    /// With a selection, the button that closes its formats.
    private var barTrailingEnd: AnyView? {
        isFormattingSelection ? AnyView(closeFormatsButton) : nil
    }

    /// What the bar shows depends on: when it changes, the bar's rebuilt.
    private var barKey: String {
        "\(isFormattingSelection)|\(showsFormatBar)|\(editor.isExistingLink)|\(visitURL != nil)|\(editor.hasSelection)|\(editor.isBold)|\(editor.isItalic)|\(editor.isUnderlined)|\(model.me?.mayAddLinks == true)|\(CameraPicker.isAvailable)|\(calendarRowKey)|\(attachedPhotoCount)|\(showsPhotoDrawer)|\(previews.count)|\(existingPhotoURL?.absoluteString ?? "")|\(showsHashtagBar)|\(showsAskRow)|\(canAsk)|\(editor.isEditingLink)"
    }

    /// How far up a notice floats: just over the bar's buttons.
    private var noticeBottom: CGFloat { editor.barCover + Self.noticeGap }

    /// The rows over the keyboard taking turns, and dictation's hooks into the composer: what
    /// ends a recording, its haptics, and how long a problem shows.
    private func rowsAndDictation<Content: View>(_ content: Content) -> some View {
        content
            // Held open, the format buttons go when the cursor's put somewhere else, and a
            // selection (which shows them itself) takes over from the hold.
            .onChange(of: editor.caretMoves) { showsFormatBar = false }
            .onChange(of: editor.hasSelection) { showsFormatBar = false }
            .onChange(of: editor.isEditingLink) { _, editing in
                // One row at a time (the link row also opens by selecting a link).
                if editing { showsHashtagBar = false; showsAskRow = false; showsPhotoDrawer = false }
            }
            // One row at a time: another one opening ends the recording (what was said is still
            // written in), as does the keyboard (and the bar with it) going away, or the app.
            .onChange(of: showsHashtagBar || showsAskRow || showsPhotoDrawer || editor.isEditingLink) { _, open in
                if open { dictation.stop(); dictation.clearProblem() }
            }
            .onChange(of: editor.isFocused) { _, focused in
                if !focused, dictation.state == .listening { dictation.stop() }
            }
            .onDisappear { closeDown() }
            // A tap in the hand as the recording starts, and another as it stops (Done, a held mic
            // let go, the X, or the silence limit).
            // (`.start` and `.stop` only play on watchOS: impacts, firmer to start, lighter to stop.)
            .sensoryFeedback(.impact(weight: .medium), trigger: dictation.state) { (_: Dictation.State, now: Dictation.State) in now == .listening }
            .sensoryFeedback(.impact(weight: .light), trigger: dictation.state) { (was: Dictation.State, now: Dictation.State) in was == .listening && now != .listening }
            // Why it couldn't listen is said for a while, then the row closes.
            .task(id: dictation.problem) {
                guard dictation.problem != nil else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { dictation.clearProblem() }
            }
    }

    /// The entry's date, which can be changed: for a new entry, and to move one being edited to
    /// another day.
    /// It opens a calendar under it, which marks the days that already have an entry.
    private var dateTitle: some View {
        Button {
            // The keyboard down while it's open, so the whole month fits; back up after.
            editor.unfocus()
            choosingDate = true
        } label: {
            Text(date.formatted(date: .abbreviated, time: .omitted))
                .font(.body.weight(.medium))
                .foregroundStyle(.tint)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.tint.opacity(0.12), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Entry date")
        .accessibilityValue(date.formatted(date: .complete, time: .omitted))
        .popover(isPresented: $choosingDate) { EntryDatePopover(date: $date) }
        .onChange(of: choosingDate) { _, open in
            guard !open else { return }
            // A day still being looked up may hand over to its entry: the keyboard waits for that.
            if isLookingUpDay { focusAfterLookup = true } else { editor.focus() }
        }
    }

    /// The entry's photos: its current one (editing) and those being added.
    /// The row open from the bar (one at a time), shown in the bar above its buttons so it moves
    /// with the keyboard; only when opened, so the writing area stays as large as it can.
    private var openRow: AnyView? {
        let row: AnyView? = if editor.isEditingLink {
            AnyView(LinkRow(editor: editor))
        } else if dictation.isActive {
            AnyView(DictationRow(dictation: dictation).padding(.horizontal).padding(.top, 10))
        } else if let typed = editor.typedHashtag, !hashtagCompletions(for: typed).isEmpty {
            // A hashtag being typed: the writer's tags that start that way, whatever row was open.
            AnyView(hashtagCompletionRow(hashtagCompletions(for: typed)))
        } else if showsHashtagBar {
            AnyView(hashtagSuggestions)
        } else if showsAskRow {
            AnyView(askRow)

        } else if showsPhotoDrawer, attachedPhotoCount > 0 {
            AnyView(photoBar)
        } else {
            nil
        }
        // A little space between the row and the buttons under it.
        return row.map { row in AnyView(VStack(spacing: 0) { Divider(); row }.padding(.bottom, 8)) }
    }

    /// The empty page's template, a row over the bar's buttons set like the Writing ideas rows:
    /// its name and headings, a + to put it in (a tap on the row does the same), and a quiet chevron to pick another. It rides in the bar like the
    /// rows, so it moves with the keyboard and is in place from the first frame. Gone once
    /// anything's written, and while a row or a notice is open.
    private var trayInBar: Bool { editor.isFocused || EditorHost.barIsInPage }

    private var trayRow: AnyView? {
        guard editor.isEmpty, autoTagNotice == nil, dictation.problem == nil else { return nil }
        if !template.isEmpty {
            return AnyView(VStack(spacing: 0) { Divider(); templateTray }.padding(.bottom, 4))
        }
        guard templates.isEmpty, !templateHintDismissed, !openedTemplateHint else { return nil }
        return AnyView(VStack(spacing: 0) { Divider(); templateHint }.padding(.bottom, 4))
    }

    /// No templates yet: a row like the tray's that opens Entry Templates (and its Library),
    /// with an × that puts it away for good.
    private var templateHint: some View {
        HStack(spacing: 4) {
            Button {
                openedTemplateHint = true
                showingTemplates = true
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Start from a template")
                        .font(.system(.subheadline, design: .serif, weight: .semibold))
                        .lineLimit(1)
                    Text(EntryTemplate.needsPro ? "They come with PRO. Take a look." : "Pick one from the Library, or write your own.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Entry Templates.")
            Button {
                withAnimation(.easeOut(duration: 0.2)) { templateHintDismissed = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Don't Show Templates Tip Again")
        }
        .padding(.leading)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }

    /// The photo picker's selection: the library photos only. Camera photos keep their places (and
    /// their share of the limit); newly picked ones go after what's already there.
    private var libraryItems: Binding<[PhotosPickerItem]> {
        Binding {
            photoItems.filter { !cameraItems.contains($0) }
        } set: { picked in
            let kept = photoItems.filter { cameraItems.contains($0) || picked.contains($0) }
            photoItems = kept + picked.filter { !kept.contains($0) }
        }
    }

    private var attachedPhotoCount: Int { photoItems.count + (existingPhotoURL == nil ? 0 : 1) }

    /// The bar's left on a free account: the Photos button is there, and says photos come with PRO.
    private var proPhotosButton: some View {
        Button { explainingProPhotos = true } label: {
            appIcon("slab-images")
                .frame(width: 40, height: 36)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add Photos")
        .accessibilityHint("Part of Dabble Me PRO")
    }

    /// The bar's left: Photos (PRO). With none yet, the library and (where there's one) the camera,
    /// each a tap away; with some it's their stack, which shows or hides the photo row (selected
    /// while it's open).
    @ViewBuilder
    private var photosButton: some View {
        if attachedPhotoCount == 0 {
            HStack(spacing: 2) {
                Button { pickingPhotos = true } label: {
                    appIcon("slab-images")
                        .frame(width: 40, height: 36)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add Photos")
                if CameraPicker.isAvailable || showsCameraMenuForTesting {
                    Button { takingPhoto = CameraPicker.isAvailable } label: {
                        appIcon("slab-camera")
                            .frame(width: 40, height: 36)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Take Photo")
                }
            }
        } else {
            photoStack
        }
    }

    /// Add more photos (the photo row's button): from the library, or (where there's a camera) a
    /// menu to take one or choose.
    @ViewBuilder
    private func addPhotos(@ViewBuilder label: () -> some View) -> some View {
        if CameraPicker.isAvailable || showsCameraMenuForTesting {
            Menu {
                Button { takingPhoto = CameraPicker.isAvailable } label: { Label("Take Photo", icon: "camera") }
                Button { pickingPhotos = true } label: { Label("Choose Photos", icon: "slab-images") }
            } label: {
                label()
            }
            .buttonStyle(.plain)
        } else {
            Button { pickingPhotos = true } label: { label() }
                .buttonStyle(.plain)
        }
    }

    /// UI tests: `-DabbleDebugCameraMenu YES` shows the menu on the simulator, which has no camera.
    private var showsCameraMenuForTesting: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "DabbleDebugCameraMenu")
        #else
        false
        #endif
    }

    /// With words selected (or Bold held), the bar is the formats' alone: Bold, Italic and
    /// Underline on the right, each lit while all the words have it; Link on the left
    /// (`linkButtons`). Photos, hashtags and prompts aren't for a selection, and are out of the
    /// way until it's let go.
    private var selectionButtons: some View {
        HStack(spacing: 6) {
            formatButton("Bold", .bold, isOn: editor.isBold, toggle: toggleBold)
            formatButton("Italic", .italic, isOn: editor.isItalic) { editor.toggleItalic() }
            formatButton("Underline", .underline, isOn: editor.isUnderlined) { editor.toggleUnderline() }
        }
        // (While the link's address is being typed the words aren't the keyboard's: these wait.)
        .disabled(editor.isEditingLink && !editor.hasSelection)
        .opacity(editor.isEditingLink && !editor.hasSelection ? 0.35 : 1)
    }

    /// The format bar's left, where Photos is otherwise: Link (PRO; shows or hides the link
    /// row) and, for a link that's there, Visit (the external-link symbol), which opens it.
    /// (The trash that removes it is at the far left of the link row, away from Update.)
    private var linkButtons: AnyView? {
        guard model.me?.mayAddLinks == true else { return nil }
        return AnyView(HStack(spacing: 6) {
            Button {
                if editor.isEditingLink { editor.endLink() } else { editor.beginLink() }
            } label: {
                Image(systemName: "link")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 40, height: 36)
                    .barIconStyle(isOn: editor.isEditingLink)
                    .background(editor.isEditingLink ? Color("AccentColor").opacity(0.22) : .clear, in: .capsule)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Link")
            .accessibilityAddTraits(editor.isEditingLink ? .isSelected : [])
            if editor.isEditingLink, editor.isExistingLink {
                Button {
                    if let visitURL { UIApplication.shared.open(visitURL) }
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 40, height: 36)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(visitURL == nil)
                .opacity(visitURL == nil ? 0.35 : 1)
                .accessibilityLabel("Visit Link")
            }
        })
    }

    /// The format bar's way back to the usual one, in a group of its own at the far right: it
    /// lets go of the selection (the cursor stays at its end), closes the link row and the
    /// held-open formats. Without it, the only way back from a held Bold was a tap in the text.
    private var closeFormatsButton: some View {
        Button {
            showsFormatBar = false
            editor.leaveFormatting()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 36, height: 36)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close Formatting")
    }

    /// Where Visit goes: the address in the link row, as it stands.
    private var visitURL: URL? {
        editor.isEditingLink && editor.isExistingLink ? RichTextEditorModel.normalizedURL(editor.linkText) : nil
    }

    /// One of the bar's format buttons (see `FormatButton`).
    private func formatButton(_ name: String, _ letter: FormatLetter, isOn: Bool, toggle: @escaping () -> Void) -> some View {
        FormatButton(name: name, letter: letter, isOn: isOn, toggle: toggle)
    }

    /// Bold's tap, but not the one that ends the hold that opened the format buttons.
    private func toggleBold() {
        if let boldHeldAt, Date.now.timeIntervalSince(boldHeldAt) < 0.8 { return }
        editor.toggleBold()
    }

    /// Words are selected in the entry, a link's address is being typed for some, or Bold was
    /// held: the bar shows `linkButtons` and `selectionButtons`, and nothing else.
    private var isFormattingSelection: Bool { editor.hasSelection || editor.isEditingLink || showsFormatBar }

    /// The bar's right, with nothing selected: Bold (for what's typed next), Tags (the hashtag row), Prompt
    /// (the lightbulb), then the microphone (speak the entry, iOS 26) at the far edge. Each row button is selected while its row is open; one row at a time.
    private var tagAndLinkButtons: some View {
        HStack(spacing: 6) {
            // Bold, always: for what's typed next (lit while that's bold; a tap turns it off).
            formatButton("Bold", .bold, isOn: editor.isBold, toggle: toggleBold)
                // Held: the other formats, to start typing in italics or underlined.
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                    boldHeldAt = .now
                    HoldHaptic.play()
                    showsHashtagBar = false
                    showsAskRow = false
                    showsPhotoDrawer = false
                    showsFormatBar = true
                })
                .accessibilityAction(named: "Show Italic and Underline") { showsFormatBar = true }
            Button {
                // Not the tap that ends a hold.
                if heldTagIcon { heldTagIcon = false; return }
                showsHashtagBar.toggle()
                if showsHashtagBar {
                    showsPhotoDrawer = false
                    showsAskRow = false
                    editor.endLink()
                    Task { recentTags = (try? await model.recentHashtags()) ?? [] }
                    Task { if allTags.isEmpty { allTags = ((try? await model.allHashtags()) ?? []).map(\.tag) } }
                    Task { await suggestHashtags() }
                }
            } label: {
                appIcon("slab-tag")
                    .frame(width: 40, height: 36)
                    .barIconStyle(isOn: showsHashtagBar)
                    .background(showsHashtagBar ? Color("AccentColor").opacity(0.22) : .clear, in: .capsule)
            }
            .buttonStyle(.plain)
            // Held: tags the entry's own words with the hashtags they match, in one go.
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                heldTagIcon = true
                HoldHaptic.play()
                Task { await tagMatchingWords() }
            })
            .accessibilityLabel("Hashtags")
            .accessibilityAddTraits(showsHashtagBar ? .isSelected : [])
            .accessibilityAction(named: "Tag Matching Words") { Task { await tagMatchingWords() } }
            // "What should I write about?": what was on the calendar that day (for everyone)
            // and, where there's one to be had, a question to answer.
            Button {
                // Not the tap that ends a hold.
                if heldAskIcon { heldAskIcon = false; return }
                showsAskRow.toggle()
                if showsAskRow {
                    askRowHeight = 0
                    firstEvent = nil
                    hasAgenda = false
                    showsHashtagBar = false
                    showsPhotoDrawer = false
                    editor.endLink()
                    question = nil
                    askError = nil
                    if canAsk { Task { await ask() } }
                }
            } label: {
                appIcon("slab-lightbulb")
                    .frame(width: 40, height: 36)
                    .barIconStyle(isOn: showsAskRow)
                    .background(showsAskRow ? Color("AccentColor").opacity(0.22) : .clear, in: .capsule)
            }
            .buttonStyle(.plain)
            // Held: Apple's moments open straight away (iPhone). (The template is on the empty page.)
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                guard Moment.isAvailable else { return }
                heldAskIcon = true
                HoldHaptic.play()
                showsAskRow = false
                pickingMoment = true
            })
            // Moments opened mid-hold can cancel the tap that would clear the flag.
            .onChange(of: pickingMoment) { _, picking in if !picking { heldAskIcon = false } }
            .accessibilityLabel("Prompt")
            .accessibilityHint("Shows what was on your calendar that day and a question to write about")
            .accessibilityAddTraits(showsAskRow ? .isSelected : [])
            .accessibilityActions {
                if Moment.isAvailable { Button("Journaling Suggestions") { pickingMoment = true } }
            }
            if Dictation.isSupported, DictationSettings.isEnabled { dictationButton }
        }
    }

    /// Speak the entry: starts the recording, and stops it to have it written in. Selected while on.
    /// Its own view, watching the dictation itself: the bar isn't rebuilt when it starts, which
    /// would take the button out from under a finger holding it.
    private var dictationButton: some View {
        DictationMicButton(dictation: dictation, start: startDictation, closeRows: closeRowsForDictation)
    }

    /// One row at a time: dictation's takes over. A hold closes them once it's let go instead,
    /// since closing one rebuilds the bar, taking the mic out from under the finger.
    private func closeRowsForDictation() {
        showsHashtagBar = false
        showsAskRow = false
        showsPhotoDrawer = false
        editor.endLink()
    }

    private func startDictation(closingRows: Bool) {
        if closingRows { closeRowsForDictation() }
        // The writer's hashtags, as names to expect (asked for again once it's said).
        if allTags.isEmpty { Task { allTags = ((try? await model.allHashtags()) ?? []).map(\.tag) } }
        if recentTags.isEmpty { Task { recentTags = (try? await model.recentHashtags()) ?? [] } }
        // Settings → Dictation's own words first, then the hashtags.
        dictation.start(style: DictationSettings.style,
                        hints: { Dictation.expected(words: DictationSettings.words, recentTags: recentTags, allTags: allTags) },
                        canListen: { editor.isFocused }) { editor.insertDictated($0) }
    }

    /// The photo stack's thumbnails, fanned. Its own view so the compiler can type-check the
    /// stack's button in time (Xcode 27.3 gave up on it inline).
    private func photoStackThumbnails(_ thumbs: [PhotosPickerItem]) -> some View {
        let firstIndex = existingPhotoURL == nil ? 0 : 1
        return ZStack {
            if thumbs.count < 3, let existingPhotoURL {
                AsyncImage(url: existingPhotoURL) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.2) }
                    .stackedThumbnail(index: 0)
            }
            ForEach(Array(thumbs.enumerated()), id: \.offset) { index, item in
                Group {
                    if let preview = previews[item] { preview.resizable().scaledToFill() } else { Color.secondary.opacity(0.2) }
                }
                .stackedThumbnail(index: index + firstIndex)
            }
        }
    }

    /// The attached photos as a little stack; tap to show or hide the photo row. Held, it goes
    /// straight to the library to choose more (no menu on the way).
    private var photoStack: some View {
        let thumbs = Array(photoItems.prefix(3))
        return Button {
            // Not the tap that ends a hold.
            if heldPhotoStack { heldPhotoStack = false; return }
            showsPhotoDrawer.toggle()
            if showsPhotoDrawer { showsHashtagBar = false; showsAskRow = false; editor.endLink() } // one row at a time
        } label: {
            HStack(spacing: 8) {
                photoStackThumbnails(thumbs)
                    .frame(width: 40, height: 34)
                Text("\(attachedPhotoCount)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .barIconStyle(isOn: showsPhotoDrawer)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 1)
            .background(showsPhotoDrawer ? Color("AccentColor").opacity(0.22) : .clear, in: .capsule)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
            heldPhotoStack = true
            HoldHaptic.play()
            pickingPhotos = true
        })
        .onChange(of: pickingPhotos) { _, picking in if !picking { heldPhotoStack = false } }
        .accessibilityLabel("Photos")
        .accessibilityValue(attachedPhotoCount == 1 ? "1 photo" : "\(attachedPhotoCount) photos")
        .accessibilityAddTraits(showsPhotoDrawer ? .isSelected : [])
        .accessibilityHint(showsPhotoDrawer ? "Hides the photos" : "Shows the photos")
        .accessibilityAction(named: "Choose Photos") { pickingPhotos = true }
    }

    /// Makes it obvious the app is working (photo uploads can take a while on cellular).
    private var savingOverlay: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 12) {
                TypingDots(size: .large)
                Text(savingMessage)
                    .font(.headline)
                    .monospacedDigit()
                if !photos.isEmpty {
                    Text("Keep the app open until this finishes.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
        }
        .accessibilityElement(children: .combine)
    }

    private var savingMessage: String {
        guard let uploadedCount, !photos.isEmpty else { return "Saving…" }
        if uploadedCount >= photos.count { return "Saving entry…" }
        return photos.count == 1 ? "Uploading photo…" : "Uploading photo \(uploadedCount + 1) of \(photos.count)…"
    }

    /// Tags to tap in: on-device suggestions for what's written (where Apple Intelligence is on;
    /// they come by themselves as the row opens) and the writer's tags that match a word in the
    /// entry (both highlighted), then the most recently used tags. A tag already in the entry
    /// isn't offered again.
    private var hashtagSuggestions: some View {
        let text = editor.plainText
        var seen = Set(JournalIntelligence.hashtags(in: text).map { $0.lowercased() })
        // In the order they're known: the writer's own tags that are words in the entry (there
        // at once), then the ones suggested on the device (which take a moment), then the
        // recent ones. Each kind keeps its place, so the first don't move when the next arrive.
        let matched = matchedTags
        seen.formUnion(matched.map { $0.lowercased() })
        let suggested = suggestedTags.filter { seen.insert($0.lowercased()).inserted }
        let recent = recentTags.filter { seen.insert($0.lowercased()).inserted }
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                // All of the matched ones in one go: only while there are some.
                if !matched.isEmpty {
                    rowButton("Auto Tag") {
                        Task { await tagMatchingWords() }
                        showTipOnce("tag", "Next time, touch and hold the tag button to auto tag the words that match your hashtags straight away.")
                    }
                    .accessibilityHint("Tags the words in the entry that match your hashtags")
                }
                ForEach(matched, id: \.self) { hashtagPill($0, highlighted: true) }
                // Where the suggestions will go, while they're looked for.
                if isSuggestingTags {
                    TypingDots(size: .small)
                        .frame(height: 30)
                        .accessibilityLabel("Suggesting hashtags")
                }
                ForEach(suggested, id: \.self) { hashtagPill($0, highlighted: true) }
                ForEach(recent, id: \.self) { hashtagPill($0, highlighted: false) }
                if matched.isEmpty, suggested.isEmpty, recent.isEmpty, !isSuggestingTags {
                    Text("Your hashtags will show here.")
                        .foregroundStyle(.secondary)
                        .frame(height: 30)
                }
            }
            .font(.subheadline)
            .padding(.horizontal)
            .padding(.top, 8)
        }
        .scrollIndicators(.hidden)
        // Its own height: a horizontal scroll view would otherwise stretch to share the editor's.
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The writer's hashtags that start with what's being typed after a "#" ("#hik": hiking,
    /// Hike), the recently used first. Not the one typed out in full already, and none when
    /// nothing of theirs starts that way: it's a new tag, and the row stays out of its way.
    private func hashtagCompletions(for typed: String) -> [String] {
        Self.hashtagCompletions(for: typed, from: recentTags + allTags)
    }

    static func hashtagCompletions(for typed: String, from tags: [String], limit: Int = 20) -> [String] {
        let prefix = typed.lowercased()
        var seen: Set<String> = [prefix]
        return Array(tags.filter { $0.lowercased().hasPrefix(prefix) && seen.insert($0.lowercased()).inserted }.prefix(limit))
    }

    /// Shown by itself while a hashtag is being typed: a tap finishes it.
    private func hashtagCompletionRow(_ tags: [String]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(tags, id: \.self) { tag in
                    Button("#\(tag)") { editor.completeHashtag(tag) }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(.accentColor)
                        .accessibilityHint("Finishes the hashtag you're typing")
                }
            }
            .font(.subheadline)
            .padding(.horizontal)
            .padding(.top, 8)
        }
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("HashtagCompletions")
    }

    private func hashtagPill(_ tag: String, highlighted: Bool) -> some View {
        Button("#\(tag)") {
            editor.addHashtag(tag)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(highlighted ? .accentColor : .secondary)
        .accessibilityHint("Adds this hashtag to the entry")
    }

    /// The writer's own hashtags that are words in the entry and aren't tagged in it yet: what
    /// "Auto Tag" and the held tag button tag.
    private var matchedTags: [String] {
        let text = editor.plainText
        var seen = Set(JournalIntelligence.hashtags(in: text).map { $0.lowercased() })
        return JournalIntelligence.tags(allTags + recentTags, matchingWordsIn: text).filter { seen.insert($0.lowercased()).inserted }
    }

    // MARK: - Ask Me

    /// Always, with Apple Intelligence on: before there's much written, the prompt comes from recent
    /// entries (like Today's); after, it's mostly about the draft. Without it, a new entry still
    /// has today's prompt to show.
    private var canAsk: Bool {
        JournalIntelligence.isEnabled(for: model.me) || (isNew && todaysPrompt != nil)
    }

    /// The prompt on Today's card: the one written for today on the device when there is one,
    /// otherwise the day's general prompt.
    private var todaysPrompt: String? {
        guard let today = model.today else { return nil }
        let defaults = UserDefaults.standard
        if JournalIntelligence.isEnabled(for: model.me), defaults.string(forKey: "ai.prompt.day") == today.date,
           let personal = defaults.string(forKey: "ai.prompt.text"), !personal.isEmpty { return personal }
        return today.prompt
    }

    /// One question about the draft (Apple Intelligence, on the device): Insert puts it in the entry.
    /// For another, close the row and open it again.
    private var askRow: some View {
        // Its heading stays put, flush under the bar's line; what's under it (the question, then
        // the day's events) is the part that scrolls when there's more than fits.
        VStack(alignment: .leading, spacing: 0) {
            Text("Writing ideas")
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.tint)
                .padding(.horizontal)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { askHeadingHeight = $0 }
            askRowContent
            // The last row, set like the events over it, and kept in view under them when a busy
            // day scrolls. (No line when there's nothing over it.)
            if Moment.isAvailable {
                VStack(spacing: 0) {
                    if askRowHeight > 1 { Divider().padding(.horizontal) }
                    momentsLine
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { momentsFootHeight = $0 }
            }
        }
    }

    private var askRowContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if canAsk { askLine }
                CalendarRow(day: date, hidesWhenEmpty: canAsk || Moment.isAvailable, space: Self.askRowSpace, changed: { hasEvents in
                    hasAgenda = hasEvents
                    if !hasEvents { firstEvent = nil }
                    calendarRowKey += 1
                }, measured: { firstEvent = $0 }) { event in
                    editor.addQuestion(event.title)
                    showsAskRow = false
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { askRowHeight = $0 }
            .coordinateSpace(.named(Self.askRowSpace))
        }
        .scrollBounceBehavior(.basedOnSize)
        // (A busy day runs past the row's foot: its scroll bar shows for a moment, to say so. Once
        // the events are in, not as the row opens: then there's nothing yet to scroll.)
        .scrollIndicatorsFlash(trigger: calendarRowKey)
        .frame(height: askRowScrollHeight)
    }

    /// As tall as what's in it, up to the prompt and `visibleEvents` of the day's events (the
    /// prompt growing makes the row taller, so the events stay where they are), and never past
    /// `askRowMaxHeight`.
    private var askRowScrollHeight: CGFloat {
        var most = max(Self.askRowMaxHeight - askHeadingHeight - (Moment.isAvailable ? momentsFootHeight : 0), 44)
        if let firstEvent { most = min(most, firstEvent.minY + firstEvent.height * Self.visibleEvents) }
        return min(max(askRowHeight, 1), most)
    }

    private func insertQuestion() {
        guard let question, !isAsking else { return }
        editor.addQuestion(question)
        self.question = nil
        showsAskRow = false
    }

    /// "Journaling Suggestions": Apple's sheet of moments from the phone (photos, places,
    /// workouts, music, people), which hands over only the one moment picked. Its words go in on
    /// every plan; its photos with PRO. Bold, with sparkles (Paul's pick, 2026-12-14) and a quiet line saying what's in it,
    /// so it reads as a way in rather than one more idea. (Apple's own name for it; no Apple
    /// logo, which App Review doesn't allow in an app's UI.)
    private var momentsLine: some View {
        Button {
            pickingMoment = true
        } label: {
            HStack(spacing: 12) {
                ideaIcon("slab-sparkles")
                VStack(alignment: .leading, spacing: 1) {
                    Text("Journaling Suggestions")
                        .font(.system(.subheadline, design: .serif, weight: .semibold))
                        .lineLimit(1)
                    Text("Photos, places, workouts, music")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                appIcon("slab-angle-right")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 12, height: 12)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal)
            .padding(.vertical, 11)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Journaling Suggestions")
        .accessibilityHint("Opens your iPhone's suggestions: photos, places, workouts and music to write about")
    }

    /// The icon at the start of a row in Writing ideas (a moment), in a column of its own: one of
    /// the app's Slab icons, like the rest of the panel's.
    private func ideaIcon(_ name: String) -> some View {
        appIcon(name)
            .resizable()
            .scaledToFit()
            .frame(width: 18, height: 18)
            .foregroundStyle(.tint)
            .frame(width: 22)
            .accessibilityHidden(true)
    }

    #if canImport(JournalingSuggestions)
    /// The picked moment: its words where the cursor is, its photos with the others (PRO), or a
    /// word about PRO when a free account picked one with photos.
    private func addMoment(_ suggestion: JournalingSuggestion) async {
        guard !isDiscarded else { return }
        let canAddPhotos = model.me?.canAddPhotos == true
        let room = canAddPhotos ? max(photoLimit - photoItems.count, 0) : 0
        // Save waits for the moment's photos, from the first read to the last attached.
        isLoadingPhotos = true
        defer { isLoadingPhotos = false }
        var moment = await Moment.from(suggestion, photoLimit: room)
        guard !isDiscarded else { return }
        // Links (PRO): places link to Apple Maps as they are; songs and podcast episodes are
        // looked up first.
        if model.me?.mayAddLinks == true {
            let model = model
            moment = await MomentLinks.adding(to: moment, spotify: { await model.spotifyLinks(for: $0) })
            guard !isDiscarded else { return }
        }
        showsAskRow = false
        // From another day than the entry's: asked which day it goes on. (Same day: no question.)
        if let day = moment.day(otherThan: date) {
            // After Apple's sheet has gone: a dialog asked for while it's still closing is dropped.
            try? await Task.sleep(for: .milliseconds(450))
            guard !isDiscarded else { return }
            momentFromAnotherDay = (moment, day)
        } else {
            insertMoment(moment)
        }
    }
    #endif

    /// "Tue, Nov 18" (`weekday`) or "Nov 18", with the year when it isn't this one.
    private static func momentDayName(_ day: Date, weekday: Bool = false) -> String {
        var style = Date.FormatStyle().month(.abbreviated).day()
        if weekday { style = style.weekday(.abbreviated) }
        if !Calendar.current.isDate(day, equalTo: .now, toGranularity: .year) { style = style.year() }
        return day.formatted(style)
    }

    /// The moment's words where the cursor is, its photos with the others (PRO).
    private func insertMoment(_ moment: Moment) {
        let canAddPhotos = model.me?.canAddPhotos == true
        // (Links are PRO: a free account's lines go in plain.)
        let lines = model.me?.mayAddLinks == true ? moment.linkedLines() : moment.lines().map { Moment.Line(text: $0) }
        editor.addMoment(heading: moment.heading, lines: lines)
        for reflection in moment.reflections { editor.addQuestion(reflection) }
        var added = 0
        for photo in moment.photos where photoItems.count < photoLimit {
            attachPrepared(photo)
            added += 1
        }
        if !canAddPhotos {
            // (Not while the account is still loading: it may well be PRO.)
            if moment.photoCount > 0, model.me != nil { explainingProPhotos = true }
        } else if moment.photoCount > added {
            let left = moment.photoCount - added
            error = left == 1 ? "1 photo from that moment wasn't added (an entry holds \(photoLimit))."
                : "\(left) photos from that moment weren't added (an entry holds \(photoLimit))."
        }
    }

    /// The template tray over the bar on an empty page (Settings → Entry Templates): the one used
    /// last, by name, its headings on one line, and Use. With two or more, Change picks another
    /// (and puts it in).
    private var templateTray: some View {
        let name = preferredTemplate?.name ?? EntryTemplate.defaultName
        return HStack(spacing: 4) {
            Button {
                if let preferredTemplate { use(preferredTemplate) }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(.subheadline, design: .serif, weight: .semibold))
                        .lineLimit(1)
                    Text(EntryTemplate.headings(template))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Use \(name)")
            .accessibilityHint("Adds it to the entry.")
            if templates.count > 1 {
                Menu {
                    ForEach(templates) { item in
                        Button { use(item) } label: {
                            // The one the row shows is checked.
                            if item.id == preferredTemplate?.id {
                                Label(item.name, systemImage: "checkmark")
                            } else {
                                Text(item.name)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 36)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Change Template")
            }
            Button {
                if let preferredTemplate { use(preferredTemplate) }
            } label: {
                appIcon("slab-plus")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 14, height: 14)
                    .foregroundStyle(.tint)
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true) // the row's own button says it
        }
        .padding(.leading)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }

    /// Puts a template in the empty page, and remembers it as the one to show next time.
    private func use(_ item: SavedTemplate) {
        EntryTemplate.markUsed(item)
        editor.addTemplate(item.runs)
        editor.focus()
    }

    /// A small filled button at the right of a row over the keyboard ("Auto Tag").
    private func rowButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color("OnAccent"))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.tint, in: .capsule)
            .buttonStyle(.plain)
    }

    /// A tip shown the first time a button is used that has a touch-and-hold shortcut, and not again.
    private func showTipOnce(_ name: String, _ words: String) {
        let key = "tips.shown.\(name)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        tip = words
    }

    /// The question, set like the events under it but from the left edge: a tap on the row puts
    /// it in the entry. (The row's heading, "Writing ideas", is over it and the events alike.)
    private var askLine: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                if isAsking {
                    TypingDots(size: .small)
                    Text("Generating prompt…")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                } else if let question {
                    // Regular weight, like the events under it: bold read as a second heading.
                    Text(question)
                        .font(.system(.subheadline, design: .serif))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("AskMeQuestion")
                        // (A tap on it, VoiceOver's too, is the row's.)
                        .accessibilityHint("Adds the question to your entry to answer")
                    appIcon("slab-plus")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 12, height: 12)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                } else {
                    Text(askError ?? "")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.subheadline)
            // As tall as what it holds: a line while the question's being written, then the
            // question's own two or three. The row grows upward for it (it sits on the bar), so
            // the events under it stay where they are.
            .contentShape(.rect)
            .onTapGesture {
                if question != nil { insertQuestion() }
            }
        }
        .padding(.horizontal)
        // A little room under the heading.
        .padding(.top, 6)
        // Under it: the events, or straight away the Journaling Suggestions row's line, which
        // needs room to clear the prompt's descenders.
        .padding(.bottom, hasAgenda ? 6 : (Moment.isAvailable ? 11 : 0))
        .animation(.easeOut(duration: 0.2), value: question)
    }

    private func ask() async {
        guard !isAsking else { return }
        // A new entry with nothing written yet: the prompt Today showed, first, so it can be
        // seen again without leaving the draft. (And the only one without Apple Intelligence.)
        let usesAI = JournalIntelligence.isEnabled(for: model.me)
        if isNew, let todaysPrompt, !usesAI || (editor.isEmpty && !askedQuestions.contains(todaysPrompt)) {
            question = todaysPrompt
            askedQuestions.append(todaysPrompt)
            askError = nil
            return
        }
        isAsking = true
        defer { isAsking = false }
        do {
            let today = model.today?.day ?? JournalDay(localDate: .now)
            if recentForPrompts == nil {
                // Not the entry being edited: it's the draft already.
                let editing: Int? = if case .edit(let entry) = mode { entry.id } else { nil }
                let recent = ((try? await model.recentEntries()) ?? []).filter { $0.id != editing }
                recentForPrompts = JournalIntelligence.dated(recent, today: today)
                curatedPrompts = await model.curatedPrompts()
            }
            let next = try await JournalIntelligence.followUpQuestion(for: editor.plainText, recent: recentForPrompts ?? [],
                                                                      curated: curatedPrompts, today: today, asked: askedQuestions)
            question = next
            askedQuestions.append(next)
            askError = nil
        } catch is CancellationError {
        } catch {
            question = nil
            askError = error.localizedDescription
        }
    }

    /// The tag icon held, or the hashtag row's "Auto Tag": every hashtag the writer has used
    /// that's a word in the entry gets its "#" there ("Dinner with Leo" → "Dinner with #Leo").
    /// Only their own tags and the entry's own words: nothing's suggested, made up or added at
    /// the end.
    private func tagMatchingWords() async {
        if allTags.isEmpty { allTags = ((try? await model.allHashtags()) ?? []).map(\.tag) }
        let text = editor.plainText
        let inEntry = Set(JournalIntelligence.hashtags(in: text).map { $0.lowercased() })
        // (With the recent ones, as the row matches them: the list of all may still be on its way.)
        let matching = JournalIntelligence.tags(allTags + recentTags, matchingWordsIn: text).filter { !inEntry.contains($0.lowercased()) }
        let tagged = editor.tagWords(matching: matching)
        let notice = tagged.isEmpty ? "No words match your hashtags"
                                    : "Tagged " + ListFormatter.localizedString(byJoining: tagged.map { "#\($0)" })
        withAnimation(.easeOut(duration: 0.15)) { autoTagNotice = notice }
        UIAccessibility.post(notification: .announcement, argument: notice)
        try? await Task.sleep(for: .seconds(2.5))
        if autoTagNotice == notice { withAnimation(.easeOut(duration: 0.3)) { autoTagNotice = nil } }
    }

    /// Suggestions for what's written so far (on the device, where Apple Intelligence is on),
    /// each time the hashtag row opens. Quietly: with none that fit, or none to be had, the row
    /// just has the recent hashtags.
    private func suggestHashtags() async {
        let text = editor.plainText
        guard JournalIntelligence.canSuggestHashtags(for: model.me), !isSuggestingTags,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isSuggestingTags = true
        defer { isSuggestingTags = false }
        guard let existing = try? await model.allHashtags().map(\.tag),
              let suggested = try? await JournalIntelligence.suggestHashtags(for: text, from: existing, firstName: model.me?.firstName) else { return }
        suggestedTags = suggested
    }

    /// One compact row: thumbnails, "Add More", and the count (several photos become a collage).
    /// Add more first (while there's room; the picker keeps count), then each photo with its X.
    private var photoBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                if photoItems.count < photoLimit {
                    // The thumbnails' size, in the accent.
                    addPhotos {
                        appIcon("slab-images")
                            .foregroundStyle(Color("OnAccent"))
                            .frame(width: 56, height: 56)
                            .background(Color.accentColor, in: .rect(cornerRadius: 8))
                    }
                    .accessibilityLabel("Add More Photos")
                }
                if let existingPhotoURL {
                    existingThumbnail(existingPhotoURL)
                }
                ForEach(photoItems, id: \.self) { item in
                    thumbnail(for: item)
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The entry's current photo when editing; the X removes it on save.
    private func existingThumbnail(_ url: URL) -> some View {
        ZStack(alignment: .topTrailing) {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.secondary.opacity(0.12)
            }
            .frame(width: 56, height: 56)
            .clipShape(.rect(cornerRadius: 8))

            Button {
                removesExistingPhoto = true
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.6))
                    .padding(3)
            }
            .accessibilityLabel("Remove current photo")
            .disabled(isSaving)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Current photo")
    }

    @ViewBuilder
    private func thumbnail(for item: PhotosPickerItem) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let preview = previews[item] {
                    preview.resizable().scaledToFill()
                } else {
                    ZStack {
                        Color.secondary.opacity(0.12)
                        TypingDots(size: .small)
                    }
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(.rect(cornerRadius: 8))

            Button {
                cameraItems.removeAll { $0 == item }
                photoItems.removeAll { $0 == item }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.6))
                    .padding(3) // inside the corner: the photo strip clips anything outside it
            }
            .accessibilityLabel("Remove photo")
            .disabled(isSaving)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selected photo")
    }

    #if DEBUG
    /// UI tests and screenshots: `-DabbleDebugComposePhotoURLs "url1,url2"` attaches those images
    /// as if picked (the system photo picker runs out of process, out of a UI test's reach).
    private func attachDebugPhotos() async {
        guard photoItems.isEmpty,
              let raw = UserDefaults.standard.string(forKey: "DabbleDebugComposePhotoURLs") else { return }
        isLoadingPhotos = true
        defer { isLoadingPhotos = false }
        var items: [PhotosPickerItem] = []
        for (index, string) in raw.split(separator: ",").enumerated() {
            guard let url = URL(string: String(string)) else { continue }
            // A few tries: the simulator's network drops one now and then, which cost a shot a photo.
            var loaded: PreparedPhoto?
            for _ in 0..<3 where loaded == nil {
                if let (data, _) = try? await URLSession.shared.data(from: url) { loaded = try? PhotoPreparer.prepare(data) }
            }
            guard let photo = loaded else { continue }
            let item = PhotosPickerItem(itemIdentifier: "debug-\(index)")
            prepared[item] = photo
            previews[item] = UIImage(data: photo.thumbnail).map(Image.init(uiImage:))
            items.append(item)
        }
        photoItems = items
    }
    #endif

    /// A photo from the camera joins the picked ones, prepared the same way.
    private func addCameraPhoto(_ image: UIImage) async {
        guard photoItems.count < photoLimit else { return }
        isLoadingPhotos = true
        defer { isLoadingPhotos = false }
        let photo = await Task.detached(priority: .userInitiated) {
            image.jpegData(compressionQuality: 0.95).flatMap { try? PhotoPreparer.prepare($0) }
        }.value
        guard let photo else { error = "The photo couldn't be added."; return }
        attachPrepared(photo)
    }

    /// Outside the photo picker (camera, moments): under a made-up identifier it doesn't know.
    private func attachPrepared(_ photo: PreparedPhoto) {
        let item = PhotosPickerItem(itemIdentifier: "added-\(UUID().uuidString)")
        prepared[item] = photo
        previews[item] = UIImage(data: photo.thumbnail).map(Image.init(uiImage:))
        cameraItems.append(item)
        photoItems.append(item)
    }

    /// Prepares newly picked photos (downscale, strip location) and forgets removed ones.
    private func preparePhotos() async {
        let current = Set(photoItems)
        cameraItems.removeAll { !current.contains($0) }
        prepared = prepared.filter { current.contains($0.key) }
        previews = previews.filter { current.contains($0.key) }
        draftPhotoNames = draftPhotoNames.filter { current.contains($0.key) }
        // (A photo added or taken away is a change to the draft, as words are.)
        defer { scheduleDraftSave() }
        let pending = photoItems.filter { prepared[$0] == nil }
        guard !pending.isEmpty else { return }

        isLoadingPhotos = true
        defer { isLoadingPhotos = false }
        var failed = 0
        for item in pending {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw PhotoError.unreadable }
                let photo = try await Task.detached(priority: .userInitiated) { try PhotoPreparer.prepare(data) }.value
                if photoItems.contains(item) {
                    prepared[item] = photo
                    previews[item] = UIImage(data: photo.thumbnail).map(Image.init(uiImage:))
                }
            } catch {
                failed += 1
                photoItems.removeAll { $0 == item }
            }
        }
        if failed > 0 {
            error = failed == 1 ? "One photo couldn't be added." : "\(failed) photos couldn't be added."
        }
    }

    // MARK: - Drafts

    /// Editing an entry with formatting the app can't hold (styles, quotes, images in the text…):
    /// it's shown without it, and saving keeps it that way.
    private var isSimplified: Bool {
        if case .edit(let entry) = mode { entry.documentSimplified == true } else { false }
    }

    private var simplifiedBanner: some View {
        Label("Some previous formatting may be lost if you edit.", icon: "slab-triangle-exclamation")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.5))
            .accessibilityIdentifier("SimplifiedBanner")
    }

    /// Why this entry's still on the phone, or what's to be sorted out.
    private var unsentBanner: some View {
        Label(unsent?.problem ?? "Only on this iPhone for now. It'll save to Dabble Me when it can.",
              systemImage: unsent?.problem == nil ? "iphone" : "exclamationmark.circle")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.5))
            .accessibilityIdentifier("UnsentBanner")
    }

    private var draftBanner: some View {
        HStack(spacing: 12) {
            Label("Restored your unsaved draft.", systemImage: "clock.arrow.circlepath")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Start Over") {
                if let startingText {
                    editor.replace(withTyped: startingText, atFirstBlank: startsWithTemplate)
                } else {
                    editor.replace(with: originalBlocks)
                }
                // The draft's photos go with it (ones added since stay), and a removed photo's back.
                // keptDraft stays true after the draft was written, and removing those photos
                // schedules another save. Without clearing it, that save writes the draft again.
                keptDraft = false
                photoItems.removeAll { $0.itemIdentifier?.hasPrefix("draft-") == true }
                removesExistingPhoto = false
                DraftStore.clear(draftKey)
                restoredDraft = nil
                isUntouchedStart = startingText != nil
            }
            .font(.footnote.weight(.semibold))
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.5))
    }

    private func scheduleDraftSave() {
        draftSave?.cancel()
        draftSave = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            saveDraftNow()
        }
    }

    /// Discarding is final: nothing still pending (or fired while the sheet closes) saves it again.
    private func discardDraft() {
        isDiscarded = true
        draftSave?.cancel()
        DraftStore.clear(draftKey)
    }

    private func saveDraftNow() {
        guard !isSaving, !isDiscarded,
              editor.isDirty || restoredDraft != nil || keptDraft || !photoItems.isEmpty || removesExistingPhoto,
              restoredDraft?.photos?.isEmpty != false || draftPhotosLoaded else { return }
        keptDraft = true
        let blocks = editor.blocks
        let named = namedPhotos()
        // One that's still to be sent keeps its changes itself (and, until Save, the photos it had).
        if unsent != nil {
            if !blocks.isEmpty || !named.isEmpty { _ = UnsentEntries.shared.keep(written(photos: named), photos: named, dropsOthers: false) }
            return
        }
        // The account's known now. (Not over a draft it already had, which this didn't open with.)
        var account = draftAccount
        if account == nil, let known = UnsentEntries.shared.accountID,
           DraftStore.load(DraftStore.key(forEntry: entryID, account: known)) == nil {
            account = known
            draftAccount = known
        }
        guard let draftKey = DraftStore.key(forEntry: entryID, account: account) else { return }
        if blocks.isEmpty, named.isEmpty, !removesExistingPhoto {
            DraftStore.clear(draftKey)
        } else {
            DraftStore.savePhotos(named, key: draftKey)
            DraftStore.save(.init(blocks: blocks, typed: editor.typedRuns, date: isNew || movedTo != nil ? JournalDay(localDate: date).iso : nil,
                                  savedAt: Date(), photos: named.isEmpty ? nil : named.map(\.name),
                                  removesPhoto: removesExistingPhoto ? true : nil), key: draftKey)
        }
    }

    /// The photos ready so far, each with its file's name (one still being prepared joins the
    /// draft once it is).
    private func namedPhotos() -> [(name: String, photo: PreparedPhoto)] {
        photoItems.compactMap { item in
            guard let photo = prepared[item] else { return nil }
            let name = draftPhotoNames[item] ?? UUID().uuidString
            draftPhotoNames[item] = name
            return (name, photo)
        }
    }

    /// What's written here, as an entry to be sent.
    private func written(photos: [(name: String, photo: PreparedPhoto)]) -> UnsentEntry {
        var item = unsent ?? UnsentEntry(id: UUID(), date: JournalDay(localDate: date).iso, blocks: [], savedAt: .now)
        if unsent == nil, case .edit(let entry) = mode {
            item.entryID = entry.id
            item.baseVersion = entry.bodyVersion
            item.baseBlocks = entry.document
            item.date = entry.date
        }
        if item.isNew { item.date = JournalDay(localDate: date).iso }
        item.key = saveKey
        item.blocks = editor.blocks
        item.typed = editor.typedRuns
        item.photos = photos.map(\.name)
        return item
    }

    /// The unsent entry this composer has, kept from being sent until it closes.
    private func hold(_ id: UUID) -> Bool {
        guard UnsentEntries.shared.hold(id) else { return false }
        if let heldID, heldID != id { UnsentEntries.shared.release(heldID) }
        heldID = id
        return true
    }

    /// A restored draft's photos, back in the stack as they were: read from disk once the
    /// composer's open (not while it's being built), under made-up identifiers like the camera's.
    private func restoreDraftPhotos() async {
        guard !restoredDraftPhotos, let names = restoredDraft?.photos, !names.isEmpty else { return }
        restoredDraftPhotos = true
        // (Save waits for them, as for a photo being prepared: saved without them, the entry would
        // lose them, the draft going with the save.)
        isLoadingPhotos = true
        defer { isLoadingPhotos = false }
        let key = draftKey
        let loaded = if let unsent {
            UnsentEntries.shared.photos(of: unsent)
        } else {
            await Task.detached(priority: .userInitiated) { key.map { DraftStore.loadPhotos(names, key: $0) } ?? [] }.value
        }
        defer { draftPhotosLoaded = true }
        // Start Over or Discard may have won while the files were being read.
        guard !isDiscarded, restoredDraft != nil else { return }
        var items: [PhotosPickerItem] = []
        for (name, photo) in loaded.prefix(photoLimit) {
            let item = PhotosPickerItem(itemIdentifier: "draft-\(name)")
            // Prepared before it joins the stack, so it's never sent to the photo library to load.
            prepared[item] = photo
            previews[item] = UIImage(data: photo.thumbnail).map(Image.init(uiImage:))
            draftPhotoNames[item] = name
            items.append(item)
        }
        guard !items.isEmpty else { return }
        cameraItems.append(contentsOf: items)
        photoItems = items + photoItems
    }

    /// One entry a day (`dayChanged`, from `NewEntryComposer`): when the composer's day has an
    /// entry and nothing's been written here, that entry opens to edit in its place. Editing one
    /// that way, a day without an entry opens a new one for it (rather than moving this one
    /// there), and a fresher copy of the same entry (edited elsewhere) replaces the one shown.
    /// Something written in a new entry stays, with a word that saving adds it to the day's entry.
    private func followDay() async {
        guard let dayChanged, model.me?.canEdit == true else { return }
        let day = JournalDay(localDate: date)
        let isChange = followedDay != nil && followedDay != day.iso
        followedDay = day.iso
        isLookingUpDay = true
        var handsOver = false
        defer {
            // (A newer lookup, for a date picked since, takes over the waiting.)
            if !Task.isCancelled {
                isLookingUpDay = false
                if focusAfterLookup, !handsOver { editor.focus() }
                focusAfterLookup = false
            }
        }
        guard let page = try? await model.day(day), !Task.isCancelled, JournalDay(localDate: date).iso == day.iso else { return }
        let found = page.entry
        switch mode {
        case .new:
            guard let found else { return }
            if isUntouched, found.document != nil {
                handsOver = true
                dayChanged(day, found)
            } else if isChange, !isUntouched {
                dayTakenNotice = "\(day.localDate.formatted(date: .long, time: .omitted)) already has an entry"
            }
            // (Untouched, but one the app can't edit: saving still adds to it.)
        case .edit(let entry):
            guard isUntouched else { return }
            if let found {
                guard found.id != entry.id || found.updatedAt != entry.updatedAt, found.document != nil else { return }
                handsOver = true
                dayChanged(day, found)
            } else {
                handsOver = true
                dayChanged(day, nil)
            }
        }
    }

    /// Kept on the phone first, then sent: whatever the connection does, what's written is safe,
    /// and goes when it can. (Moving an entry to another day or taking its photo off changes more
    /// than its words, and waits for an answer, as ever.)
    private func save(merging: Bool = false) async {
        // (Not twice: a second tap while the first is still at work.)
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        // What's still being said goes in first.
        await dictation.finish()
        // The same key again only for the very same save, whichever way it goes. Under a key that did
        // get there, its answer lost, the server adds nothing: words written since would be dropped,
        // and the draft with them.
        let sending = SentSave(blocks: editor.blocks, photos: namedPhotos().map(\.name), day: JournalDay(localDate: date),
                               merging: merging, removesPhoto: removesExistingPhoto)
        if let lastSent, lastSent != sending { saveKey = UUID() }
        lastSent = sending
        uploadedCount = photos.isEmpty ? nil : 0
        defer { uploadedCount = nil }
        let changesMore = unsent?.isNew != true && (movedTo != nil || removesExistingPhoto || merging)
        guard !changesMore else { return await saveNow(merging: merging) }

        let named = namedPhotos()
        var item = written(photos: named)
        item.problem = nil
        guard UnsentEntries.shared.keep(item, photos: named, dropsOthers: true), hold(item.id) else { return await saveNow(merging: false) }
        draftSave?.cancel()
        if unsent == nil { DraftStore.clear(draftKey) }
        switch await UnsentEntries.shared.send(item.id, patience: .seconds(20), onProgress: { uploadedCount = $0 }) {
        case .sent(let envelope):
            isDiscarded = true // nothing's left to keep
            if let envelope { onSaved(envelope.entry) }
            dismiss()
        case .waiting:
            isDiscarded = true
            model.didKeepUnsent()
            if case .edit(let entry) = mode, !item.isNew { onSaved(item.applied(to: entry)) }
            dismiss()
        case .refused(let message):
            if unsent == nil {
                // Back to a draft, as it was before Save.
                UnsentEntries.shared.remove(item.id)
                heldID = nil
                isSaving = false
                saveDraftNow()
            } else {
                item.problem = message
                unsent = item
            }
            error = message
        case .needsLook(let changed):
            lookOver(changed)
        }
    }

    /// The entry isn't what it was when this opened: what's to be sorted out, in the editor.
    private func lookOver(_ item: UnsentEntry) {
        draftSave?.cancel()
        DraftStore.clear(draftKey)
        unsent = item
        _ = hold(item.id)
        editor.replace(with: item.blocks)
        restoredDraft = DraftStore.Draft(blocks: item.blocks, date: nil, savedAt: .now)
        error = item.problem
    }

    /// Everything a save from here sends.
    private struct SentSave: Equatable {
        var blocks: [DocumentBlock]
        var photos: [String]
        var day: JournalDay
        var merging: Bool
        var removesPhoto: Bool
    }

    /// Straight to dabble.me, with the draft kept until it's there.
    private func saveNow(merging: Bool) async {
        do {
            switch mode {
            case .new:
                let result = try await model.createEntry(day: JournalDay(localDate: date), document: editor.blocks, photos: photos,
                                                        clientKey: saveKey) {
                    uploadedCount = $0
                }
                onSaved(result.entry)
            case .edit(let entry):
                onSaved(try await model.updateEntry(id: entry.id, document: editor.blocks, day: movedTo, merging: merging,
                                                    photos: photos, removeImage: removesExistingPhoto, clientKey: saveKey,
                                                    baseVersion: unsent?.baseVersion ?? entry.bodyVersion) { uploadedCount = $0 })
            }
            isDiscarded = true
            draftSave?.cancel()
            if let unsent { UnsentEntries.shared.remove(unsent.id) } else { DraftStore.clear(draftKey) }
            dismiss()
        } catch let error as APIError where error.code == "date_taken" {
            // That day has an entry: ask before putting the two together.
            mergeQuestion = error.localizedDescription
        } catch let error as APIError where error.code == "changed" {
            await catchUp(after: error)
        } catch {
            let needsConnection = APIError.isUnreachable(error) && (movedTo != nil || removesExistingPhoto)
            self.error = needsConnection
                ? "Moving an entry to another day or removing its photo needs a connection. Your changes are kept here as a draft."
                : error.localizedDescription
            isSaving = false
            saveDraftNow()
        }
    }

    /// The entry changed somewhere else since it was opened to move or take its photo off.
    private func catchUp(after error: APIError) async {
        let named = namedPhotos()
        guard case .edit(let entry) = mode, let current = try? await UnsentEntries.shared.fetch?(entry.id) else {
            self.error = error.localizedDescription
            return
        }
        var item = written(photos: named).rebased(on: current)
        item.problem = item.problem ?? UnsentEntry.addedProblem
        guard UnsentEntries.shared.keep(item, photos: named) else {
            self.error = error.localizedDescription
            return
        }
        lookOver(item)
    }
}

private extension View {
    /// One photo in the bar's little stack: fanned slightly, with a light edge.
    func stackedThumbnail(index: Int) -> some View {
        frame(width: 28, height: 28)
            .clipShape(.rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.8), lineWidth: 1.5))
            .rotationEffect(.degrees(Double(index) * 7 - 7))
            .offset(x: CGFloat(index) * 5 - 5)
    }
}

/// The link row: the address, with Insert (or Update for a link that's there, and the trash
/// that removes it at the far left, the other end from Update; Visit is in the bar below, on the left). Opened from the Link button it takes the keyboard; opened by selecting
/// a link, the selection stays until the address is tapped.
/// The composer's calendar row: what was on the phone's calendar on the entry's day, each a tap
/// away from being a heading in the entry to write under. iOS asks for the calendar the first
/// time it's opened; without it, the row says how to allow it. It scrolls with the question
/// over it, as one section.
private struct CalendarRow: View {
    let day: Date
    /// With a question over it, a day with nothing on it shows nothing here.
    var hidesWhenEmpty = false
    /// The coordinate space of the row's scrolling content, which `measured` is given in.
    let space: String
    /// The day's been read (the row's height may have changed): whether it has events to list.
    let changed: (Bool) -> Void
    /// Where the first event sits in `space`, and its height: how much of the day the row shows.
    let measured: (CGRect) -> Void
    let pick: (DayEvent) -> Void
    @State private var access = DayCalendar.access
    @State private var events: [DayEvent]?
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            // With a question under it there's no need to say there's nothing here: a day
            // with nothing on it, or a calendar that isn't allowed, shows nothing. (That can
            // be allowed in Settings → Calendars.) While the day's still being read, nothing
            // either way.
            if (hidesWhenEmpty && (access == .denied || (access == .allowed && events?.isEmpty == true)))
                || (access == .allowed && events == nil) {
                Color.clear.frame(height: 0)
            } else {
                section
            }
        }
        // (On the two together: the day's read once, whichever is showing.)
        .task(id: day) { await load() }
    }

    private var section: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Titled only while the calendar isn't allowed, over the line that says how to allow
            // it. Over the day's events the title says nothing they don't.
            if access != .allowed {
                Text("On your calendar")
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.tint)
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            switch access {
            case .denied:
                HStack(spacing: 10) {
                    Text("Allow access to your calendar to see events for this day.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                }
                .font(.subheadline)
                .padding(.vertical, 6)
            case .notAsked:
                ProgressView().controlSize(.small).padding(.vertical, 10)
            case .allowed:
                if let events, events.isEmpty {
                    // (Only when this row is all the lightbulb button has to show: an empty panel
                    // would look broken.)
                    Text("Nothing on your calendar this day.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else if let events {
                    list(events)
                }
            }
        }
        .padding(.horizontal)
        // Close under the question; with none over it, the events start right at the row's top.
        .padding(.top, hidesWhenEmpty ? 4 : (access == .allowed && events?.isEmpty == false ? 0 : 10))
        .padding(.bottom, 2)
    }

    private func load() async {
        if access == .notAsked {
            _ = await DayCalendar.requestAccess()
            access = DayCalendar.access
        }
        events = DayCalendar.events(on: day)
        changed(access == .allowed && events?.isEmpty == false)
    }

    /// The width of the events' time column: just past "12:00 PM", growing with the text size.
    @ScaledMetric(relativeTo: .footnote) private var timeColumn: CGFloat = 62

    /// The whole day's events: the row shows the first few, up to its height, and scrolls to
    /// the rest. (Three at most left nothing to scroll to, so a busy day looked cut off.)
    private func list(_ events: [DayEvent]) -> some View {
        VStack(spacing: 0) {
            // Under a question: a line between it and the first event.
            if hidesWhenEmpty { Divider() }
            ForEach(events) { event in
                Button { pick(event) } label: {
                    HStack(spacing: 12) {
                        Text(event.time)
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: timeColumn, alignment: .leading)
                        Text(event.title)
                            .font(.system(.subheadline, design: .serif))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        appIcon("slab-plus")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 12, height: 12)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 9)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frame in
                    if event.id == events.first?.id { measured(frame) }
                }
                .accessibilityLabel("\(event.title), \(event.time)")
                .accessibilityHint("Adds it to your entry as a heading")
                if event.id != events.last?.id { Divider() }
            }
        }
    }
}

private struct LinkRow: View {
    @Bindable var editor: RichTextEditorModel

    private var canApply: Bool { RichTextEditorModel.normalizedURL(editor.linkText) != nil }

    var body: some View {
        HStack(spacing: 10) {
            // A link that's there can be removed: at the row's far end from Update, so a thumb
            // going for Update doesn't land on it.
            if editor.isExistingLink {
                Button {
                    editor.removeLink()
                    editor.focus()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Color.deleteRed)
                        .frame(width: 32, height: 32)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove Link")
            }
            // Opened from the Link button, the address takes the keyboard, so typing goes here and
            // not into the entry.
            LinkAddressField(text: $editor.linkText,
                             focusRequest: editor.linkOpenedBySelection ? 0 : editor.linkFocusRequest,
                             onSubmit: apply)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.secondary.opacity(0.12), in: .capsule)
            Button(editor.isExistingLink ? "Update" : "Insert", action: apply)
                .filledButtonStyle()
                .buttonBorderShape(.capsule)
                .disabled(!canApply)
        }
        .font(.subheadline)
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private func apply() {
        guard canApply else { return }
        editor.applyLink()
        editor.focus()
    }
}

/// The link row's address field. A UIKit field, asked directly to take the keyboard: the row is
/// in the bar over the keyboard, where SwiftUI's own focus could report the field focused while
/// the keyboard still typed into the entry.
private struct LinkAddressField: UIViewRepresentable {
    @Binding var text: String
    /// Changes (to anything but 0) each time the field should take the keyboard.
    let focusRequest: Int
    let onSubmit: () -> Void

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.placeholder = "https://"
        field.font = MacTextSize.preferredFont(forTextStyle: .subheadline)
        field.adjustsFontForContentSizeCategory = true
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        // The ordinary keyboard, not the URL one: swapping keyboards as the field took over could
        // leave the entry with the typing while the field looked ready for it.
        field.keyboardType = .default
        field.returnKeyType = .done
        field.accessibilityLabel = "Link address"
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        guard focusRequest != context.coordinator.focusRequest else { return }
        context.coordinator.focusRequest = focusRequest
        if focusRequest != 0 { field.takeKeyboard() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Field, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 200, height: uiView.intrinsicContentSize.height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: LinkAddressField
        var focusRequest = 0

        init(_ parent: LinkAddressField) { self.parent = parent }

        @objc func changed(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }
    }

    /// Takes the keyboard once it can: the row has only just been put in the bar when it's asked,
    /// so it tries again when it joins the window and for a moment after, until it has it.
    final class Field: UITextField {
        private var wantsKeyboard = false
        private var retry: Task<Void, Never>?

        func takeKeyboard() {
            wantsKeyboard = true
            retry?.cancel()
            retry = Task { [weak self] in
                for _ in 0..<20 {
                    guard let self, self.wantsKeyboard, !Task.isCancelled else { return }
                    self.takeKeyboardIfWanted()
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            takeKeyboardIfWanted()
        }

        private func takeKeyboardIfWanted() {
            guard wantsKeyboard, window != nil else { return }
            if isFirstResponder || becomeFirstResponder() { wantsKeyboard = false }
        }
    }
}

/// The camera, for one photo.
private struct CameraPicker: UIViewControllerRepresentable {
    /// There's a camera, and Dabble Me may use it: not offered once it's been turned off for the
    /// app (Settings → Privacy → Camera, or "Don't Allow" when first asked), or by Screen Time.
    static var isAvailable: Bool {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return false }
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return status != .denied && status != .restricted
    }

    let onPhoto: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onPhoto(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

/// The three formats, drawn as the letters every editor uses, in a serif like the writing's.
/// (The entry composer's bar and the template editor's.)
enum FormatLetter {
    case bold, italic, underline

    var label: Text {
        switch self {
        case .bold: Text("B").font(.system(size: 20, weight: .bold, design: .serif))
        case .italic: Text("I").font(.system(size: 20, weight: .medium, design: .serif)).italic()
        case .underline: Text("U").font(.system(size: 19, weight: .medium, design: .serif)).underline()
        }
    }
}

/// A format button for an editor's bar: lit, like a row's button while its row is open, while
/// the format's on.
struct FormatButton: View {
    let name: String
    let letter: FormatLetter
    let isOn: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            letter.label
                .frame(width: 40, height: 36)
                .barIconStyle(isOn: isOn)
                .background(isOn ? Color("AccentColor").opacity(0.22) : .clear, in: .capsule)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension View {
    /// An editor bar's icon: the text's color, and olive only while it's on (its row is open, or
    /// the format is), as on the web and in the tab bar.
    func barIconStyle(isOn: Bool) -> some View {
        foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
    }
}

private extension View {
    /// `transform` applied to this view: splits a long modifier chain into pieces the compiler
    /// type-checks one at a time.
    func composed<V: View>(@ViewBuilder _ transform: (Self) -> V) -> V { transform(self) }
}
