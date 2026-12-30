import SwiftUI

struct EntryRoute: Hashable {
    let id: Int
    /// A day without an entry that the entry's arrows had reached (YYYY-MM-DD): it opens on that
    /// day, not the entry (carried across folding and unfolding).
    var day: String? = nil
}

/// The Journal tab's views, as a row of words at the top: Entries, Calendar, Photos, Songs (once
/// there's a song in the journal) and Stats. (The code calls them pills.)
enum JournalMode: String, CaseIterable, Identifiable {
    // The raw values name the navigation bar (and are kept in scene storage); the list's pill
    // says "Entries" (`pillLabel`), since the tab is already the Journal.
    case list = "Journal"
    case calendar = "Calendar"
    case photos = "Photos"
    case playlist = "Songs"
    case stats = "Stats"

    var id: Self { self }

    var pillLabel: String { self == .list ? "Entries" : rawValue }

    var icon: String {
        switch self {
        case .list: "slab-list"
        case .calendar: "slab-calendar"
        case .stats: "slab-chart-bar"
        case .photos: "slab-images"
        case .playlist: "slab-music"
        }
    }
}

struct JournalView: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("journal.mode") private var mode = JournalMode.list
    /// Any entry has a song: only then is there a Songs pill. Remembered, so the pills don't
    /// change shape on opening while that's asked again.
    @AppStorage("journal.hasSongs") private var hasSongs = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var path = NavigationPath()
    /// On a wide screen, the entry open beside the timeline (see `EntryPaneLayout`).
    @State private var routing = EntryPaneRouting()
    @State private var expanded: Set<Int> = []
    /// Whether the pills are showing, and where (`JournalBars`); `barAnchor` is where the current
    /// direction began.
    @State private var bars = JournalBars()
    @State private var barAnchor: CGFloat = 0
    /// A pull to refresh, which opens its gap above the pills (`RefreshShelf`).
    @State private var shelf = RefreshShelf()
    @State private var barChanged = Date.distantPast
    @State private var isDragging = false
    /// A finger is on (or a flick is carrying) whichever view is showing: only that moves the bars.
    @State private var barDragging = false
    @State private var handledStatsRequest = 0
    /// Taps on the Calendar pill, and on the month's name on Today: each turns the calendar to this month.
    @State private var calendarTaps = 0
    /// A jump to a far month that's still being brought home (`settle`).
    @State private var jump: Task<Void, Never>?
    /// Bumped to scroll the view that's showing to its top (`TopScroller`).
    @State private var scrollToTop = 0
    /// Tapping the timeline scrubber: a calendar of written days, and the day picked from it.
    @State private var actions = EntryActions()
    @State private var composing = false
    /// The composer opens on this template (picked by holding +).
    @State private var composingTemplate = false
    @State private var showingProInfo = false
    @State private var scrollProgress = ScrollProgress()
    /// How tall the + row is: its room stays kept at the bottom while it's hidden.
    @State private var bottomRowHeight: CGFloat = 0
    @State private var isScrolling = false
    /// The entries on screen now (their days), for Jump to a Day from the scrubber to open on
    /// the day being read. A plain box, not observed: rows coming and going don't redraw the list.
    @State private var onScreen = OnScreenRows()
    /// Where the month whose name was tapped is on screen: the filter's list hangs from there. (Not
    /// from the name itself, which is made again as its entries load and as the list changes.)
    @State private var filterAnchor: CGRect?

    /// Entries open beside the list: a wide screen, and a view that opens entries (Stats doesn't).
    private var showsPane: Bool { sizeClass == .regular && mode != .stats }

    /// New Entry is in the tab bar's row, which shrinks by itself on the way down.
    private var newInTabBar: Bool { NewTab.isShown(in: sizeClass) }

    var body: some View {
        EntryPaneLayout(showsPane: showsPane, routing: $routing) {
            // Beside the pane, rows are shorter with a small photo: the entry is open on the right.
            stack.environment(\.compactTimelineRows, showsPane)
        }
            .animation(.snappy(duration: 0.25), value: showsPane)
            .onChange(of: path.count) { _, count in routing.pathChanged(count: count) }
            .onChange(of: model.deletedEntryID) { _, id in routing.entryDeleted(id) }
            // Opened or closed (iPhone Duo), or an iPad's window resized: the open entry moves
            // between the pane and the stack (by width alone, so one left in the pane while
            // on Stats isn't stranded there).
            .onChange(of: sizeClass) { routing.widthChanged(wide: sizeClass == .regular, path: &path) }
    }

    /// Opens an entry: beside the list on a wide screen, over it otherwise.
    private func open(_ route: EntryRoute) {
        routing.open(route, wide: showsPane, path: &path)
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            modeContent
                .journalEdgeSwipe(pillModes, mode: $mode, isOn: sizeClass == .compact && path.isEmpty) // a trial: see its file
                .background { TopScroller(trigger: scrollToTop).accessibilityHidden(true) }
                // The whole screen, whatever is showing: a loading spinner on its own is only as
                // tall as itself, and the + below would ride up to sit under it (Stats).
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // The room the hidden + leaves, for the Songs player to drop into (else it
                // floats with a band of empty bar under it).
                .environment(\.journalHiddenRowHeight, !newInTabBar && bars.isHidden ? bottomRowHeight : 0)
                // The pills hide while reading down, in every view, and come back on the way up.
                .onScrollPhaseChange { _, phase in
                    barDragging = phase == .interacting || phase == .decelerating
                }
                // With the content's height, so a jump from rows loading or resizing isn't taken
                // for scrolling.
                .onScrollGeometryChange(for: BarScroll.self) { BarScroll(offset: $0.contentOffset.y, height: $0.contentSize.height) } action: { old, new in
                    updateBar(for: new.offset, contentResized: abs(new.height - old.height) > 1)
                }
                // No title bar at all (as on Today): the page, under the views.
                .toolbarVisibility(.hidden, for: .navigationBar)
                // Reading down, a tab bar that can't shrink goes too.
                .toolbarVisibility(!newInTabBar && bars.isHidden ? .hidden : .automatic, for: .tabBar)
                .environment(\.journalBars, bars)
                .environment(\.refreshShelf, shelf)
                .safeAreaInset(edge: .top, spacing: 0) { pillsRow }
                .safeAreaInset(edge: .bottom, spacing: 0) { if !newInTabBar { bottomRow } }
                // Not shown, but it names the page (and the back step of an entry opened from it).
                .navigationTitle(mode.rawValue)
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: EntryRoute.self) {
                    EntryDetailView(entryID: $0.id, startDay: $0.day)
                        .environment(\.pushedEntry, PushedEntryLink { id, day in routing.pushedShowing(id: id, day: day) })
                        .reachesPane(showsPane)
                }
                // Once written, the new entry opens in full under the closing composer.
                .sheet(isPresented: $composing, onDismiss: { composingTemplate = false }) {
                    NewEntryComposer(model: model, withTemplate: composingTemplate) { open(EntryRoute(id: $0.id)) }
                }
                .entryActionSheets(actions) { open(EntryRoute(id: $0)) }
                // "Open" from the shake-for-a-memory sheet, or the widget's entry. Also on first
                // appearing: the Journal tab may not exist yet when the request comes.
                .onChange(of: model.openEntryRequest, initial: true) { _, id in
                    guard let id else { return }
                    model.openEntryRequest = nil
                    mode = model.openEntryOver ?? .list
                    model.openEntryOver = nil
                    if mode == .list { model.showOpened(id: id) }
                    open(EntryRoute(id: id))
                }
                // Also on first appearing: the Journal tab may not exist yet when Today asks.
                .onChange(of: model.statsRequest, initial: true) { _, request in
                    guard request != handledStatsRequest else { return }
                    handledStatsRequest = request
                    path = NavigationPath()
                    mode = .stats
                }
                .onChange(of: model.journalModeRequest, initial: true) { _, request in
                    guard let request else { return }
                    model.journalModeRequest = nil
                    path = NavigationPath()
                    if request == .calendar { calendarTaps += 1 } // this month, wherever it was left
                    mode = request
                }
                .onChange(of: model.journalComposeRequest, initial: true) { _, withTemplate in
                    guard let withTemplate else { return }
                    model.journalComposeRequest = nil
                    if path.isEmpty {
                        composingTemplate = withTemplate
                        composing = true
                    } else {
                        // An entry's open over the page this sheet belongs to.
                        model.composingDay = StatsDay(day: model.today?.day ?? JournalDay(localDate: .now), withTemplate: withTemplate)
                    }
                }
                .onChange(of: model.journalTopRequest) {
                    path = NavigationPath()
                    mode = .list
                    Task {
                        try? await Task.sleep(for: .milliseconds(80))
                        scrollToTop += 1
                    }
                }
                .sheet(isPresented: $showingProInfo) { ProInfoView(feature: .writing) }
                // Another view, or back from an entry: the pills are showing.
                // (And no finger on it yet: a flick still carrying the last view when it was
                // swapped out never reports coming to rest, and Stats scrolling itself into place
                // as it loads would then read as reading down, hiding the pills and bringing
                // them straight back.)
                .onChange(of: mode) { bars.hide(false); shelf.close(); model.tabBarOpens += 1; barDragging = false }
                .onChange(of: path.count) { bars.hide(false); barDragging = false }
                // A year or month picked, or all of them again: a new list, at its top.
                // (A jump isn't stopped here: one to a month from Stats starts along with this.)
                .onChange(of: model.journalFilter) {
                    bars.hide(false)
                    shelf.close()
                    model.tabBarOpens += 1
                    barDragging = false
                    scrollProgress.value = 0
                }
                .overlay(alignment: .topLeading) { filterList }
                .overlay(alignment: .topTrailing) {
                    if mode == .list, let filter = model.journalFilter {
                        JournalFilterChip(filter: filter, bars: bars, shelf: shelf) {
                            jump?.cancel()
                            model.filterJournal(nil)
                        }
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // as the month beside it
                    }
                }
                // The shrunk tab bar's Journal button: the pills come back too, and the page stays put.
                .onChange(of: model.currentTabTaps) {
                    guard bars.isHidden, model.selectedTab == .journal else { return }
                    bars.hide(false)
                    barChanged = .now
                }
                // Asked on opening the Journal and on each change of view, so a song added since
                // brings in the Songs pill.
                .task(id: mode) {
                    guard let has = try? await model.hasSongs() else { return }
                    hasSongs = has
                }
                .reachesPane(showsPane)
        }
    }

    /// The views offered: Songs only once there's a song (or it's already showing, say from an
    /// entry's player).
    private var pillModes: [JournalMode] {
        JournalMode.allCases.filter { $0 != .playlist || hasSongs || mode == .playlist }
    }

    /// The Journal's views at the top, on paper that runs up behind the
    /// clock. They float over the view, in room it always keeps for them: reading down they slide
    /// up behind the clock, and back down over the entries on the way up. The paper behind the
    /// clock stays, joined to the month's band.
    private var pillsRow: some View {
        JournalPills(items: pillModes, selected: mode) { picked in
            // This month, tapped again. (Back from an entry keeps its place.)
            if picked == .calendar { calendarTaps += 1 }
            if picked != mode {
                mode = picked
            } else if picked != .calendar {
                // The view that's showing: back to its top, with everything around it showing too.
                bars.hide(false)
                model.tabBarOpens += 1
                scrollToTop += 1
            }
        }
        // Any larger and they'd only be made smaller again, to fit.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(maxWidth: 480)
        .padding(.horizontal, 12) // in line with the month's name, and the rows
        .frame(maxWidth: .infinity)
        .modifier(FloatingPills(bars: bars, shelf: shelf))
    }

    /// How far in from the screen's sides the floating tab bar sits on iPhone (iOS 26): 20.3pt in
    /// the simulator; 21 puts the +'s glass edge on it.
    private static let tabBarInset: CGFloat = 21

    /// + (New Entry) floating at the bottom right, where the tab bar has no New of its own. It
    /// steps aside while reading down.
    private var bottomRow: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            newEntryButton
        }
        .padding(.horizontal, Self.tabBarInset)
        .padding(.bottom, 10)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomRowHeight = $0 }
        .opacity(bars.isHidden ? 0 : 1)
        .offset(y: bars.isHidden ? 40 : 0)
        // Quick, so the row is gone with the tab bar rather than fading on after it.
        .animation(.easeOut(duration: 0.15), value: bars.isHidden)
        .allowsHitTesting(!bars.isHidden)
        .accessibilityHidden(bars.isHidden)
    }

    /// Photos or Songs, filling the page.
    private var mediaPage: some View {
        Group {
            if mode == .playlist {
                PlaylistView { open($0) }
            } else {
                PhotoGridView { open($0) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var modeContent: some View {
        switch mode {
        case .list: content
        case .stats:
            if model.me?.maySeeStats == false {
                ProInfoView(feature: .stats, showsDoneButton: false,
                            rewindYear: RewindSeason.year(on: model.today?.day ?? JournalDay(localDate: .now)))
            } else {
                // Its Entries and Photos tiles go to those views.
                StatsView {
                    // (All the entries it counts, not just the ones last picked out.)
                    if $0 == .list { model.filterJournal(nil) }
                    mode = $0
                }
            }
        case .photos, .playlist: mediaPage
        case .calendar:
            JournalCalendarView(showsToday: calendarTaps) { open($0) } read: {
                model.filterJournal($0)
                mode = .list
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.months.isEmpty {
            if !model.hasLoaded && model.timelineError == nil {
                ProgressView()
            } else if let error = model.timelineError {
                ContentUnavailableView {
                    Label("Couldn't load your journal", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { Task { await model.refresh() } }
                }
            } else {
                ContentUnavailableView {
                    Label("No entries yet", icon: "slab-envelope")
                } description: {
                    // Only for someone who can't write in the app: otherwise the button is the way in.
                    if model.me?.canWrite != true {
                        Text("Reply to your Dabble Me email and your entry will show up here.")
                    }
                } actions: {
                    if model.me?.canWrite == true {
                        Button("Write Your First Entry") { composing = true }
                            .filledButtonStyle()
                            .buttonBorderShape(.capsule)
                            .controlSize(.large)
                            .fontWeight(.medium)
                            .padding(.top, 21) // as far under the title as the icon is over it
                    }
                }
                .refreshDots { await model.refresh() }
            }
        } else {
            timeline
                // Another filter is another list, so it starts at its top: nothing scrolls there.
                .id(model.journalFilter)
        }
    }

    /// The years and months to choose from, hung from the month's name that was tapped.
    private var filterList: some View {
        GeometryReader { page in
            let place = page.frame(in: .global)
            let screen = CGSize(width: place.width + page.safeAreaInsets.leading + page.safeAreaInsets.trailing,
                                height: place.height + page.safeAreaInsets.top + page.safeAreaInsets.bottom)
            let anchor = filterAnchor ?? .zero
            Color.clear
                .frame(width: anchor.width, height: anchor.height)
                .popover(isPresented: Binding(get: { filterAnchor != nil }, set: { if !$0 { filterAnchor = nil } }),
                         attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                    JournalFilterList(choices: JournalFilter.choices(months: model.months, chosen: model.journalFilter,
                                                                     thisYear: (model.today?.day ?? JournalDay(localDate: .now)).yearNumber),
                                      chosen: model.journalFilter,
                                      width: min(screen.width - 56, 380), maxHeight: screen.height * 0.6) { picked in
                        filterAnchor = nil
                        jump?.cancel()
                        model.filterJournal(picked)
                    }
                    .presentationCompactAdaptation(.popover)
                    .presentationBackground(Color(.systemBackground)) // solid: the page showing through smudges the words
                }
                .offset(x: anchor.minX - place.minX, y: anchor.minY - place.minY)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var timeline: some View {
        ScrollViewReader { proxy in
            List {
                // Written here and still to be sent, or sorted out.
                ForEach(UnsentEntries.shared.listed) { item in
                    UnsentRow(item: item).listRowBackground(Color("Paper"))
                }
                if model.showsOfflineCopy {
                    Label(OfflineJournal.message, systemImage: "wifi.slash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color("Paper"))
                } else if let error = model.timelineError {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                        Button("Try Again") { Task { await model.refresh() } }
                            .buttonStyle(.borderless)
                    }
                    .font(.footnote)
                    .listRowBackground(Color("Paper")) // between the tabs and the first month's band
                }
                ForEach(model.shownMonths) { month in
                    monthSections(month)
                }
            }
            .listStyle(.plain)
            .listSectionSpacing(0) // a month's band starts right under the last one's entries
            .scrollIndicators(.hidden) // the timeline scrubber replaces the standard indicator
            .stickyUnderPills()
            .environment(\.defaultMinListHeaderHeight, 0) // no taller than its band
            // Pull to reset: collapses expanded entries and picks up new ones.
            .refreshDots {
                withAnimation(.snappy(duration: 0.25)) { expanded = [] }
                await model.refreshPulled()
            }
            .onChange(of: scrollToTop) { jump?.cancel() }
            // A month picked in Stats. (Also on first appearing: the list has only just come back.)
            .onChange(of: model.journalMonthRequest, initial: true) { _, key in
                guard let key else { return }
                model.journalMonthRequest = nil
                guard let month = model.months.first(where: { $0.key == key }) else { return }
                jump?.cancel()
                jump = Task { await settle(proxy, on: month) }
            }
            // A finger on the list takes over from a jump that's still settling.
            .onChange(of: isDragging) { _, dragging in if dragging { jump?.cancel() } }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                let scrollable = geometry.contentSize.height - geometry.containerSize.height
                return scrollable > 0 ? min(max((geometry.contentOffset.y + geometry.contentInsets.top) / scrollable, 0), 1) : 0
            } action: { _, progress in
                scrollProgress.value = progress
            }
            .onScrollPhaseChange { _, phase in
                isScrolling = phase.isScrolling
                isDragging = phase == .interacting || phase == .decelerating
            }
            .overlay(alignment: .trailing) {
                if model.shownMonths.count >= 3 {
                    // Beside the entry pane, held in from the list's edge: on iPhone Duo that
                    // edge is the fold, where a thumb is hard to grab.
                    ProgressReader(progress: scrollProgress) { progress in
                        TimelineScrubber(months: model.shownMonths, progress: progress, isScrolling: isScrolling, inset: showsPane ? TimelineScrubber.foldInset : 0, onSelect: { month in
                            jump?.cancel()
                            // Jump to the month's first row: its first entry if loaded, else its first placeholder.
                            if let first = model.monthEntries[month.key]?.first {
                                proxy.scrollTo(first.id, anchor: .top)
                            } else {
                                proxy.scrollTo(PlaceholderID(month: month.key, index: 0), anchor: .top)
                            }
                        }, onRelease: { month in
                            // Load where the scrubber landed now, and make sure the list really is
                            // there: a far jump lands short (below).
                            jump?.cancel()
                            jump = Task { await settle(proxy, on: month) }
                        }, onTap: {
                            // On the month of the entry at the top of the screen (the newest showing).
                            if let day = onScreen.newest(in: model.journalFilter).flatMap({ JournalDay($0) }) { model.dayPickerOpensOn = day }
                            model.showsDayPicker = true
                        })
                    }
                    // Clear of the filter's chip.
                    .padding(.top, model.journalFilter == nil ? 0 : MonthHeader.bandHeight)
                }
            }
        }
    }

    /// Makes a far jump arrive. The list only guesses the heights of rows it hasn't drawn, and
    /// real rows (photos, long entries) are taller than its guess, so one jump across years of
    /// them stops short. This loads the month, then jumps again and again, each from nearer with
    /// more rows measured, until the month is on screen and stays there.
    @MainActor
    private func settle(_ proxy: ScrollViewProxy, on month: MonthCount) async {
        func go() {
            if let first = model.monthEntries[month.key]?.first {
                proxy.scrollTo(first.id, anchor: .top)
            } else {
                proxy.scrollTo(PlaceholderID(month: month.key, index: 0), anchor: .top)
            }
        }
        withAnimation { go() }
        await model.loadMonths(around: month.key)
        // Arrived once the month has its entries and has stayed put for a few looks. (It may
        // have been loading already, in which case the wait above was no wait at all.)
        var arrived = 0
        for _ in 0..<40 {
            guard !Task.isCancelled else { return }
            go()
            try? await Task.sleep(for: .milliseconds(200))
            arrived = model.monthEntries[month.key] != nil && model.isMonthVisible(month.key) ? arrived + 1 : 0
            if arrived >= 3 { break }
        }
        guard !Task.isCancelled else { return }
        go()
    }

    /// A month's rows under its sticky "Month YYYY" header (an expanded entry's date floats down
    /// its left side, so the header stays the month).
    @ViewBuilder
    private func monthSections(_ month: MonthCount) -> some View {
        let filter = model.journalFilter
        if let entries = model.monthEntries[month.key] {
            Section {
                ForEach(entries) { entry in
                    TimelineEntryRow(entry: entry, isExpanded: expanded.contains(entry.id), actions: actions,
                                     onExpand: { if showsPane { open(EntryRoute(id: entry.id)) } else { expand(entry) } }, onOpen: { open(EntryRoute(id: entry.id)) })
                        .entryRowMenu(entry, actions: actions) { open(EntryRoute(id: entry.id)) }
                        .timelineRowLayout()
                        .listRowBackground(openRowBackground(entry.id))
                        .onAppear { onScreen.days[OnScreenRows.Row(id: entry.id, filter: filter)] = entry.date }
                        .onDisappear { onScreen.days[OnScreenRows.Row(id: entry.id, filter: filter)] = nil }
                }
            } header: {
                MonthHeader(title: month.title, isBand: true) { filterAnchor = $0 }
                    // Room for the chip beside it.
                    .dynamicTypeSize(...(filter == nil ? DynamicTypeSize.accessibility5 : .xxxLarge))
                    .onAppear { model.monthAppeared(month.key, in: filter) }
                    .onDisappear { model.monthDisappeared(month.key, in: filter) }
            }
            .task {
                // Reload a month a refresh marked stale once it's back on screen.
                guard model.isStale(month.key) else { return }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                await model.loadMonth(month.key)
            }
        } else {
            Section {
                // Placeholders sized like real rows keep scrolling (and the scrubber) proportional.
                ForEach(0..<month.count, id: \.self) { index in
                    EntryRowPlaceholder()
                        .id(PlaceholderID(month: month.key, index: index))
                        .timelineRowLayout()
                }
                .task {
                    // Wait until the month settles on screen, so flicking or scrubbing past it
                    // doesn't fire a request for every month along the way.
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { return }
                    await model.loadMonth(month.key)
                }
            } header: {
                MonthHeader(title: month.title, isBand: true) { filterAnchor = $0 }
                    // Room for the chip beside it.
                    .dynamicTypeSize(...(filter == nil ? DynamicTypeSize.accessibility5 : .xxxLarge))
                    .onAppear { model.monthAppeared(month.key, in: filter) }
                    .onDisappear { model.monthDisappeared(month.key, in: filter) }
            }
        }
    }

    /// Hides the bars after ~40pt of scrolling down and shows them after ~60pt up, only while the
    /// person is scrolling, and not again for a moment after it changes.
    private struct BarScroll: Equatable {
        let offset: CGFloat
        let height: CGFloat
    }

    private func updateBar(for offset: CGFloat, contentResized: Bool = false) {
        // At the top they always show, whatever else is going on: the first month rests under them.
        if offset < 0 {
            if bars.isHidden { bars.hide(false); barChanged = .now }
            barAnchor = offset
            return
        }
        // Rows loading (placeholders turning into entries) move the offset without anyone scrolling.
        guard !contentResized, Date.now.timeIntervalSince(barChanged) > 0.35 else { barAnchor = offset; return }
        let wasHidden = bars.isHidden
        defer { if bars.isHidden != wasHidden { barChanged = .now } }
        if !barDragging {
            barAnchor = offset
        } else if bars.isHidden {
            if offset > barAnchor { barAnchor = offset } else if barAnchor - offset > 60 { bars.hide(false); barAnchor = offset }
        } else {
            if offset < barAnchor { barAnchor = offset } else if offset - barAnchor > 40 { bars.hide(true); barAnchor = offset }
        }
    }

    /// The row of the entry open in the pane, tinted so it's clear which one that is.
    private func openRowBackground(_ id: Int) -> Color? {
        showsPane && routing.openID == id ? Color.accentColor.opacity(0.1) : nil
    }

    private func expand(_ entry: EntrySummary) {
        withAnimation(.snappy(duration: 0.25)) { _ = expanded.insert(entry.id) }
    }

    private static let plusSide: CGFloat = 46
    /// The + was held (one template: the entry starts from it), so the tap that ends the hold
    /// does nothing more.
    @State private var heldPlus = false

    /// + : a tap writes a new entry; held, a menu of the writer's templates (Settings → Entry
    /// Templates), and the entry starts from the one picked. With just one there's nothing to
    /// pick: a hold starts from it. Without templates (or without writing in the app) a hold is
    /// just a tap.
    private var newEntryButton: some View {
        let templates = model.me?.canWrite == true ? EntryTemplate.templates.filter { !$0.runs.isEmpty } : []
        return Group {
            if templates.isEmpty {
                Button { startWriting() } label: { plusLabel }
            } else if templates.count == 1, let only = templates.first {
                Button {
                    // (The tap that ends a hold isn't a second, blank entry.)
                    if heldPlus { heldPlus = false } else { startWriting() }
                } label: { plusLabel }
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in
                        heldPlus = true
                        HoldHaptic.play()
                        write(with: only)
                    })
                    .accessibilityHint("Touch and hold to start from \(only.name).")
                    .accessibilityAction(named: "Start from \(only.name)") { write(with: only) }
            } else {
                Menu {
                    ForEach(templates) { template in
                        Button(template.name) { write(with: template) }
                    }
                } label: {
                    plusLabel
                } primaryAction: {
                    startWriting()
                }
                .menuIndicator(.hidden)
                .accessibilityHint("Touch and hold to start from a template.")
            }
        }
        .buttonStyle(.plain)
        // A hold whose lift slid off the + never got its tap: start afresh once the entry closes.
        .onChange(of: composing) { _, open in if !open { heldPlus = false } }
        // Olive, so the one thing to tap stands out from the pills beside it. A capsule as wide
        // as it's tall: a circle.
        .modifier(GlassCapsule(tint: Color("AccentColor")))
        .accessibilityLabel("New Entry")
    }

    private var plusLabel: some View {
        appIcon("slab-plus")
            .resizable()
            .scaledToFit()
            .frame(width: 18, height: 18)
            .foregroundStyle(Color("OnAccent"))
            .frame(width: Self.plusSide, height: Self.plusSide)
            .contentShape(.circle)
    }

    /// A new entry that starts from `template` (it's then the one the empty page offers first).
    private func write(with template: SavedTemplate) {
        EntryTemplate.markUsed(template)
        composingTemplate = true
        composing = true
    }

    private func startWriting() {
        if model.me?.canWrite == true {
            composing = true
        } else {
            showingProInfo = true
        }
    }

}

private struct PlaceholderID: Hashable {
    let month: String
    let index: Int
}

struct MonthHeader: View {
    let title: String
    /// A day's date rather than a month (On This Day, a throwback).
    var isDay = false
    /// On a band of paper from edge to edge, as on the web (the Journal's list and Songs).
    var isBand = false
    /// The band is a button (with a small chevron by the month) that opens the filter's list, given
    /// where the month's name is on screen.
    var openFilter: ((CGRect) -> Void)?

    @State private var place = PlaceOnScreen.Place()

    /// About how tall the band is, for the dates that float under it (`timelinePinsDates`).
    static let bandHeight: CGFloat = 41

    var body: some View {
        if isBand {
            Group {
                if let openFilter {
                    button(openFilter)
                } else {
                    text.padding(.horizontal, 12).padding(.vertical, 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color("Paper"))
            // In a stack of its own: a list's header is a row to a bare Divider, which then stands up.
            .overlay(alignment: .bottom) { VStack(spacing: 0) { Divider() } }
            .listRowInsets(EdgeInsets())
        } else {
            text
        }
    }

    /// The whole band takes the tap (a scroll that starts on it still scrolls); the list hangs from
    /// the name.
    private func button(_ open: @escaping (CGRect) -> Void) -> some View {
        Button { open(place.frame()) } label: {
            HStack(spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .foregroundStyle(.tint)
            .background { PlaceOnScreen(place: place) }
            .padding(.horizontal, 12) // the rows' own (`timelineRowLayout`)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint("Filters by year or month")
        .accessibilityAddTraits(.isHeader)
    }

    private var text: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.tint) // olive, like Random Memory's date
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Where a view is on screen, asked for when it's needed (a sticky band's place changes with every
/// frame of a scroll, and SwiftUI doesn't know of the list's own lift).
private struct PlaceOnScreen: UIViewRepresentable {
    @MainActor
    final class Place {
        weak var view: UIView?
        func frame() -> CGRect { view.map { $0.convert($0.bounds, to: nil) } ?? .zero }
    }
    let place: Place

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { place.view = view }
}

/// How far down the list is, 0 to 1. It changes on every frame of a scroll, so only the scrubber
/// reads it (`ProgressReader`): as the Journal's own state, each frame would redo the whole page.
@MainActor
@Observable
private final class ScrollProgress {
    var value: CGFloat = 0
}

private struct ProgressReader<Content: View>: View {
    let progress: ScrollProgress
    @ViewBuilder let content: (CGFloat) -> Content

    var body: some View { content(progress.value) }
}

private struct EntryRowPlaceholder: View {
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            RoundedRectangle(cornerRadius: 6).fill(.quaternary).frame(width: 42, height: 40)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(height: 14)
                }
                RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: 180, height: 14)
            }
        }
        .padding(.vertical, 4)
        .frame(height: 150, alignment: .top) // about a real row with a few lines (some have photos)
        .redacted(reason: .placeholder)
        .accessibilityHidden(true)
    }
}

extension Binding where Value == Bool {
    /// `true` while `optional` is non-nil; setting `false` clears it. For alerts driven by an error message.
    static func present<T: Sendable>(_ optional: Binding<T?>) -> Binding<Bool> {
        Binding(get: { optional.wrappedValue != nil }, set: { if !$0 { optional.wrappedValue = nil } })
    }
}

/// The Journal's rows on screen, by entry id: each one's day ("2025-11-07"). (And by the filter
/// they're in: a list that's been replaced says its rows have gone after the new one's have come.)
private final class OnScreenRows {
    struct Row: Hashable {
        let id: Int
        let filter: JournalFilter?
    }
    var days: [Row: String] = [:]

    func newest(in filter: JournalFilter?) -> String? {
        days.filter { $0.key.filter == filter }.values.max()
    }
}

/// The Journal's views as plain words with even gaps, the one showing in bold and the rest grey.
/// Always the names (Paul: never icons); where they're tight (a narrow phone at a large text size,
/// the list's column beside an entry pane) they all shrink alike to fit. Like the tab bar, a finger
/// can slide along them: the bold follows it, and the view under it opens when it lifts (a tap is
/// the same slide, without the sliding).
private struct JournalPills: View {
    let items: [JournalMode]
    let selected: JournalMode
    let pick: (JournalMode) -> Void

    /// The word under a finger that's down on them, shown as chosen until it lifts (and cleared
    /// on its own should the touch be cancelled).
    @GestureState private var pressed: JournalMode?
    /// Each word's place in the row, to find the one under the finger.
    @State private var frames: [JournalMode: CGRect] = [:]
    @ScaledMetric(relativeTo: .callout) private var textSize: CGFloat = 16
    /// (nonisolated: `onGeometryChange` reads it off the main actor.)
    private nonisolated static let space = "JournalPills"

    private var shown: JournalMode { pressed ?? selected }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach([1, 0.92, 0.84, 0.76, 0.68, 0.6], id: \.self) { words(size: textSize * $0) }
        }
        .coordinateSpace(.named(Self.space))
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .updating($pressed) { drag, pressed, _ in pressed = pill(at: drag.location.x) }
                .onEnded { drag in
                    if let chosen = pill(at: drag.location.x) { pick(chosen) }
                }
        )
        .animation(.snappy(duration: 0.25), value: items)
        // A tick for each word the finger crosses, as on the tab bar.
        .sensoryFeedback(.selection, trigger: shown)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Journal views")
    }

    private func words(size: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(items) { option in
                if option != items.first { Spacer(minLength: 10) }
                let isOn = option == shown
                // Always as wide as it is in bold, so a word turning bold moves no other.
                Text(option.pillLabel)
                    .font(.system(size: size, weight: .bold))
                    .hidden()
                    .overlay {
                        Text(option.pillLabel)
                            .font(.system(size: size, weight: isOn ? .bold : .medium))
                            .foregroundStyle(isOn ? .primary : .secondary)
                            .fixedSize()
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: {
                        frames[option] = $0
                    }
                    // Still a button to VoiceOver and UI tests (a test's tap is a real touch, so
                    // the slide above picks it).
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(option.pillLabel)
                    .accessibilityIdentifier("JournalMode-\(option.pillLabel)")
                    .accessibilityAddTraits(option == selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { pick(option) }
            }
        }
    }

    /// The word nearest `x`: each takes the taps halfway into the gaps beside it.
    private func pill(at x: CGFloat) -> JournalMode? {
        func distance(_ frame: CGRect) -> CGFloat { max(frame.minX - x, x - frame.maxX, 0) }
        return items.compactMap { item in frames[item].map { (item, distance($0)) } }.min { $0.1 < $1.1 }?.0
    }
}

extension EnvironmentValues {
    /// While reading down: the height of the Journal's hidden + row, whose room at the bottom
    /// is still kept (0 while it shows).
    @Entry var journalHiddenRowHeight: CGFloat = 0
    @Entry var journalBars: JournalBars?
}

/// The Journal's pills: hidden while reading down (as are the tab bar and the + over it, where the
/// bar doesn't shrink by itself). An object of its own, read only by what moves with them: as the
/// Journal's own state, each change redrew every row, a stutter in the middle of a scroll.
@MainActor
@Observable
final class JournalBars {
    private(set) var isHidden = false
    /// The pills' own height: the room kept for them at the top of every view, shown or not, so
    /// nothing under them moves as they go and come back.
    var pillsHeight: CGFloat = 0
    /// Where the pills end when they show, down from the top of the screen.
    var pillsBottom: CGFloat = 0

    /// How far up the pills are, out of the way: a sticky month goes up with them, as far.
    var lift: CGFloat { isHidden ? pillsHeight : 0 }

    func hide(_ hide: Bool) {
        guard hide != isHidden else { return }
        withAnimation(.easeInOut(duration: 0.2)) { isHidden = hide }
    }
}

/// The pills over the view, on paper: up behind the clock while hidden, down with a pull to refresh.
private struct FloatingPills: ViewModifier {
    let bars: JournalBars
    let shelf: RefreshShelf

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bars.pillsHeight = $0 }
            .modifier(OnRefreshShelf(shelf: shelf))
            .offset(y: -bars.lift)
            // The clock's paper, over the pills as they pass under it.
            .overlay(alignment: .top) {
                let clock = max(bars.pillsBottom - bars.pillsHeight, 0)
                Color("Paper").frame(height: clock).offset(y: -clock)
            }
            .allowsHitTesting(!bars.isHidden)
            .accessibilityHidden(true, isEnabled: bars.isHidden)
            .overlay { ListTouches(isOn: bars.isHidden).accessibilityHidden(true) }
            // (Out here, where it's the place kept for them, wherever they've slid to.)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: {
                bars.pillsBottom = $0
                shelf.restTop = $0
            }
    }
}

extension View {
    /// For a Journal list with sticky months: they stop right under the pills, or right under the
    /// clock while the pills are away. Only the months move: the rows stay where they are.
    func stickyUnderPills() -> some View {
        // (Said outright, or a plain list keeps 22pt of its own over the first month.)
        contentMargins(.top, 0, for: .scrollContent)
            .background { StickyLift().accessibilityHidden(true) }
    }
}

/// Lifts a list's sticky headers with the pills, by the inset of the list's own scroll view.
/// SwiftUI's content margin does the same, but measures every row again each time: a stutter in
/// the middle of a scroll. (A change of safe area moves the rows as well.)
private struct StickyLift: UIViewRepresentable {
    @Environment(\.journalBars) private var bars

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.lift = bars?.lift ?? 0
    }

    final class Probe: UIView {
        var lift: CGFloat = 0 {
            didSet {
                guard lift != oldValue else { return }
                apply(animated: true)
                if lift == 0 { finishClockTap(from: oldValue) } else { finishing?.cancel() }
            }
        }
        private var finishing: Task<Void, Never>?
        private weak var list: UICollectionView?
        private var watch: NSKeyValueObservation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // The list is put in beside this view, perhaps just after it.
            DispatchQueue.main.async { [weak self] in self?.apply(animated: false) }
        }

        private func apply(animated: Bool) {
            if list?.window == nil {
                list = nearest(UICollectionView.self)
                // SwiftUI sets the inset again as it updates the list.
                watch = list?.observe(\.contentInset) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.apply(animated: false) }
                }
            }
            guard let list, list.contentInset.top != -lift else { return }
            guard animated else { return setInset(of: list) }
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) {
                self.setInset(of: list)
                list.layoutIfNeeded()
            }
        }

        /// A tap on the clock with the pills away: iOS picked where to stop while the top was theirs
        /// lower, so the page comes to rest just there. The rest of the way, once it has.
        private func finishClockTap(from old: CGFloat) {
            finishing?.cancel()
            guard let list, !list.isTracking, !list.isDecelerating else { return }
            finishing = Task { [weak list] in
                var last = CGFloat.infinity
                for _ in 0..<15 {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled, let list, !list.isTracking else { return }
                    let top = -list.adjustedContentInset.top
                    if list.contentOffset.y == last {
                        if abs(last - (top + old)) < 1 { list.setContentOffset(CGPoint(x: list.contentOffset.x, y: top), animated: true) }
                        return
                    }
                    last = list.contentOffset.y
                }
            }
        }

        /// The band moves to a new inset only with the next scroll, and there isn't one when a tap
        /// brings the pills back. So the layout is told what a scroll tells it: no row is measured again.
        private func setInset(of list: UICollectionView) {
            list.contentInset.top = -lift
            let layout = list.collectionViewLayout
            layout.invalidateLayout(with: layout.invalidationContext(forBoundsChange: list.bounds))
        }
    }
}

/// With the pills away, a month's band rests in the room kept for them, where SwiftUI gives the list
/// no touches: this hands them on, so a tap there opens the band's list and a scroll can start there.
private struct ListTouches: UIViewRepresentable {
    let isOn: Bool

    func makeUIView(context: Context) -> Relay { Relay() }
    func updateUIView(_ view: Relay, context: Context) { view.isOn = isOn }

    final class Relay: UIView {
        var isOn = false
        private weak var list: UICollectionView?

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard isOn, bounds.contains(point) else { return nil }
            if list?.window == nil { list = nearest(UICollectionView.self) }
            guard let list, list.window != nil else { return nil }
            return list.hitTest(convert(point, to: list), with: event)
        }
    }
}

/// Scrolls the view beside it to its very top each time `trigger` changes, as a tap on the clock
/// does: to where the first month's band rests, however far down (a list's own `scrollTo` goes by
/// its guesses at the rows between).
private struct TopScroller: UIViewRepresentable {
    let trigger: Int

    func makeCoordinator() -> Coordinator { Coordinator(last: trigger) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard trigger != context.coordinator.last else { return }
        context.coordinator.last = trigger
        context.coordinator.scrolling?.cancel()
        context.coordinator.scrolling = Task { [weak view] in
            await Task.yield() // the pills are on their way back, if they were away
            guard let scroll = view?.nearest(UIScrollView.self) else { return }
            await Self.scrollToTop(scroll)
        }
    }

    private static func scrollToTop(_ scroll: UIScrollView) async {
        var top: CGFloat { -(scroll.adjustedContentInset.top - scroll.contentInset.top) }
        // From far down, only the last of the way is shown going by.
        let near = top + scroll.bounds.height * 1.5
        if scroll.contentOffset.y > near {
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: near), animated: false)
            scroll.layoutIfNeeded()
        }
        // Again if it stopped short: a list that measures a new row on the way does. A finger on
        // it takes over.
        for turn in 0..<5 {
            guard !Task.isCancelled, !scroll.isTracking, scroll.contentOffset.y > top + 0.5 else { return }
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top), animated: turn < 4)
            try? await Task.sleep(for: .milliseconds(400))
        }
    }

    final class Coordinator {
        var last: Int
        var scrolling: Task<Void, Never>?
        init(last: Int) { self.last = last }
    }
}

private extension UIView {
    /// The nearest view of a kind around this one: beside it, or beside one it's in.
    func nearest<Kind: UIView>(_ kind: Kind.Type) -> Kind? {
        func inside(_ view: UIView) -> Kind? {
            if let found = view as? Kind { return found }
            for child in view.subviews {
                if let found = inside(child) { return found }
            }
            return nil
        }
        var above = superview
        while let view = above {
            if let found = inside(view) { return found }
            above = view.superview
        }
        return nil
    }
}
