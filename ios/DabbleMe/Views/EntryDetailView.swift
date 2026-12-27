import SwiftUI

/// One entry. Pinch to change text size; pull down for a reflection (PRO, Apple Intelligence);
/// swipe left for its actions (reflect, edit, delete).
struct EntryDetailView: View {
    let entryID: Int
    /// Open on this day (YYYY-MM-DD) rather than the entry: a day without one, carried over from
    /// the entry pane when the screen folds or the pane is rebuilt.
    var startDay: String? = nil

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.backTrail) private var backTrail
    @Environment(\.entryPane) private var entryPane
    @Environment(\.openURL) private var openURL
    @State private var entry: EntryDetail?
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var editing = false
    @State private var isDeleting = false
    @State private var isStepping = false
    @State private var pinchStart: ReadingTextSize?
    @State private var textSizeHUD: String?
    @State private var reflection: EntryReflection?
    @State private var showingActions = false
    /// What was chosen in Actions, done once it has finished closing (see `EntryActions.afterSheet`).
    @State private var afterActions: (() -> Void)?
    /// How far the entry follows a swipe left (≤ 0); past `swipeThreshold` it opens the actions.
    @State private var swipeOffset: CGFloat = 0
    private let swipeThreshold: CGFloat = 80
    /// Tapping the title switches between the date and how long ago it was (remembered).
    /// The title says how long ago the entry was, in place of its date: while the page is
    /// scrolled down (back at the top, it's the date again), and when the date's tapped.
    @State private var showsRelativeDate = false
    /// The bar's buttons, the tab bar and the floating ← Calendar → are out of the way: while
    /// reading down.
    @State private var actionsHidden = false
    /// How tall the entry's card is, to keep the swipe's bolt level with what shows of it.
    @State private var cardHeight: CGFloat = 0
    @State private var hideHUD: Task<Void, Never>?
    /// The song for the player under the entry (the one tapped), how many times a song's been
    /// tapped to play, and whether the player's out of sight: it is until a song is tapped
    /// (nothing is asked of Spotify just for opening an entry), and again once swiped away.
    @State private var song: Song?
    @State private var songPlays = 0
    @State private var playerHidden = true
    /// The entry's calendar day in other years: On This Day, under it.
    @State private var sameDay: SameDayEntries?
    /// Which entry (and plan) `sameDay` was loaded for: a day stepped to brings its own, so it
    /// isn't asked for again.
    @State private var sameDayLoadedFor: String?
    /// A day without an entry, stepped to with the arrows: shown in place of the entry (kept
    /// underneath) until the arrows reach a day with one, or one is written for it.
    @State private var blankDay: DayPage?
    /// The + on a day without an entry: the composer, on that day.
    @State private var writingDay: StatsDay?
    @State private var openedStartDay = false
    /// Scrolled down into On This Day (its heading has gone under the bar), and an entry opened from it.
    @State private var reading = ReadingSpot()
    @State private var opened: EntryRoute?
    @AppStorage(ReadingTextSize.storageKey) private var textSize = ReadingTextSize.standard
    @AppStorage(ReadingFontStyle.storageKey) private var fontStyle = ReadingFontStyle.serif

    /// Other years' entries follow the one that's open; on a Free account, always On This Day's
    /// heading and a line saying it comes with PRO (as on Today), even with none to show.
    private var hasOnThisDay: Bool {
        guard let sameDay else { return false }
        return sameDay.count > 0 || !sameDay.available
    }

    /// The entry shown: the one opened, or the one it was merged into when its date was changed
    /// to a day that had one.
    private var id: Int { entry?.id ?? entryID }

    /// The calendar day on screen: the entry's, or the day without one that the arrows reached.
    private var shownDay: JournalDay? { blankDay != nil ? blankDay?.day : entry?.day }

    /// Today, by the journal's clock.
    private var today: JournalDay { model.today?.day ?? JournalDay(localDate: .now) }

    /// The nearest entry before the day on screen (the left arrow has somewhere to go).
    private var earlierEntry: EntryNeighbour? {
        if let blankDay { return blankDay.previousEntry }
        return entry?.previousEntry
    }

    /// The right arrow goes on a day at a time up to today (and past it only to an entry that's
    /// dated later).
    private var canStepForward: Bool {
        guard let day = shownDay else { return false }
        if day < today { return true }
        if let blankDay { return blankDay.nextEntry != nil }
        return entry?.nextEntry != nil
    }

    /// The key `sameDay` is loaded under for an entry.
    private func onThisDayKey(for entry: EntryDetail) -> String {
        "\(entry.id)|\(entry.date)|\(model.me?.isPro == true)"
    }

    var body: some View {
        Group {
            if let blankDay {
                blankPage(blankDay)
            } else if let entry {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // The entry that was opened is on the page's own background (white, in
                        // light mode), from the bar down to its last line or its photo: no card
                        // around it. Other years' entries, when there are any, follow on Paper.
                        EntryBody(entry: entry, song: playerHidden ? nil : song, play: play)
                            .frame(maxWidth: 680, alignment: .leading)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 4)
                            .contentShape(.rect)
                            .simultaneousGesture(pinchToResize)
                            // The swipe for Actions is the entry's own: it starts on its card,
                            // not on On This Day under it.
                            .simultaneousGesture(swipeForActions)
                            .offset(x: swipeOffset)
                            // (Behind the swipe, not moved by it.) Its background runs on above
                            // the entry too, under the bar and when the page is pulled down.
                            .background(Color(.systemBackground))
                            .background(alignment: .top) {
                                // Out to the screen's sides too: on iPhone Duo open, the status
                                // rail at the right is a side inset, which showed Paper there.
                                Color(.systemBackground)
                                    .ignoresSafeArea(.container, edges: .horizontal)
                                    .frame(height: 1200)
                                    .offset(y: -1200)
                            }
                            // A soft line where the entry ends and On This Day begins.
                            .overlay(alignment: .bottom) {
                                // Edge to edge, as the white and Paper either side of it are
                                // (through iPhone Duo's side rail too).
                                if hasOnThisDay {
                                    Rectangle().fill(.quaternary).frame(height: 1)
                                        .ignoresSafeArea(.container, edges: .horizontal)
                                }
                            }
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                            // The bolt the swipe brings in, beside the card: level with its
                            // middle, or with the middle of what shows of a card taller than
                            // the screen.
                            .overlay(alignment: .trailing) {
                                swipeHint.visualEffect { [height = cardHeight] content, proxy in
                                    let middle = proxy.size.height / 2
                                    guard let visible = proxy.bounds(of: .scrollView) else { return content.offset(y: 0) }
                                    let top = max(middle - height / 2, visible.minY), bottom = min(middle + height / 2, visible.maxY)
                                    return content.offset(y: bottom > top ? (top + bottom) / 2 - middle : 0)
                                }
                            }
                        if let sameDay, hasOnThisDay {
                            SameDaySection(sameDay: sameDay, reading: reading, today: today) { opened = EntryRoute(id: $0) }
                                // (Each of its rows: from the leading edge of the column, as
                                // the entry is. Without the alignment its heading sat centered.)
                                .frame(maxWidth: 680, alignment: .leading)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    // Room for the last lines to scroll clear of the floating actions.
                    .padding(.bottom, 64)
                }
                // Under and after the entry: Paper when On This Day follows, so the two read
                // apart; with nothing after the entry, the page's own background all the way
                // down.
                .background(hasOnThisDay ? Color("Paper") : Color(.systemBackground))
                // The bar and the floating actions step aside while reading down, and come back
                // on the way up (`HidesChromeOnScroll`).
                .modifier(HidesChromeOnScroll(hidden: $actionsHidden))
                // Scrolled down, the title says how long ago the entry was; back at the top, its date.
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 12 } action: { _, down in
                    if down != showsRelativeDate { showsRelativeDate = down }
                }
                .navigationDestination(item: $opened) {
                    EntryDetailView(entryID: $0.id)
                        .environment(\.backTrail, trail + [BackStep(title: entry.day?.formatted(.dateTime.month(.abbreviated).day().year()) ?? entry.date) { opened = nil }])
                }
                // Again when the entry moves to another day, or the account turns PRO (bought from
                // On This Day's upsell line) so the teaser gives way to the entries.
                .task(id: onThisDayKey(for: entry)) {
                    let key = onThisDayKey(for: entry)
                    // A day stepped to with the arrows came with its On This Day.
                    guard sameDayLoadedFor != key else { return }
                    let loaded = await model.sameDay(as: entry.id)
                    // Still this entry's (it can change while the answer's on its way).
                    if !Task.isCancelled, self.entry?.id == entry.id {
                        sameDay = loaded
                        sameDayLoadedFor = key
                        if loaded?.entries.isEmpty != false { reading.headingPassed = false }
                    }
                }
                .id(entry.id) // each entry starts at its top (the title's swipe steps between them)
                .overlay(alignment: .bottom) { floatingActions }
                .modifier(PullToReflect(action: canReflect(entry) ? { await reflect(on: entry) } : nil))
                .overlay {
                    if let textSizeHUD {
                        Text(textSizeHUD)
                            .font(.headline)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(.regularMaterial, in: .capsule)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: textSizeHUD)
                // An entry with a song has Spotify's player under it, as the Playlist does. It
                // doesn't start by itself: a tap on a song, or on the player's own button, does.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let song, !playerHidden {
                        SongPlayerBar(song: song, plays: songPlays, openPlaylist: {
                            model.selectedTab = .journal
                            model.journalModeRequest = .playlist
                        }) { playerHidden = true }
                    }
                }
                .animation(.snappy(duration: 0.25), value: playerHidden)
            } else if let loadError {
                ContentUnavailableView {
                    Label("Couldn't load this entry", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("Try Again") { Task { await load() } }
                }
            } else {
                ProgressView()
            }
        }
        // No room is left for a keyboard: nothing on this page is typed in (the composer and
        // Reflection are sheets). A page made in the entry pane after an iPad's been turned on its
        // side and its keyboard put away can start with a stale keyboard inset (the screen's
        // height less its width), and ended that far short of the bottom. Each page of a stack has
        // its own inset, so it's ignored here, not around the pane.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .navigationTitle(shownDay?.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year()) ?? "")
        .navigationBarTitleDisplayMode(.inline)
        // Reading down, nothing but the page: the bar and the tab bar go with the floating actions.
        // (Not the tab bar from the pane beside the Journal's list on a wide screen: the list
        // says whether it shows.)
        .toolbarVisibility(actionsHidden ? .hidden : .visible, for: .navigationBar)
        .toolbarVisibility(actionsHidden && entryPane == nil ? .hidden : .automatic, for: .tabBar)
        // The arrow held: everywhere there is to go back to, once that's more than one place.
        .slabBackButton(trail: trail.reversed(), shown: !isPaneRoot)
        .toolbar {
            if let blankDay {
                ToolbarItem(placement: .principal) {
                    EntryTitle(reading: reading, hasOnThisDay: hasOnThisDay) {
                        onThisDayTitle
                    } date: {
                        dateTitle(for: blankDay.day, fallback: blankDay.date)
                    }
                }
                // No entry to edit: the pencil's place is a +, to write one for this day.
                if model.me?.canWrite != false, let day = blankDay.day {
                    ToolbarItem(placement: .primaryAction) {
                        Button { writingDay = StatsDay(day: day) } label: { appIcon("slab-plus") }
                            .accessibilityLabel("Write an Entry for This Day")
                    }
                }
            }
            if blankDay == nil, let entry {
                // Down in On This Day, the bar says so in place of the entry's date.
                ToolbarItem(placement: .principal) {
                    EntryTitle(reading: reading, hasOnThisDay: hasOnThisDay) {
                        onThisDayTitle
                    } date: {
                        dateTitle(for: entry.day, fallback: entry.date)
                    }
                }
                ToolbarItem(placement: .primaryAction) { editButton(for: entry) }
            }
        }
        .sheet(item: $writingDay) { writing in
            NewEntryComposer(model: model, day: writing.day) { saved in
                // The day's On This Day is the new entry's too (unless its date was changed).
                if saved.date == writing.day.iso, sameDay != nil {
                    sameDayLoadedFor = onThisDayKey(for: saved)
                } else {
                    sameDay = nil
                    sameDayLoadedFor = nil
                }
                entry = saved
                blankDay = nil
            }
        }
        .sheet(isPresented: $showingActions, onDismiss: {
            let next = afterActions
            afterActions = nil
            next?()
        }) {
            if let entry {
                EntryActionsSheet(entry: entry, canReflect: JournalIntelligence.isEnabled(for: model.me) && entry.hasWordsToReflectOn,
                                  canEdit: model.me?.canEdit == true,
                                  canDelete: model.me?.mayDelete == true) { action in
                    afterActions = {
                        switch action {
                        case .open: break // it's open
                        case .reflect: Task { await reflect(on: entry) }
                        case .edit: if entry.document != nil { editing = true } else { openURL(entry.webEditURL) }
                        case .delete: Task { await delete() }
                        case .web: openURL(entry.webUrl)
                        case .search(let tag): if let url = URL(string: "\(RichText.hashtagScheme):\(tag)") { openURL(url) }
                        }
                    }
                    showingActions = false
                }
            }
        }
        .sheet(isPresented: $editing) {
            if let entry {
                ComposeView(mode: .edit(entry)) { self.entry = $0 }
            }
        }
        .sheet(item: $reflection) { reflection in
            ReflectionSheet(reflection: reflection) { self.entry = $0 }
        }
        // Siri sees the entry that's open ("reflect on this", "share this entry"): this page
        // names it, and Siri asks the app for it (`JournalEntryQuery`). Never indexed: kept out of
        // Spotlight, Handoff and Siri's suggestions, and not while the app's lock is covering it.
        .userActivity(JournalEntryEntity.activityType,
                      isActive: entry != nil && blankDay == nil && !(model.lock.isEnabled && model.lock.isLocked)) { activity in
            guard let entry else { return }
            JournalEntryEntity(entry).describe(activity)
        }
        // "Reflect on this" from Siri: once this is the entry it asked about.
        // Waits for the account too (on a cold start it can load after the entry): whether the
        // account may reflect isn't known until then.
        .task(id: "\(model.reflectRequest?.entryID ?? 0)-\(entry?.id ?? 0)-\(model.me != nil)") {
            guard let request = model.reflectRequest, let entry, blankDay == nil, request.entryID == entry.id,
                  model.me != nil else { return }
            model.reflectRequest = nil
            // Its own task: clearing the request changes this task's id, which cancels it.
            if request.isFresh(for: entry.id), canReflect(entry) { Task { await reflect(on: entry) } }
        }
        // The entry Siri may read with the Face ID lock on (`SiriBridge.entries`).
        .onChange(of: blankDay == nil ? entry?.id : nil, initial: true) { old, new in
            if let new { SiriBridge.onScreenEntryID = new } else if SiriBridge.onScreenEntryID == old { SiriBridge.onScreenEntryID = nil }
        }
        .onDisappear {
            if let id = entry?.id, SiriBridge.onScreenEntryID == id { SiriBridge.onScreenEntryID = nil }
        }
        .alert("Something went wrong", isPresented: .present($actionError)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        .sensoryFeedback(.impact(weight: .light), trigger: swipeArmed) { _, armed in armed }
        .sensoryFeedback(.selection, trigger: textSize)
        .disabled(isDeleting)
        .task {
            if let startDay, !openedStartDay, let day = JournalDay(startDay) {
                openedStartDay = true
                await open(day, forward: false)
                if blankDay != nil || entry != nil { return }
            }
            await load()
        }
        .modifier(FollowsSavesAndPane(entry: $entry, blankDate: blankDay?.date, isPaneRoot: isPaneRoot,
                                      isStackRoot: entryPane == nil && backTrail.isEmpty))
        // A tag's date changed (from this entry, or Settings): its pills show the new age.
        .onChange(of: model.tagDatesChanged) { Task { await reloadForTagDates() } }
        // An edit that takes the playing song away takes the player with it.
        .onChange(of: entry?.songs) { _, songs in
            guard let song, songs?.contains(song) != true else { return }
            self.song = nil
            songPlays = 0
            playerHidden = true
        }
        .task(id: "\(entry?.imageProcessing == true)|\(blankDay == nil)") {
            // Swap the placeholder for the finished photo/collage as soon as it's ready.
            while entry?.imageProcessing == true, blankDay == nil, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                await load()
            }
        }
    }

    /// A tap on one of the entry's songs: it takes the player (one song at a time) and starts.
    /// The one already in the player (its stop button) stops, and the player goes.
    private func play(_ tapped: Song) {
        guard tapped.trackID != nil else { tapped.openInSpotify(); return }
        if tapped == song, !playerHidden {
            playerHidden = true
            return
        }
        song = tapped
        songPlays += 1
        playerHidden = false
    }

    /// Edit goes straight into editing; Delete and Reflect are in the swipe-left Actions. Without
    /// editing (Free), the bars in its place open those Actions.
    @ViewBuilder
    private func editButton(for entry: EntryDetail) -> some View {
        if model.me?.canEdit == true {
            // Tap to edit; touch and hold for the entry's Actions (Reflection, Delete, its tags).
            // Not a Button: in the toolbar a Button becomes a UIKit bar button, which never sees a
            // long press. This view keeps its own gestures (a hold doesn't also tap).
            appIcon("slab-edit")
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .onTapGesture {
                    // Formatting the app can't represent (styles, quotes, images) stays web-only so nothing gets lost.
                    if entry.document != nil { editing = true } else { openURL(entry.webEditURL) }
                }
                .onLongPressGesture(minimumDuration: 0.45) {
                    HoldHaptic.play()
                    showingActions = true
                }
                .accessibilityElement()
                .accessibilityLabel("Edit Entry")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { if entry.document != nil { editing = true } else { openURL(entry.webEditURL) } }
                .accessibilityAction(named: "More Actions") { showingActions = true }
        } else {
            // Free accounts can't edit, so the bars stand in for the pencil: a tap opens the same
            // Actions as the swipe left (Share, Delete, tags; PRO ones stay out of the sheet).
            Button { showingActions = true } label: { appIcon("slab-bars") }
                .accessibilityLabel("Entry Actions")
        }
    }

    /// The first page of the entry pane beside a list (a wide screen): nothing to go back to.
    /// (An entry opened over it, from its On This Day, is handed a trail.)
    private var isPaneRoot: Bool { entryPane != nil && backTrail.isEmpty }

    /// Swipe left anywhere on the entry for its actions (a right swipe is iOS's "go back"). The
    /// text follows your finger and the Actions bolt comes in from the right; let go past the
    /// threshold to open them.
    /// The pages behind this one, the furthest first: where the first entry was opened from
    /// (this one, when nothing's been handed down), then each entry opened from On This Day.
    private var trail: [BackStep] {
        guard backTrail.isEmpty else { return backTrail }
        let title = switch model.selectedTab {
        case .today: "Today"
        case .search: "Search"
        default: "Journal"
        }
        // From further up: the entries opened over this one go first, then this one.
        return [BackStep(title: title) {
            // Beside the list (a wide screen), "back to the list" closes the pane.
            if let entryPane { opened = nil; entryPane.close(); return }
            guard opened != nil else { dismiss(); return }
            opened = nil
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                dismiss()
            }
        }]
    }

    private var swipeForActions: some Gesture {
        // (Measured on the screen: the card it's on moves with the swipe.)
        DragGesture(minimumDistance: 30, coordinateSpace: .global)
            .onChanged { value in
                let dx = value.translation.width, dy = value.translation.height
                guard dx < 0, abs(dy) < abs(dx) * 0.5 else {
                    if swipeOffset != 0 { withAnimation(.spring(duration: 0.25)) { swipeOffset = 0 } }
                    return
                }
                // 1:1 up to the threshold, then it resists.
                let pull = -dx
                swipeOffset = -(pull <= swipeThreshold ? pull : swipeThreshold + (pull - swipeThreshold) * 0.35)
            }
            .onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                if dx < -swipeThreshold, abs(dy) < abs(dx) * 0.5 { showingActions = true }
                withAnimation(.spring(duration: 0.3)) { swipeOffset = 0 }
            }
    }

    private var swipeArmed: Bool { -swipeOffset >= swipeThreshold }

    /// The bolt that slides in from the right edge as the entry is swiped (beside its card).
    @ViewBuilder
    private var swipeHint: some View {
        if swipeOffset < -4 {
            let progress = min(1, -swipeOffset / swipeThreshold)
            VStack(spacing: 6) {
                appIcon("slab-bolt")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .foregroundStyle(swipeArmed ? AnyShapeStyle(Color("OnAccent")) : AnyShapeStyle(.secondary))
                    .frame(width: 44, height: 44)
                    .background(swipeArmed ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.15)), in: .circle)
                Text("Actions")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(swipeArmed ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
            .scaleEffect(0.6 + 0.4 * progress)
            .opacity(progress)
            .frame(width: max(0, min(-swipeOffset, 120)))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .animation(.easeOut(duration: 0.15), value: swipeArmed)
        }
    }

    /// The arrows, and swiping the title: the calendar day before this one (a swipe right, as if
    /// pulling it in from the left) or the one after (a swipe left), in place, whether or not it
    /// has an entry. So On This Day can be leafed through a day at a time.
    private func stepDay(_ offset: Int) async {
        guard !isStepping, let from = shownDay else { return }
        // Older journals have a few days with two entries: the day's other one comes first.
        if blankDay == nil, let entry, let same = offset < 0 ? entry.previousEntry : entry.nextEntry, same.date == entry.date {
            await step(to: same)
            return
        }
        guard let day = from.adding(days: offset) else { return }
        await open(day, forward: offset > 0)
    }

    /// A day in place: its entry, or a page saying it has none. Going forward onto a day with
    /// two entries, the earlier one first (the server's is the later; going back reaches both).
    private func open(_ day: JournalDay, forward: Bool) async {
        guard !isStepping else { return }
        isStepping = true
        defer { isStepping = false }
        do {
            let page = try await model.day(day)
            if forward, let shown = page.entry, let earlier = shown.previousEntry, earlier.date == shown.date {
                show(page, entry: try await model.entry(id: earlier.id))
            } else {
                show(page)
            }
        } catch is CancellationError {
        } catch {
            actionError = error.localizedDescription
        }
    }

    /// A day the arrows reached: its entry, or a page saying it has none.
    private func show(_ page: DayPage, entry chosen: EntryDetail? = nil) {
        playerHidden = true
        reading.headingPassed = false
        showsRelativeDate = false
        actionsHidden = false
        withAnimation(.easeInOut(duration: 0.2)) {
            sameDay = page.sameDay
            if let shown = chosen ?? page.entry {
                entry = shown
                blankDay = nil
                sameDayLoadedFor = onThisDayKey(for: shown)
            } else {
                blankDay = page
            }
        }
    }

    /// An entry by id, in place: one of a day's two entries, or the nearest entry from a day
    /// without one.
    private func step(to neighbour: EntryNeighbour?) async {
        guard let neighbour, !isStepping else { return }
        isStepping = true
        defer { isStepping = false }
        do {
            let other = try await model.entry(id: neighbour.id)
            playerHidden = true
            // On This Day is the entry's own: the one left behind's doesn't show under this one
            // while its own loads.
            sameDay = nil
            sameDayLoadedFor = nil
            reading.headingPassed = false
            showsRelativeDate = false
            actionsHidden = false
            withAnimation(.easeInOut(duration: 0.2)) {
                entry = other
                blankDay = nil
            }
        } catch is CancellationError {
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func jumpToADay(from day: JournalDay?) {
        model.dayPickerOpensOn = day
        model.showsDayPicker = true
    }

    /// The bar's title while On This Day is what's being read: its heading, as it is on the page.
    private var onThisDayTitle: some View {
        HStack(spacing: 8) {
            appIcon("slab-backward")
                .resizable()
                .scaledToFit()
                .frame(width: 20, height: 20)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("On This Day")
                .font(.system(.headline, design: .serif, weight: .semibold))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .transition(.opacity)
    }

    /// Tap: the date or how long ago it was. Swipe: the day before or after. Hold: Jump to a Day.
    private func dateTitle(for day: JournalDay?, fallback: String) -> some View {
        let full = day?.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year()) ?? fallback
        let relative = day.map { $0.ago(from: today) } ?? full
        return Text(showsRelativeDate ? relative : full)
            .font(.headline)
            .foregroundStyle(.tint) // olive, like the dates over entries elsewhere
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .contentTransition(.opacity)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            // All the room between the bar's buttons, so there's something to swipe.
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
            .onTapGesture { toggleDate() }
            // Held: Jump to a Day's calendar, on this entry's month.
            .onLongPressGesture(minimumDuration: 0.45) {
                HoldHaptic.play()
                jumpToADay(from: day)
            }
            .gesture(DragGesture(minimumDistance: 24).onEnded { drag in
                guard abs(drag.translation.width) > abs(drag.translation.height) * 1.5 else { return }
                if drag.translation.width > 0 {
                    guard earlierEntry != nil else { return }
                    Task { await stepDay(-1) }
                } else {
                    guard canStepForward else { return }
                    Task { await stepDay(1) }
                }
            })
            .accessibilityElement()
            .accessibilityLabel(day?.long ?? fallback)
            .accessibilityValue(relative)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Switches between the date and how long ago it was. Swipe for the day before or after.")
            .accessibilityAction { toggleDate() }
            .accessibilityAction(named: "Jump to a Day") { jumpToADay(from: day) }
            .accessibilityAction(named: "Previous Day") { if earlierEntry != nil { Task { await stepDay(-1) } } }
            .accessibilityAction(named: "Next Day") { if canStepForward { Task { await stepDay(1) } } }
            .animation(.easeOut(duration: 0.3), value: showsRelativeDate)
    }

    /// The day before, Jump to a Day and the day after, in one group at the bottom's middle (over
    /// the song player when there is one): the obvious way to do what a swipe on the date, and
    /// holding it, also do. The same three on every day, with an entry or without; an arrow with
    /// nowhere to go (no entry before; nothing after today) is dimmed, so the group keeps its
    /// shape. (Reflect is a pull down, and in the entry's Actions.)
    private var floatingActions: some View {
        HStack(spacing: 0) {
            floatingAction("slab-angle-left", "Previous Day", isOn: earlierEntry != nil) { await stepDay(-1) }
            floatingAction("slab-calendar", "Jump to a Day") { jumpToADay(from: shownDay) }
            floatingAction("slab-angle-right", "Next Day", isOn: canStepForward) { await stepDay(1) }
        }
        .padding(.horizontal, 6)
        .modifier(GlassCapsule())
        .padding(.bottom, 10)
        .opacity(actionsHidden ? 0 : 1)
        .offset(y: actionsHidden ? 24 : 0)
        .allowsHitTesting(!actionsHidden)
        .accessibilityElement(children: .contain)
    }

    private func floatingAction(_ icon: String, _ name: String, isOn: Bool = true, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            appIcon(icon)
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
                .foregroundStyle(.primary)
                .frame(width: 46, height: 46)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(isOn ? 1 : 0.3)
        .disabled(!isOn || isStepping)
        .accessibilityLabel(name)
    }

    /// A day without an entry, reached with the arrows: a light grey line saying so, then the
    /// day's On This Day. With no other years either, the way to the nearest entries.
    private func blankPage(_ page: DayPage) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("No entry for this day")
                        .font(.system(.body, design: fontStyle.design))
                        .foregroundStyle(.tertiary)
                    if page.sameDay.count == 0 {
                        nearestEntries(page)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 16)
                .padding(.bottom, 28)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
                // White, as an entry's page is, up under the bar; Paper follows with On This Day.
                .background(Color(.systemBackground))
                .background(alignment: .top) {
                    Color(.systemBackground)
                        .ignoresSafeArea(.container, edges: .horizontal)
                        .frame(height: 1200)
                        .offset(y: -1200)
                }
                .overlay(alignment: .bottom) {
                    if hasOnThisDay {
                        Rectangle().fill(.quaternary).frame(height: 1)
                            .ignoresSafeArea(.container, edges: .horizontal)
                    }
                }
                if let sameDay, hasOnThisDay {
                    SameDaySection(sameDay: sameDay, reading: reading, today: today) { opened = EntryRoute(id: $0) }
                        .frame(maxWidth: 680, alignment: .leading)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 64)
        }
        .background(hasOnThisDay ? Color("Paper") : Color(.systemBackground))
        .modifier(HidesChromeOnScroll(hidden: $actionsHidden))
        .navigationDestination(item: $opened) {
            EntryDetailView(entryID: $0.id)
                .environment(\.backTrail, trail + [BackStep(title: page.day?.formatted(.dateTime.month(.abbreviated).day().year()) ?? page.date) { opened = nil }])
        }
        // Bought PRO from On This Day's upsell line: the teaser gives way to the entries.
        .task(id: model.me?.isPro == true) {
            guard let day = page.day, (model.me?.isPro == true) != page.sameDay.available,
                  let fresh = try? await model.day(day), !Task.isCancelled, blankDay?.date == fresh.date else { return }
            show(fresh)
        }
        .id(page.date) // each day starts at its top
        .overlay(alignment: .bottom) { floatingActions }
    }

    /// Jump to the nearest entry before and after a day that has nothing to show.
    @ViewBuilder
    private func nearestEntries(_ page: DayPage) -> some View {
        if page.previousEntry != nil || page.nextEntry != nil {
            HStack(spacing: 10) {
                if let earlier = page.previousEntry {
                    jumpButton(to: earlier, title: "Previous Entry", icon: "slab-angle-left", leading: true)
                }
                if let later = page.nextEntry {
                    jumpButton(to: later, title: "Next Entry", icon: "slab-angle-right", leading: false)
                }
            }
        }
    }

    private func jumpButton(to neighbour: EntryNeighbour, title: String, icon: String, leading: Bool) -> some View {
        let date = neighbour.day?.formatted(.dateTime.month(.abbreviated).day().year()) ?? neighbour.date
        let arrow = appIcon(icon).resizable().scaledToFit().frame(width: 11, height: 11)
        return Button {
            Task {
                if let day = neighbour.day { await open(day, forward: !leading) } else { await step(to: neighbour) }
            }
        } label: {
            HStack(spacing: 8) {
                if leading { arrow }
                VStack(alignment: leading ? .leading : .trailing, spacing: 1) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(date).font(.caption).foregroundStyle(.secondary)
                }
                if !leading { arrow }
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.bordered)
        .disabled(isStepping)
        .accessibilityLabel("Jump to \(title), \(neighbour.day?.long ?? neighbour.date)")
    }

    private func toggleDate() {
        showsRelativeDate.toggle()
    }

    private func canReflect(_ entry: EntryDetail) -> Bool {
        JournalIntelligence.isEnabled(for: model.me) && entry.hasWordsToReflectOn
    }

    /// The reflection's sheet opens right away, reflecting inside it, so you can see where it'll appear.
    private func reflect(on entry: EntryDetail) async {
        guard reflection == nil else { return }
        let pending = EntryReflection(date: model.dateLine(for: entry.day, fallback: entry.date), entryText: entry.bodyText,
                                      entryID: entry.id, document: entry.document)
        reflection = pending
        do {
            let text = try await model.reflection(on: entry).text
            if reflection?.id == pending.id { reflection?.text = text }
        } catch {
            if reflection?.id == pending.id { reflection = nil }
            if !(error is CancellationError) { actionError = error.localizedDescription }
        }
    }

    // MARK: - Pinch to resize text

    /// Each ~25% of pinch moves one text size step (Smallest … Largest).
    private var pinchToResize: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.04)
            .onChanged { value in
                let start = pinchStart ?? textSize
                if pinchStart == nil { pinchStart = start }
                let steps = Int((log(value.magnification) / log(1.25)).rounded(.towardZero))
                let index = min(max(start.rawValue + steps, 0), ReadingTextSize.allCases.count - 1)
                if let size = ReadingTextSize(rawValue: index), size != textSize { textSize = size }
                showHUD()
            }
            .onEnded { _ in
                pinchStart = nil
                hideHUD?.cancel()
                hideHUD = Task {
                    try? await Task.sleep(for: .seconds(0.8))
                    guard !Task.isCancelled else { return }
                    textSizeHUD = nil
                }
            }
    }

    private func showHUD() {
        hideHUD?.cancel()
        textSizeHUD = "Text Size: \(textSize.label)"
    }

    // MARK: - Loading

    private func load() async {
        do {
            entry = try await model.entry(id: id)
            loadError = nil
        } catch is CancellationError {
        } catch {
            if entry == nil { loadError = error.localizedDescription } else { actionError = error.localizedDescription }
        }
    }

    /// The entry again, for its dated tags' new ages. Dropped if another entry or day is showing
    /// by the time it comes back, so a slow reply doesn't take the reader back to this one.
    private func reloadForTagDates() async {
        guard let shown = entry?.id else { return }
        guard let fresh = try? await model.entry(id: shown), entry?.id == shown, blankDay == nil else { return }
        entry = fresh
    }

    private func delete() async {
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await model.deleteEntry(id: id)
            if isPaneRoot { entryPane?.close() } else { dismiss() }
        } catch {
            actionError = error.localizedDescription
        }
    }
}

private struct EntryBody: View {
    let entry: EntryDetail
    /// The song in the player, and what a tap on a song does.
    var song: Song?
    var play: ((Song) -> Void)?
    @Environment(AppModel.self) private var model
    /// The #tag held for Add Date / Edit Date, whose sheet is open.
    @State private var dating: DatingTag?
    @AppStorage(ReadingTextSize.storageKey) private var textSize = ReadingTextSize.standard
    @AppStorage(ReadingFontStyle.storageKey) private var fontStyle = ReadingFontStyle.serif
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17

    private var bodyFont: Font { .system(size: bodySize * textSize.scale, design: fontStyle.design) }

    /// Something to read over the photo: the writing, its dated tags or its songs.
    private var hasWriting: Bool {
        !entry.bodyText.isEmpty || entry.datedHashtags?.isEmpty == false || !entry.songs.isEmpty
    }

    private var hasPhoto: Bool { entry.imageProcessing || entry.imageURL != nil }
    /// The entry's last line is its writing: no dated tags or songs under it.
    private var endsInWriting: Bool { entry.datedHashtags?.isEmpty != false && entry.songs.isEmpty }

    private var bottomPadding: CGFloat {
        guard hasPhoto else { return endsInWriting ? 28 : 32 }
        guard endsInWriting else { return 10 }
        return EntryPhoto.gapBelowWriting(fontSize: bodySize * textSize.scale, lineSpacing: 5 * textSize.scale, design: fontStyle.uiDesign)
    }

    // The writing is padded; the photo, after it, runs edge to edge and ends the entry.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasWriting {
                // (A little less above: the first line's own height adds to it. And under it,
                // before a photo, the gap between its paragraphs when writing is last (tags or
                // songs keep the gap they have between each other). With no photo, as much room
                // as On This Day's heading has above it, to the eye: a last line of writing has
                // its own height under the letters, which tags and songs don't, so those get it added.)
                writing.padding(.horizontal).padding(.top, 12).padding(.bottom, bottomPadding)
            }
            // Text first: Dabble Me is about the writing; photos follow it.
            if hasPhoto {
                EntryPhoto(url: entry.imageURL, isProcessing: entry.imageProcessing, day: entry.day, cornerRadius: 0)
                    .frame(maxWidth: .infinity)
            }
        }
        // Hold a #tag for Add Date (Edit Date when it's dated): its date, set right here (PRO).
        .environment(\.dateHashtag, model.me?.isPro == true ? DateHashtagAction(
            datedTags: Set((entry.datedHashtags ?? []).map { $0.tag.lowercased() })) { dating = DatingTag(tag: $0) } : nil)
        .sheet(item: $dating) { HashtagDateSheet(tag: $0.tag) }
        // An entry with nothing in it still takes a little room, not a line where it collapsed.
        .frame(minHeight: hasWriting || hasPhoto ? nil : 56)
    }

    private var writing: some View {
        // (The gap a Journal row has between an entry's words, its tags and its songs.)
        VStack(alignment: .leading, spacing: 10) {
            // Dated #tags and Spotify links at the end of the entry aren't shown twice: their pills
            // and the songs are right under it.
            let pilled = (entry.datedHashtags ?? []).map(\.tag)
            if let document = entry.document {
                // Selectable across paragraphs (SwiftUI's selection stops at each paragraph).
                SelectableDocumentText(blocks: RichText.droppingTrailing(hashtags: pilled, songLinks: !entry.songs.isEmpty, from: document), fontSize: bodySize * textSize.scale,
                                       design: fontStyle.uiDesign, lineSpacing: 5 * textSize.scale)
            } else if !entry.bodyText.isEmpty {
                Text(RichText.linkingURLs(in: RichText.readingHashtags(in: AttributedString.journal(RichText.droppingTrailing(hashtags: pilled, songLinks: !entry.songs.isEmpty, from: entry.bodyText)), font: bodyFont)))
                    .font(bodyFont)
                    .lineSpacing(5 * textSize.scale)
                    .textSelection(.enabled)
            }

            if let dated = entry.datedHashtags, !dated.isEmpty {
                DatedHashtagRow(hashtags: dated)
            }

            // The music icon says what they are; no "Songs" heading.
            if !entry.songs.isEmpty {
                SongList(songs: entry.songs, selected: song, select: play)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DatingTag: Identifiable {
    let tag: String
    var id: String { tag }
}

/// On This Day, under an entry: its calendar day in other years, earlier and later, each under
/// its month and year and how long ago (headings in the page; none pinned under the bar, which
/// made a long list stutter). Quieter than Today's rows (a few lines and a small photo), so a short
/// entry isn't drowned out by a long one from another year; a tap opens it. A free account sees
/// how many would be there (On This Day is PRO).
private struct SameDaySection: View {
    let sameDay: SameDayEntries
    /// How far down On This Day the page has been read (the bar follows it).
    let reading: ReadingSpot
    /// Today, by the journal's clock: how long ago each entry was is said from now, as
    /// everywhere else, not from the open entry.
    let today: JournalDay

    /// "November 2021 • 5 years ago".
    static func title(for entry: EntrySummary, today: JournalDay) -> String {
        guard let day = entry.day else { return entry.date }
        return "\(day.monthTitle) • \(day.ago(from: today))"
    }
    let onOpen: (Int) -> Void

    /// A Free account's line, up to "Dabble Me PRO": how many entries it would show, when there are any.
    private var upsellLead: String {
        switch sameDay.count {
        case 0: "See what you wrote on this date in past years with "
        case 1: "1 entry from another year would show here with "
        default: "\(sameDay.count) entries from other years would show here with "
        }
    }

    // The page's lazy stack takes these as its own rows (no container around them).
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // (No rule of its own over it: the entry ends in a soft line just above.)
            HStack(spacing: 8) {
                // Light grey: a label's icon, as on Today.
                appIcon("slab-backward")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text("On This Day")
                    .font(.system(.title3, design: .serif, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            // Clear of the entry and the line it ends in.
            .padding(.top, 28)
            // Gone under the bar (the scroll view's space starts at the bar's foot).
            .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).maxY < 0 } action: { passed in
                withAnimation(.easeOut(duration: 0.15)) { reading.headingPassed = passed }
            }
            if !sameDay.available {
                // "Dabble Me PRO" in olive: a tap opens Settings → Plan.
                ProUpsellLine(before: upsellLead)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 10)
                    .padding(.bottom, 24)
            }
        }
        .padding(.horizontal)
        if sameDay.available {
            ForEach(sameDay.entries) { other in
                MonthHeader(title: Self.title(for: other, today: today), isDay: true)
                    .padding(.horizontal)
                    .frame(height: 36)
                    .padding(.top, 8)
                MemoryRow(entry: other) { onOpen(other.id) }
                    // Held: the entry in the Journal's preview, with Open.
                    .modifier(MemoryPreview(entry: other) { onOpen(other.id) })
                    .padding(.horizontal)
                    .padding(.bottom, other.id == sameDay.entries.last?.id ? 24 : 4)
            }
        }
    }
}

/// One of On This Day's entries under an open entry: its date in the Journal's column, the start
/// of it (three lines) and its photo small beside it. The whole row opens the entry.
private struct MemoryRow: View {
    let entry: EntrySummary
    let open: () -> Void
    @ScaledMetric(relativeTo: .callout) private var textSize: CGFloat = 16
    @AppStorage(ReadingTextSize.storageKey) private var readingSize = ReadingTextSize.standard
    @AppStorage(ReadingFontStyle.storageKey) private var fontStyle = ReadingFontStyle.serif

    /// The entry's words, without the dated tags and song links at their end (as a Journal row
    /// leaves them off); an entry that's only a photo or a song says so.
    private var preview: String {
        let songs = entry.songs ?? []
        let text = RichText.droppingTrailing(hashtags: (entry.datedHashtags ?? []).map(\.tag), songLinks: !songs.isEmpty, from: entry.excerpt)
            .replacingOccurrences(of: #"https?://open\.spotify\.com/\S+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return RichText.readingExcerpt(text) }
        if entry.imageURL != nil || entry.imageProcessing { return "📷 Photo" }
        return songs.first.map { "🎶 \($0.label)" } ?? entry.excerpt
    }

    var body: some View {
        // A tap, not a Button: a button would also open the entry at the end of a sideways swipe
        // that began and ended on it.
        row
            .contentShape(.rect)
            .onTapGesture(perform: open)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(entry.day?.long ?? entry.date). \(preview)")
            .accessibilityHint("Opens the entry")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, open)
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 14) {
            DayBadge(day: entry.day, numberFont: .title3.weight(.semibold), height: 48)
            Text(preview)
                .font(.system(size: textSize * readingSize.scale, design: fontStyle.design))
                .foregroundStyle(.primary.opacity(0.82))
                .lineSpacing(3)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let url = entry.thumbnailURL(width: 300, height: 300) {
                EntryThumbnail(url: url)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Hides an open entry's bar and its floating ← Calendar → while reading down, and brings them
/// back on the way up, at the top, and on coming to rest at the very end (for the arrow to the
/// next day). As with the Journal's bars, a direction has to carry on a while (40pt down, 60pt
/// up) before they move; only the person's own scrolling moves them (not rows loading, nor the
/// bar's own inset changing as it goes); and not again for a moment after they have. Before,
/// they came back whenever the entry's foot was in view, so scrolling on through a long On This
/// Day had them pop in and out.
private struct HidesChromeOnScroll: ViewModifier {
    @Binding var hidden: Bool
    @State private var anchor: CGFloat = 0
    @State private var changed = Date.distantPast
    @State private var dragging = false
    @State private var atEnd = false

    private struct Spot: Equatable {
        /// The raw content offset: below zero while the page is still under the bar at its top.
        var offset: CGFloat
        var height: CGFloat
        var atEnd: Bool
    }

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                dragging = phase == .interacting || phase == .decelerating
                if phase == .idle, atEnd, hidden { set(false) }
            }
            .onScrollGeometryChange(for: Spot.self) { geometry in
                let end = geometry.contentSize.height + geometry.contentInsets.bottom - geometry.containerSize.height
                return Spot(offset: geometry.contentOffset.y, height: geometry.contentSize.height,
                            atEnd: geometry.contentOffset.y >= end - 8)
            } action: { old, new in
                atEnd = new.atEnd
                update(new, resized: abs(new.height - old.height) > 1)
            }
    }

    private func update(_ spot: Spot, resized: Bool) {
        guard !resized, Date.now.timeIntervalSince(changed) > 0.35 else { anchor = spot.offset; return }
        if spot.offset < 0 {
            set(false)
            anchor = spot.offset
        } else if !dragging {
            anchor = spot.offset
        } else if hidden {
            if spot.offset > anchor { anchor = spot.offset } else if anchor - spot.offset > 60 { set(false); anchor = spot.offset }
        } else {
            if spot.offset < anchor { anchor = spot.offset } else if spot.offset - anchor > 40 { set(true); anchor = spot.offset }
        }
    }

    private func set(_ value: Bool) {
        guard value != hidden else { return }
        changed = .now
        withAnimation(.snappy(duration: 0.25)) { hidden = value }
    }
}

/// The tab bar's glass for a floating group of buttons (a material before iOS 26).
struct GlassCapsule: ViewModifier {
    /// Glass tinted this color (the Journal's +, the main thing to tap), or plain.
    var tint: Color? = nil

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            let glass: Glass = if let tint { .regular.tint(tint).interactive() } else { .regular.interactive() }
            content.glassEffect(glass, in: .capsule)
        } else if let tint {
            content.background(tint, in: .capsule)
        } else {
            content
                .background(.regularMaterial, in: .capsule)
                .overlay(Capsule().strokeBorder(.quaternary))
        }
    }
}

/// Touch and hold an On This Day row: that entry's preview, as a day's in Stats.
private struct MemoryPreview: ViewModifier {
    let entry: EntrySummary
    let open: () -> Void
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        if let day = entry.day {
            content.dayPreview(day, isWritten: true, summary: entry, model: model, open: open, write: nil)
        } else {
            content
        }
    }
}

/// How far down On This Day an open entry has been read. Kept apart from the entry's page, so
/// that scrolling past the heading redraws only the bar's title and not the whole page.
@MainActor @Observable
final class ReadingSpot {
    /// On This Day's heading has scrolled up under the bar (which then says so in the date's place).
    var headingPassed = false
}

/// The bar's title: the entry's date, or "On This Day" once that's what's being read.
private struct EntryTitle<OnThisDay: View, DateTitle: View>: View {
    let reading: ReadingSpot
    let hasOnThisDay: Bool
    @ViewBuilder var onThisDay: OnThisDay
    @ViewBuilder var date: DateTitle

    var body: some View {
        if reading.headingPassed, hasOnThisDay { onThisDay } else { date }
    }
}

extension AttributedString {
    /// Entry text comes from the server as light Markdown (bold, italics, links); render it,
    /// falling back to plain text if it doesn't parse.
    static func journal(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

/// An entry's blocks as text. Paragraphs are separated by a blank line's worth of space, and
/// list items hang: wrapped lines line up with the item's text rather than its bullet or number.
struct DocumentText: View {
    let blocks: [DocumentBlock]
    let font: Font
    let scale: CGFloat
    let bodySize: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                block(item)
                    .padding(.top, index == 0 ? 0 : spacing(before: index))
            }
        }
        .font(font)
        .textSelection(.enabled)
    }

    private struct Item {
        let block: DocumentBlock
        let marker: String?
    }

    private var items: [Item] {
        let numbers = RichText.listNumbers(for: blocks)
        return blocks.enumerated().map { index, block in
            switch block.type {
            case .bullet: Item(block: block, marker: "•")
            case .number: Item(block: block, marker: "\(numbers[index]).")
            default: Item(block: block, marker: nil)
            }
        }
    }

    private func spacing(before index: Int) -> CGFloat {
        let bothList = blocks[index - 1].type.isList && blocks[index].type.isList
        return (bothList ? 6 : bodySize * 0.9) * scale
    }

    @ViewBuilder
    private func block(_ item: Item) -> some View {
        if item.block.type == .rule {
            Divider().padding(.vertical, 6)
        } else if let marker = item.marker {
            HStack(alignment: .firstTextBaseline, spacing: 6 * scale) {
                Text(marker)
                    .monospacedDigit()
                    .frame(minWidth: bodySize * 1.3 * scale, alignment: .trailing)
                    .accessibilityHidden(item.block.type == .bullet)
                text(for: item.block)
            }
            // A list inside another starts under its item's text.
            .padding(.leading, CGFloat(item.block.depth) * (bodySize * 1.3 + 6) * scale)
        } else {
            text(for: item.block)
        }
    }

    private func text(for block: DocumentBlock) -> some View {
        Text(RichText.linkingURLs(in: RichText.readingHashtags(in: RichText.displayString(from: [DocumentBlock(type: .paragraph, runs: block.runs)]), font: font)))
            .lineSpacing(5 * scale)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A reflection's sheet: open while Apple Intelligence writes it (`text` is nil until then).
struct EntryReflection: Identifiable {
    let id = UUID()
    var date: String
    /// The entry's text, for chatting about it after the reflection.
    var entryText = ""
    /// The entry and its editable content, so a summary of the chat can be added to it.
    var entryID: Int?
    var document: [DocumentBlock]?
    var text: String?
}

struct ReflectionSheet: View {
    let reflection: EntryReflection
    /// The entry after a summary of the chat was added to it.
    var onEntryUpdated: (EntryDetail) -> Void = { _ in }
    @Environment(AppModel.self) private var model
    @State private var summary = SummaryPhase.offer

    private enum SummaryPhase: Equatable {
        case offer, working, preview([JournalIntelligence.ChatSummary]), saving([JournalIntelligence.ChatSummary]), added, failed(String), dismissed
    }
    /// Reads the reflection aloud (the phone's own voice, on the device).
    /// After the reflection, a chat about the entry (on the device, never saved).
    @State private var chat: ReflectionChat?
    @State private var draft = ""
    /// Counts the replies sent: each gets a field of its own.
    @State private var field = 0
    @State private var detent = PresentationDetent.medium
    @FocusState private var replying: Bool

    var body: some View {
        // Laid out like Random Memory: the title and the X across the top, then the text.
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Reflection", icon: "slab-sparkles")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                SheetCloseButton()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !reflection.date.isEmpty {
                            Text(reflection.date)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.tint)
                        }
                        if let text = reflection.text {
                            // Light Markdown: the reply bolds its closing question.
                            Text(AttributedString.journal(text))
                                .font(.system(.title3, design: .serif))
                                .lineSpacing(4)
                                .textSelection(.enabled)
                                .transition(.opacity)
                                .accessibilityIdentifier("ReflectionText")
                            if let chat {
                                ForEach(chat.messages) { message in
                                    ChatBubble(message: message, isReplying: chat.isReplying && message == chat.messages.last)
                                        .id(message.id)
                                }
                                // After the first answer and reply: offer to keep it in the entry.
                                if canAddSummary, chat.messages.count >= 2, !chat.isReplying || summary != .offer {
                                    summaryOffer(chat)
                                }
                            }
                            privacyNote(chat?.messages.isEmpty == false
                                ? "On this device, and not saved anywhere.\nClosing this forgets the conversation."
                                : "Written on this device by Apple Intelligence.\nYour entry wasn't sent anywhere.")
                                .id("bottom")
                        } else {
                            VStack(spacing: 12) {
                                TypingDots(size: .large)
                                Text("Generating…")
                                    .font(.headline)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 160)
                            .accessibilityElement(children: .combine)
                            privacyNote("Apple Intelligence is writing this on your device.\nYour entry isn't sent anywhere.")
                        }
                    }
                    .padding(.bottom)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // A short reflection doesn't bounce, so pulling down drags the sheet closed.
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .animation(.easeOut(duration: 0.25), value: reflection.text)
                .onChange(of: chat?.messages.last?.text) {
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: summary) {
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                // Starting a reply: once the sheet has grown and the keyboard is up, the end of
                // the reflection (its question) is in view, not scrolled out above the field.
                .onChange(of: replying) { _, typing in
                    guard typing else { return }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
            }
            if reflection.text != nil, !reflection.entryText.isEmpty {
                replyField
            }
        }
        .padding([.horizontal, .top], 20)
        .padding(.bottom, reflection.text != nil ? 8 : 0)
        .presentationDragIndicator(.visible)
        .presentationDetents([.medium, .large], selection: $detent)
        // Room to read the conversation while typing.
        .onChange(of: replying) { _, typing in if typing { withAnimation { detent = .large } } }
    }

    /// Answer the reflection's question and keep talking it through.
    /// Typed or said (the composer's mic, beside it).
    private var replyField: some View {
        DictatedField(text: $draft, label: "Speak Your Reply", into: "your reply") {
            TextField("Reply to keep talking it through…", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .focused($replying)
                .id(field) // a new one after each send (see `send`)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 20))
                .accessibilityIdentifier("ReflectionReply")
                .onSubmit(send)
        } send: { isDictating in
            Button(action: send) {
                appIcon("slab-arrow-up")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                    .foregroundStyle(Color("OnAccent"))
                    .frame(width: 40, height: 40)
                    .background(Color.accentColor, in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chat?.isReplying == true || isDictating)
            .opacity(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isDictating ? 0.4 : 1)
            .accessibilityLabel("Send")
        }
    }

    /// Only where the writer can edit this entry in the app (PRO, and formatting the app can keep).
    private var canAddSummary: Bool {
        model.me?.canEdit == true && reflection.entryID != nil && reflection.document != nil
    }

    @ViewBuilder
    private func summaryOffer(_ chat: ReflectionChat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch summary {
            case .offer:
                Text("If you'd like to keep this, I can add the question and your answer, tidied up, to this day's entry.")
                    .foregroundStyle(.secondary)
                Button {
                    replying = false // the keyboard down, so the summary shows
                    Task { await summarize(chat) }
                } label: {
                    Label("Sum Up & Add to Entry", icon: "slab-sparkles")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            case .working:
                HStack(spacing: 8) {
                    TypingDots(size: .small)
                    Text("Summing up…").foregroundStyle(.secondary)
                }
            case .preview(let text), .saving(let text):
                // As it'll read in the entry: each question in bold, its answer under it.
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(text.enumerated()), id: \.offset) { _, part in
                        Text(part.question.isEmpty ? "" : part.question + "\n").bold() + Text(part.answer)
                    }
                }
                    // (Read as one piece, as it'll be in the entry.)
                    .accessibilityElement(children: .combine)
                    .font(.system(.body, design: .serif))
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.tint.opacity(0.08), in: .rect(cornerRadius: 12))
                    .accessibilityIdentifier("ReflectionSummary")
                HStack(spacing: 10) {
                    Button("Add to Entry") { Task { await addToEntry(text) } }
                        .filledButtonStyle()
                        .disabled(summary == .saving(text))
                    Button("Not Now") { summary = .dismissed }
                        .buttonStyle(.bordered)
                }
                .buttonBorderShape(.capsule)
            case .added:
                Label("Added to this day's entry.", icon: "slab-check")
                    .foregroundStyle(.tint)
            case .failed(let message):
                Text(message).foregroundStyle(.secondary)
                Button("Try Again") { Task { await summarize(chat) } }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            case .dismissed:
                EmptyView()
            }
        }
        .font(.subheadline)
        .fontWeight(.medium)
        .animation(.easeOut(duration: 0.2), value: summary)
    }

    private func summarize(_ chat: ReflectionChat) async {
        summary = .working
        do {
            let text = try await JournalIntelligence.chatSummary(entry: reflection.entryText, reflection: chat.reflection,
                                                                 conversation: chat.messages)
            summary = .preview(text)
        } catch {
            summary = .failed(error.localizedDescription)
        }
    }

    /// Adds the questions and their answers at the end of the entry, through the usual edit: each
    /// question as a bold paragraph and its answer under it, as a prompt answered while writing is.
    private func addToEntry(_ text: [JournalIntelligence.ChatSummary]) async {
        guard let id = reflection.entryID, let document = reflection.document else { return }
        summary = .saving(text)
        do {
            var added: [DocumentBlock] = []
            for part in text {
                if !part.question.isEmpty { added.append(.paragraph(DocumentRun(part.question, bold: true))) }
                added.append(.paragraph(DocumentRun(part.answer)))
            }
            let updated = try await model.updateEntry(id: id, document: document + added)
            onEntryUpdated(updated)
            summary = .added
        } catch {
            summary = .failed(error.localizedDescription)
        }
    }

    private func send() {
        guard let text = reflection.text else { return }
        let message = draft
        let wasTyping = replying
        draft = ""
        // A fresh field for the next reply. The keyboard can put the sent words back in the old
        // one (a pending autocorrection or dictation, committed as Send is tapped), or leave them
        // showing though the draft is empty; a new field has none of that to bring back.
        field += 1
        Task { @MainActor in
            if wasTyping { replying = true } // the keyboard stays up, on the new field
            try? await Task.sleep(for: .milliseconds(80))
            draft = ""
        }
        let chat = chat ?? ReflectionChat(entry: reflection.entryText, date: reflection.date, reflection: text, firstName: model.me?.firstName)
        self.chat = chat
        Task { await chat.send(message) }
    }

    /// Two short lines with the lock centered beside both.
    private func privacyNote(_ text: String) -> some View {
        HStack(spacing: 12) {
            appIcon("slab-lock")
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .padding(.top, 8)
    }
}

/// One turn of the reflection chat: the writer's on the right in a tinted bubble, the reply on
/// the left in the reflection's serif type (a spinner while it starts).
private struct ChatBubble: View {
    let message: ReflectionChat.Message
    let isReplying: Bool

    var body: some View {
        if message.fromWriter {
            Text(message.text)
                .font(.body)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.tint.opacity(0.14), in: .rect(cornerRadius: 18))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)
                .textSelection(.enabled)
        } else if message.text.isEmpty, isReplying {
            // The reply being written: the app's typing dots, where its words will be.
            TypingDots()
                .accessibilityLabel("Writing a reply")
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // Light Markdown, like the reflection: it bolds its question too.
            Text(AttributedString.journal(message.text))
                .font(.system(.title3, design: .serif))
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .accessibilityIdentifier("ReflectionChatReply")
        }
    }
}

/// Hashtags with a date (like the web's "Tags:"), on one line that scrolls sideways: each pill
/// shows how long it had been on this entry's day, briefly ("3 yrs, 5 mos", thin spaces). Tap to search;
/// long-press for the tag's date, with the age in full.
struct DatedHashtagRow: View {
    let hashtags: [DatedHashtag]
    @Environment(\.openURL) private var openURL
    @Environment(\.dateHashtag) private var dateHashtag
    /// All of them, wrapped, after a tap on "+2".
    @State private var showsAll = false

    var body: some View {
        // One line: as many as fit, then "+2" for the rest, which wraps them all down the page.
        // (Not a line that scrolls sideways: rows and the open entry have swipes of their own.)
        if showsAll || hashtags.count < 2 {
            FlowLayout(spacing: 6) { pills(hashtags.count) }
        } else {
            ViewThatFits(in: .horizontal) {
                ForEach((1...hashtags.count).reversed(), id: \.self) { count in
                    HStack(spacing: 6) { pills(count) }
                }
            }
        }
    }

    @ViewBuilder
    private func pills(_ count: Int) -> some View {
        pillButtons(hashtags.prefix(count))
        if count < hashtags.count {
            Button {
                withAnimation(.snappy(duration: 0.25)) { showsAll = true }
            } label: {
                Text("+\(hashtags.count - count)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.tint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.tint.opacity(0.12), in: .rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(hashtags.count - count) more dated tags")
        }
    }

    private func pillButtons(_ shown: ArraySlice<DatedHashtag>) -> some View {
        Group {
            ForEach(shown) { hashtag in
                Button {
                    search(hashtag)
                } label: {
                    HashtagPill(tag: hashtag.tag, age: hashtag.age)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .contextMenu {
                    Button { search(hashtag) } label: { Label("Search #\(hashtag.tag)", icon: "slab-search") }
                    // (In an open entry, for PRO: change the tag's date right here.)
                    if let dateHashtag {
                        Button { dateHashtag.open(hashtag.tag) } label: { Label("Edit Date", icon: "slab-calendar") }
                    }
                } preview: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(hashtag.tag)
                            .font(.headline)
                        Text(hashtag.age.prefix(1).uppercased() + hashtag.age.dropFirst())
                            .font(.system(.title3, design: .serif))
                        if let day = hashtag.day {
                            Text("\(hashtag.tag) is dated \(day.formatted(.dateTime.month(.wide).day().year()))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding()
                    .frame(width: 280, alignment: .leading)
                }
                .accessibilityLabel(hashtag.tag)
                .accessibilityValue(hashtag.age)
            }
        }
    }

    private func search(_ hashtag: DatedHashtag) {
        if let url = URL(string: "\(RichText.hashtagScheme):\(hashtag.tag)") { openURL(url) }
    }

}

/// The app's #tag pill: the tag in olive on a light olive card (which says it's a tag, so it has
/// no #), with its age beside it for a dated tag ("Leo  3yrs, 4mos"), on one line. Under entries, in the Actions sheet, and
/// anywhere tags show. One too long for the space it's given scrolls sideways inside its card.
struct HashtagPill: View {
    let tag: String
    /// "3 years and 4 months since entry", or nil for a tag without a date.
    var age: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line
            ScrollView(.horizontal) { line }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
        }
        .background(.tint.opacity(0.12), in: .rect(cornerRadius: 8))
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(tag)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.tint)
            if let age {
                Text(Self.shortAge(age))
                    .font(.footnote)
                    .foregroundStyle(.primary.opacity(0.72)) // stronger than .secondary on the tint
            }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
    }

    /// The age as the pill has room for it: "7 years, 11 months" (or "… and 11 months since
    /// entry", from an older server) → "7 yrs, 11 mos", a thin space (U+2009) between each number
    /// and its unit; a tag dated after the entry, "3 months from entry" → "in 3 mos" (lowercase,
    /// like a phrase: "Trip in 3 mos"); "today" → "Today".
    static func shortAge(_ age: String) -> String {
        var short = age.replacingOccurrences(of: " since entry", with: "").replacingOccurrences(of: " and ", with: ", ")
        if short.hasSuffix(" from entry") { short = "in " + short.dropLast(" from entry".count) }
        for (unit, abbreviation) in [("years", "yrs"), ("year", "yr"), ("months", "mos"), ("month", "mo"),
                                     ("weeks", "wks"), ("week", "wk"), ("days", "days"), ("day", "day")] {
            short = short.replacingOccurrences(of: "(\\d+) \(unit)\\b", with: "$1\u{2009}\(abbreviation)", options: .regularExpression)
        }
        if short.hasPrefix("in ") { return short }
        return short.prefix(1).uppercased() + short.dropFirst()
    }
}


/// Pull down on an entry to get a reflection; without Apple Intelligence there's nothing to pull for.
/// Not `.refreshable`: its bare spinner reads as "reload". The pull says what it does ("Pull to
/// reflect…", then "Release to reflect" with a tap of haptics) and fires when you let go.
private struct PullToReflect: ViewModifier {
    let action: (() async -> Void)?
    @State private var pull: CGFloat = 0
    @State private var isRunning = false
    private let threshold: CGFloat = 90

    private var armed: Bool { pull >= threshold }

    func body(content: Content) -> some View {
        if let action {
            content
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    -(geometry.contentOffset.y + geometry.contentInsets.top)
                } action: { _, overscroll in
                    pull = max(0, overscroll)
                }
                .onScrollPhaseChange { old, new in
                    guard old == .interacting, new != .interacting, armed, !isRunning else { return }
                    isRunning = true
                    Task {
                        await action()
                        isRunning = false
                    }
                }
                .overlay(alignment: .top) {
                    if pull > 8, !isRunning {
                        Label(armed ? "Release to reflect" : "Pull to reflect on this entry", icon: "slab-sparkles")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(armed ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .opacity(min(1, (pull - 8) / 40))
                            .frame(height: min(pull, threshold))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .sensoryFeedback(.impact(weight: .light), trigger: armed) { _, isArmed in isArmed }
                .animation(.easeOut(duration: 0.15), value: armed)
        } else {
            content
        }
    }
}

/// Keeps an open entry current with the rest of the app (its own modifier, to keep
/// `EntryDetailView.body`'s chain short for the type checker).
private struct FollowsSavesAndPane: ViewModifier {
    @Binding var entry: EntryDetail?
    /// The day without an entry on screen, if that's what the arrows reached.
    let blankDate: String?
    let isPaneRoot: Bool
    /// Pushed straight onto a list's stack (not opened from another entry's On This Day).
    let isStackRoot: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.entryPane) private var entryPane
    @Environment(\.pushedEntry) private var pushedEntry

    func body(content: Content) -> some View {
        content
            // Saved somewhere else (edited from its row's menu beside the entry pane): show the
            // saved text, so an edit from here doesn't start from the old one.
            .onChange(of: model.entrySaves) {
                if let saved = model.savedEntry, saved.id == entry?.id { entry = saved }
            }
            // At the root of the entry pane: tell it which entry this is after a swipe to another
            // day, so folding carries that one over and its row is the tinted one.
            .onChange(of: entry?.id) { _, id in
                if isPaneRoot, let id { entryPane?.showing(id) }
                if isStackRoot, let id { pushedEntry?.showing(id, blankDate) }
            }
            // And when it's a day without an entry, which day (so folding opens that day).
            .onChange(of: blankDate) { _, date in
                if isPaneRoot { entryPane?.showingDay(date) }
                if isStackRoot, let id = entry?.id { pushedEntry?.showing(id, date) }
            }
    }
}
