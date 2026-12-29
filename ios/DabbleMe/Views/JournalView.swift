import SwiftUI

struct EntryRoute: Hashable {
    let id: Int
    /// A day without an entry that the entry's arrows had reached (YYYY-MM-DD): it opens on that
    /// day, not the entry (carried across folding and unfolding).
    var day: String? = nil
}

/// The Journal tab's views, as pills at the top, in the web's order: Entries, Photos, Songs (once
/// there's a song in the journal), Stats and Calendar.
enum JournalMode: String, CaseIterable, Identifiable {
    // The raw values name the navigation bar (and are kept in scene storage); the list's pill
    // says "Entries" (`pillLabel`), since the tab is already the Journal.
    case list = "Journal"
    case photos = "Photos"
    case playlist = "Songs"
    case stats = "Stats"
    case calendar = "Calendar"

    var id: Self { self }

    var pillLabel: String { self == .list ? "Entries" : rawValue }

    var icon: String {
        switch self {
        case .list: "slab-list"
        case .stats: "slab-chart-bar"
        case .photos: "slab-images"
        case .playlist: "slab-music"
        case .calendar: "slab-calendar"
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
    /// The pills hide while scrolling down (as do the tab bar and the + over it, where the bar
    /// doesn't shrink by itself: `newInTabBar`); `barAnchor` is where the current direction began.
    @State private var barHidden = false
    @State private var barAnchor: CGFloat = 0
    /// The furthest down since the last turn: well above it, the shrunk tab bar opens again.
    @State private var lowest: CGFloat = 0
    @State private var barChanged = Date.distantPast
    @State private var isDragging = false
    /// A finger is on (or a flick is carrying) whichever view is showing: only that moves the bars.
    @State private var barDragging = false
    @State private var handledStatsRequest = 0
    /// Taps on the Calendar pill: each turns the calendar to this month.
    @State private var calendarTaps = 0
    /// The thumb slides between the pills.
    @Namespace private var modeThumb
    /// A jump to a far month that's still being brought home (`settle`).
    @State private var jump: Task<Void, Never>?
    /// Bumped to scroll the timeline to its newest entry (after the Entries view is back on screen).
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
                // The whole screen, whatever is showing: a loading spinner on its own is only as
                // tall as itself, and the + below would ride up to sit under it (Stats).
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // The room the hidden + leaves, for the Songs player to drop into (else it
                // floats with a band of empty bar under it).
                .environment(\.journalHiddenRowHeight, barHidden && !newInTabBar ? bottomRowHeight : 0)
                // The pills hide while reading down, in every view, and come back on the way up.
                .onScrollPhaseChange { _, phase in
                    barDragging = phase == .interacting || phase == .decelerating
                    // Open by now: free to shrink on the next way down.
                    if phase == .idle || phase == .interacting { model.opensTabBar = false }
                }
                // With the content's height, so a jump from rows loading or resizing isn't taken
                // for scrolling.
                .onScrollGeometryChange(for: BarScroll.self) { BarScroll(offset: $0.contentOffset.y, height: $0.contentSize.height) } action: { old, new in
                    updateBar(for: new.offset, contentResized: abs(new.height - old.height) > 1)
                }
                // No title bar at all (as on Today): the page, under the views.
                .toolbarVisibility(.hidden, for: .navigationBar)
                // Reading down, a tab bar that can't shrink goes too.
                .toolbarVisibility(barHidden && !newInTabBar ? .hidden : .automatic, for: .tabBar)
                .safeAreaInset(edge: .top, spacing: 0) { pillsRow }
                .safeAreaInset(edge: .bottom, spacing: 0) { if !newInTabBar { bottomRow } }
                .animation(.easeInOut(duration: 0.2), value: barHidden)
                // Not shown, but it names the page (and the back step of an entry opened from it).
                .navigationTitle(mode.rawValue)
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: EntryRoute.self) {
                    EntryDetailView(entryID: $0.id, startDay: $0.day)
                        .environment(\.pushedEntry, PushedEntryLink { id, day in routing.pushedShowing(id: id, day: day) })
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
                .onChange(of: mode) { barHidden = false; barDragging = false; model.opensTabBar = false }
                .onChange(of: path.count) { barHidden = false; barDragging = false; model.opensTabBar = false }
                // The shrunk tab bar's Journal button: the pills come back too, and the page stays put.
                .onChange(of: model.currentTabTaps) {
                    guard barHidden, model.selectedTab == .journal else { return }
                    barHidden = false
                    barChanged = .now
                }
                // Asked on opening the Journal and on each change of view, so a song added since
                // brings in the Songs pill.
                .task(id: mode) {
                    guard let has = try? await model.hasSongs() else { return }
                    hasSongs = has
                }
        }
    }

    /// The views offered: Songs only once there's a song (or it's already showing, say from an
    /// entry's player).
    private var pillModes: [JournalMode] {
        JournalMode.allCases.filter { $0 != .playlist || hasSongs || mode == .playlist }
    }

    /// The Journal's views as pills at the top, as on the web, on paper that runs up behind the
    /// clock. Reading down they fold away and the paper behind the clock stays, joined to the
    /// month's band.
    private var pillsRow: some View {
        JournalPills(items: pillModes, selected: mode, namespace: modeThumb) { picked in
            if picked == .calendar {
                // This month, from another view or tapped again. (Back from an entry keeps its place.)
                model.dayPickerOpensOn = nil
                calendarTaps += 1
            }
            if picked != mode { mode = picked }
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        // Over a month's band, the band's own padding is room enough; the photos have some too.
        .padding(.bottom, mode == .list || mode == .playlist ? 2 : mode == .photos ? 6 : 10)
        .opacity(barHidden ? 0 : 1)
        .frame(height: barHidden ? 0 : nil, alignment: .bottom)
        .clipped()
        .frame(maxWidth: .infinity)
        .background { Color("Paper").ignoresSafeArea(edges: .top) }
        .allowsHitTesting(!barHidden)
        .accessibilityHidden(barHidden)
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
        .opacity(barHidden ? 0 : 1)
        .offset(y: barHidden ? 40 : 0)
        // Quick, so the row is gone with the tab bar rather than fading on after it.
        .animation(.easeOut(duration: 0.15), value: barHidden)
        .allowsHitTesting(!barHidden)
        .accessibilityHidden(barHidden)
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
                StatsView { mode = $0 }
            }
        case .photos, .playlist: mediaPage
        case .calendar: JournalCalendarView(showsToday: calendarTaps)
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
        }
    }

    private var timeline: some View {
        ScrollViewReader { proxy in
            List {
                if let error = model.timelineError {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                        Button("Try Again") { Task { await model.refresh() } }
                            .buttonStyle(.borderless)
                    }
                    .font(.footnote)
                }
                ForEach(model.months) { month in
                    monthSections(month)
                }
            }
            .listStyle(.plain)
            .listSectionSpacing(0) // a month's band starts right under the last one's entries
            .scrollIndicators(.hidden) // the timeline scrubber replaces the standard indicator
            .timelinePinsDates(headerHeight: MonthHeader.bandHeight)
            .environment(\.defaultMinListHeaderHeight, 0) // no taller than its band
            // Pull to reset: collapses expanded entries and picks up new ones.
            .refreshDots {
                withAnimation(.snappy(duration: 0.25)) { expanded = [] }
                await model.refresh()
            }
            .onChange(of: scrollToTop) {
                jump?.cancel()
                guard let month = model.months.first else { return }
                withAnimation {
                    if let first = model.monthEntries[month.key]?.first {
                        proxy.scrollTo(first.id, anchor: .top)
                    } else {
                        proxy.scrollTo(PlaceholderID(month: month.key, index: 0), anchor: .top)
                    }
                }
            }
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
                if model.months.count >= 3 {
                    // Beside the entry pane, held in from the list's edge: on iPhone Duo that
                    // edge is the fold, where a thumb is hard to grab.
                    ProgressReader(progress: scrollProgress) { progress in
                        TimelineScrubber(months: model.months, progress: progress, isScrolling: isScrolling, inset: showsPane ? TimelineScrubber.foldInset : 0, onSelect: { month in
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
                            if let day = onScreen.days.values.max().flatMap({ JournalDay($0) }) { model.dayPickerOpensOn = day }
                            model.showsDayPicker = true
                        })
                    }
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
        if let entries = model.monthEntries[month.key] {
            Section {
                ForEach(entries) { entry in
                    TimelineEntryRow(entry: entry, isExpanded: expanded.contains(entry.id), actions: actions,
                                     onExpand: { if showsPane { open(EntryRoute(id: entry.id)) } else { expand(entry) } }, onOpen: { open(EntryRoute(id: entry.id)) })
                        .entryRowMenu(entry, actions: actions) { open(EntryRoute(id: entry.id)) }
                        .timelineRowLayout()
                        .listRowBackground(openRowBackground(entry.id))
                        .onAppear { onScreen.days[entry.id] = entry.date }
                        .onDisappear { onScreen.days[entry.id] = nil }
                }
            } header: {
                MonthHeader(title: month.title, isBand: true)
                    .onAppear { model.monthAppeared(month.key) }
                    .onDisappear { model.monthDisappeared(month.key) }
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
                MonthHeader(title: month.title, isBand: true)
                    .onAppear { model.monthAppeared(month.key) }
                    .onDisappear { model.monthDisappeared(month.key) }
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
        // Rows loading (placeholders turning into entries) move the offset without anyone scrolling.
        guard !contentResized, Date.now.timeIntervalSince(barChanged) > 0.35 else { barAnchor = offset; lowest = offset; return }
        if !barDragging || offset > lowest {
            lowest = offset
        } else if newInTabBar, lowest - offset > 60 {
            model.opensTabBar = true
        }
        let wasHidden = barHidden
        defer { if barHidden != wasHidden { barChanged = .now } }
        if offset < 0 {
            barHidden = false
            barAnchor = offset
        } else if !barDragging {
            barAnchor = offset
        } else if barHidden {
            if offset > barAnchor { barAnchor = offset } else if barAnchor - offset > 60 { barHidden = false; barAnchor = offset }
        } else {
            if offset < barAnchor { barAnchor = offset } else if offset - barAnchor > 40 { barHidden = true; barAnchor = offset; model.opensTabBar = false }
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

    /// About how tall the band is, for the dates that float under it (`timelinePinsDates`).
    static let bandHeight: CGFloat = 41

    var body: some View {
        if isBand {
            text
                .padding(.horizontal, 12) // the rows' own (`timelineRowLayout`)
                .padding(.vertical, 10)
                .background(Color("Paper"))
                // In a stack of its own: a list's header is a row to a bare Divider, which then stands up.
                .overlay(alignment: .bottom) { VStack(spacing: 0) { Divider() } }
                .listRowInsets(EdgeInsets())
        } else {
            text
        }
    }

    private var text: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.tint) // olive, like Random Memory's date
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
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

/// The Journal's rows on screen, by entry id: each one's day ("2025-11-07").
private final class OnScreenRows {
    var days: [Int: String] = [:]
}

/// The Journal's views as pills in a soft grey track, as on the web, the one showing in olive on a
/// white thumb that slides between them. Always the names (Paul: never icons); where they're tight
/// (a narrow phone at a large text size, the list's column beside an entry pane) they shrink to fit. Like the tab bar, a finger can slide along them: the thumb follows it, and
/// the view under it opens when it lifts (a tap is the same slide, without the sliding).
private struct JournalPills: View {
    let items: [JournalMode]
    let selected: JournalMode
    let namespace: Namespace.ID
    let pick: (JournalMode) -> Void

    /// The pill under a finger that's down on them, shown as chosen until it lifts (and cleared
    /// on its own should the touch be cancelled).
    @GestureState private var pressed: JournalMode?
    /// Each pill's place in the row, to find the one under the finger.
    @State private var frames: [JournalMode: CGRect] = [:]
    /// (nonisolated: `onGeometryChange` reads it off the main actor.)
    private nonisolated static let space = "JournalPills"
    @Environment(\.colorScheme) private var colorScheme

    private var shown: JournalMode { pressed ?? selected }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { option in
                let isOn = option == shown
                Text(option.pillLabel)
                    .font(.subheadline.weight(isOn ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background {
                        if isOn {
                            Capsule().fill(colorScheme == .dark ? Color(white: 0.27) : .white)
                                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                                .matchedGeometryEffect(id: "thumb", in: namespace)
                        }
                    }
                    .contentShape(.capsule)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: {
                        frames[option] = $0
                    }
                    // Still a button to VoiceOver and UI tests (a test's tap is a real touch, so
                    // the slide below picks it).
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(option.pillLabel)
                    .accessibilityIdentifier("JournalMode-\(option.pillLabel)")
                    .accessibilityAddTraits(option == selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { pick(option) }
            }
        }
        .padding(4)
        .coordinateSpace(.named(Self.space))
        .contentShape(.capsule)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .updating($pressed) { drag, pressed, _ in pressed = pill(at: drag.location.x) }
                .onEnded { drag in
                    if let chosen = pill(at: drag.location.x) { pick(chosen) }
                }
        )
        .background(Color.primary.opacity(0.05), in: .capsule)
        .animation(.snappy(duration: 0.25), value: shown)
        .animation(.snappy(duration: 0.25), value: items)
        // Five names in a phone's width: any larger and they'd be cut off.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // A tick for each pill the finger crosses, as on the tab bar.
        .sensoryFeedback(.selection, trigger: shown)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Journal views")
    }

    /// The pill under `x`, or past either end the nearest one.
    private func pill(at x: CGFloat) -> JournalMode? {
        let placed = items.compactMap { item in frames[item].map { (item, $0) } }
        if let hit = placed.first(where: { $0.1.minX - 1 <= x && x <= $0.1.maxX + 1 }) { return hit.0 }
        return placed.min { abs($0.1.midX - x) < abs($1.1.midX - x) }?.0
    }
}

extension EnvironmentValues {
    /// While reading down: the height of the Journal's hidden + row, whose room at the bottom
    /// is still kept (0 while it shows).
    @Entry var journalHiddenRowHeight: CGFloat = 0
}
