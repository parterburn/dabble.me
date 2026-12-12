import SwiftUI

struct EntryRoute: Hashable {
    let id: Int
    /// A day without an entry that the entry's arrows had reached (YYYY-MM-DD): it opens on that
    /// day, not the entry (carried across folding and unfolding).
    var day: String? = nil
}

/// The Journal tab's views. The title bar's segments are Entries, Media and Stats
/// (`JournalSegment`); Photos and Songs share Media, picked between under the bar.
enum JournalMode: String, CaseIterable, Identifiable {
    // The raw values name the title bar (and are kept in scene storage); the list's segment
    // says "Entries" (`JournalSegment`), since the tab is already the Journal.
    case list = "Journal"
    case photos = "Photos"
    case playlist = "Songs"
    case stats = "Stats"

    var id: Self { self }

    /// The title bar's segment it's under.
    var segment: JournalSegment {
        switch self {
        case .list: .list
        case .photos, .playlist: .media
        case .stats: .stats
        }
    }

    var icon: String {
        switch self {
        case .list: "slab-list"
        case .stats: "slab-chart-bar"
        case .photos: "slab-images"
        case .playlist: "slab-music"
        }
    }
}

/// The Journal's segments in its title bar, in order: Stats is the one looked at least, so
/// it's last. Songs are rare, so they share Media with Photos rather than take a segment.
enum JournalSegment: String, CaseIterable, Identifiable {
    case list = "Entries"
    case media = "Media"
    case stats = "Stats"

    var id: Self { self }

    var icon: String {
        switch self {
        case .list: "slab-list"
        case .media: "slab-images"
        case .stats: "slab-chart-bar"
        }
    }
}

struct JournalView: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("journal.mode") private var mode = JournalMode.list
    /// Which of Media's two (Photos or Songs) it opens on: the one last looked at.
    @SceneStorage("journal.media") private var lastMedia = JournalMode.photos
    /// Any entry has a song: only then does Media offer Photos and Songs (asked on opening Media).
    @State private var hasSongs = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var path = NavigationPath()
    /// On a wide screen, the entry open beside the timeline (see `EntryPaneLayout`).
    @State private var routing = EntryPaneRouting()
    @State private var expanded: Set<Int> = []
    /// The title bar hides while scrolling down; `barAnchor` is where the current direction began.
    @State private var barHidden = false
    @State private var barAnchor: CGFloat = 0
    @State private var barChanged = Date.distantPast
    @State private var isDragging = false
    @State private var handledStatsRequest = 0
    /// The olive thumbs slide between the segments of the Journal's views, and of Media's.
    @Namespace private var modeThumb
    @Namespace private var mediaThumb
    /// The "me" mark was held (for Jump to a Day): the tap that ends the hold isn't one.
    @State private var heldMark = false
    /// A jump to a far month that's still being brought home (`settle`).
    @State private var jump: Task<Void, Never>?
    /// Bumped to scroll the timeline to its newest entry (after the Entries view is back on screen).
    @State private var scrollToTop = 0
    /// Tapping the timeline scrubber: a calendar of written days, and the day picked from it.
    @State private var actions = EntryActions()
    @State private var composing = false
    @State private var showingProInfo = false
    @State private var scrollProgress: CGFloat = 0
    @State private var isScrolling = false
    /// The entries on screen now (their days), for Jump to a Day from the scrubber to open on
    /// the day being read. A plain box, not observed: rows coming and going don't redraw the list.
    @State private var onScreen = OnScreenRows()

    /// Entries open beside the list: a wide screen, and a view that opens entries (Stats doesn't).
    private var showsPane: Bool { sizeClass == .regular && mode != .stats }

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
                // Not shown (the views' control stands in its place), but it names the bar.
                .navigationTitle(mode.rawValue)
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: EntryRoute.self) {
                    EntryDetailView(entryID: $0.id, startDay: $0.day)
                        .environment(\.pushedEntry, PushedEntryLink { id, day in routing.pushedShowing(id: id, day: day) })
                }
                .toolbar {
                    // The "me" mark, always in view.
                    if #available(iOS 26.0, *) {
                        ToolbarItem(placement: .topBarLeading) { brandMark }
                            .sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .topBarLeading) { brandMark }
                    }
                    // In place of a title, the Journal's views side by side, so they're seen
                    // without opening anything.
                    if #available(iOS 26.0, *) {
                        ToolbarItem(placement: .principal) { modePicker }
                            .sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .principal) { modePicker }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { startWriting() } label: { Label("New Entry", icon: "slab-plus") }
                    }
                }
                // Once written, the new entry opens in full under the closing composer.
                .sheet(isPresented: $composing) { ComposeView(mode: .new) { open(EntryRoute(id: $0.id)) } }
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
                .onChange(of: model.journalTopRequest) {
                    path = NavigationPath()
                    mode = .list
                    Task {
                        try? await Task.sleep(for: .milliseconds(80))
                        scrollToTop += 1
                    }
                }
                .sheet(isPresented: $showingProInfo) { ProInfoView(feature: .writing) }
                .onChange(of: mode, initial: true) { _, now in
                    if now.segment == .media { lastMedia = now }
                }
                // Asked each time Media opens, so a song added since shows Songs.
                .task(id: mode.segment == .media) {
                    guard mode.segment == .media, let has = try? await model.hasSongs() else { return }
                    hasSongs = has
                }
        }
    }

    /// The Journal's views as segments in the title bar: the one showing on an olive thumb.
    /// At large text sizes on a narrow screen the names don't fit, so the segments show their
    /// icons instead (each still named for VoiceOver).
    private var modePicker: some View {
        SegmentPicker(items: JournalSegment.allCases, selected: mode.segment, namespace: modeThumb,
                      label: { $0.rawValue }, icon: { $0.icon }, identifier: { "JournalMode-\($0.rawValue)" },
                      accessibilityName: "Journal views") { picked in
            let next: JournalMode = switch picked {
            case .list: .list
            case .media: mode.segment == .media ? mode : lastMedia
            case .stats: .stats
            }
            if next != mode { mode = next }
        }
    }

    /// Photos or Songs, under the bar in Media: offered once there's a song in the journal
    /// (or Songs is already showing, say from an entry's player).
    @ViewBuilder
    private var mediaPicker: some View {
        if hasSongs || mode == .playlist {
            SegmentPicker(items: [JournalMode.photos, .playlist], selected: mode, namespace: mediaThumb,
                          label: { $0.rawValue }, icon: { $0.icon }, identifier: { "MediaKind-\($0.rawValue)" },
                          accessibilityName: "Media", compact: true) { picked in
                if picked != mode { mode = picked }
            }
            // Close under the title bar's segments (the bar's own bottom margin is most of the
            // gap), on the bar's material so the two read as one.
            .padding(.top, -6)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }

    /// Media: the switch, fixed under the title bar, and Photos or Songs filling the rest. (Not
    /// an inset of the page: while it loads, a page is only a spinner, and the switch would sit
    /// on it in the middle of the screen.) One view for both, so the switch's thumb slides.
    private var mediaPage: some View {
        VStack(spacing: 0) {
            mediaPicker
            Group {
                if mode == .playlist {
                    PlaylistView { open($0) }
                } else {
                    PhotoGridView { open($0) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.months) { month in
                    monthSections(month)
                }
            }
            .listStyle(.plain)
            .scrollIndicators(.hidden) // the timeline scrubber replaces the standard indicator
            .timelinePinsDates()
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
            // A finger on the list takes over from a jump that's still settling.
            .onChange(of: isDragging) { _, dragging in if dragging { jump?.cancel() } }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                let scrollable = geometry.contentSize.height - geometry.containerSize.height
                return scrollable > 0 ? min(max((geometry.contentOffset.y + geometry.contentInsets.top) / scrollable, 0), 1) : 0
            } action: { _, progress in
                scrollProgress = progress
            }
            .onScrollPhaseChange { _, phase in
                isScrolling = phase.isScrolling
                isDragging = phase == .interacting || phase == .decelerating
            }
            .overlay(alignment: .trailing) {
                if model.months.count >= 3 {
                    // Beside the entry pane, held in from the list's edge: on iPhone Duo that
                    // edge is the fold, where a thumb is hard to grab.
                    TimelineScrubber(months: model.months, progress: scrollProgress, isScrolling: isScrolling, inset: showsPane ? TimelineScrubber.foldInset : 0, onSelect: { month in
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
            // Only the month header stays while reading down; the title bar comes back on the
            // way up (or at the top).
            // The content offset alone: the bar showing or hiding changes the top inset, which
            // mustn't read as scrolling (that would flip it back and forth). With the content's
            // height, so a jump from rows loading or resizing isn't taken for scrolling either.
            .onScrollGeometryChange(for: BarScroll.self) { BarScroll(offset: $0.contentOffset.y, height: $0.contentSize.height) } action: { old, new in
                updateBar(for: new.offset, contentResized: abs(new.height - old.height) > 1)
            }
            .toolbarVisibility(barHidden ? .hidden : .visible, for: .navigationBar)
            .animation(.easeInOut(duration: 0.2), value: barHidden)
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
                MonthHeader(title: month.title)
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
                MonthHeader(title: month.title)
                    .onAppear { model.monthAppeared(month.key) }
                    .onDisappear { model.monthDisappeared(month.key) }
            }
        }
    }

    /// Hides the bar after ~40pt of scrolling down and shows it after ~60pt up, only while the
    /// person is scrolling, and not again for a moment after it changes.
    private struct BarScroll: Equatable {
        let offset: CGFloat
        let height: CGFloat
    }

    private func updateBar(for offset: CGFloat, contentResized: Bool = false) {
        // Rows loading (placeholders turning into entries) move the offset without anyone scrolling.
        guard !contentResized, Date.now.timeIntervalSince(barChanged) > 0.35 else { barAnchor = offset; return }
        let wasHidden = barHidden
        defer { if barHidden != wasHidden { barChanged = .now } }
        if offset < 0 {
            barHidden = false
            barAnchor = offset
        } else if !isDragging {
            barAnchor = offset
        } else if barHidden {
            if offset > barAnchor { barAnchor = offset } else if barAnchor - offset > 60 { barHidden = false; barAnchor = offset }
        } else {
            if offset < barAnchor { barAnchor = offset } else if offset - barAnchor > 40 { barHidden = true; barAnchor = offset }
        }
    }

    /// The row of the entry open in the pane, tinted so it's clear which one that is.
    private func openRowBackground(_ id: Int) -> Color? {
        showsPane && routing.openID == id ? Color.accentColor.opacity(0.1) : nil
    }

    private func expand(_ entry: EntrySummary) {
        withAnimation(.snappy(duration: 0.25)) { _ = expanded.insert(entry.id) }
    }

    private var brandMark: some View {
        // A tap is the way back to the list from Stats, Photos or the Playlist, and on the list
        // it's back to the top; held, it's Jump to a Day's calendar.
        Button {
            // Not the tap that ends a hold.
            if heldMark { heldMark = false } else if mode != .list { mode = .list } else { scrollToTop += 1 }
        } label: {
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: 44, height: 44) // the size of the + button opposite
                .clipShape(.circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            heldMark = true
            HoldHaptic.play()
            model.showsDayPicker = true
        })
        .onChange(of: model.showsDayPicker) { _, open in if !open { heldMark = false } }
        .accessibilityIdentifier("JournalBrandMark")
        .accessibilityLabel("Dabble Me")
        .accessibilityHint(mode == .list ? "Scrolls to the top. Touch and hold to jump to a day." : "Shows your journal as a list")
        .accessibilityAction(named: "Jump to a Day") { model.showsDayPicker = true }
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

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.tint) // olive, like Random Memory's date
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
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

/// A row of equal segments on a sliding thumb: the Journal's views in its title bar (olive),
/// and Media's Photos and Songs under it (`compact`: smaller, with a gray thumb, so it reads as
/// second to the bar's). (The app's own control, not a system segmented picker: that can't
/// show the one that's on in olive.)
private struct SegmentPicker<Item: Hashable & Identifiable>: View {
    let items: [Item]
    let selected: Item
    let namespace: Namespace.ID
    let label: (Item) -> String
    let icon: (Item) -> String
    let identifier: (Item) -> String
    let accessibilityName: String
    /// Smaller and gray, for the row under the bar.
    var compact = false
    let pick: (Item) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Names fit up to xLarge on the narrowest phones; past that, icons. A wide window (iPad,
    /// Mac, iPhone Duo open) has room for the names at any size.
    private var iconsOnly: Bool { sizeClass == .compact && typeSize > .xLarge }

    var body: some View {
        EqualWidthHStack {
            ForEach(items) { option in
                let isOn = option == selected
                Button { pick(option) } label: {
                    Group {
                        if iconsOnly {
                            appIcon(isOn ? icon(option) + "-full" : icon(option))
                                .resizable()
                                .scaledToFit()
                                .frame(width: compact ? 16 : 18, height: compact ? 16 : 18)
                        } else {
                            Text(label(option))
                                .font((compact ? Font.caption : .footnote).weight(isOn ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    .foregroundStyle(isOn && !compact ? AnyShapeStyle(Color("OnAccent")) : AnyShapeStyle(.primary))
                    .padding(.horizontal, compact ? 12 : 14)
                    .frame(maxWidth: .infinity, minHeight: compact ? 24 : 30)
                    .background {
                        if isOn {
                            Capsule().fill(compact ? AnyShapeStyle(Color.primary.opacity(0.16)) : AnyShapeStyle(.tint))
                                .matchedGeometryEffect(id: "thumb", in: namespace)
                        }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label(option))
                .accessibilityIdentifier(identifier(option))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(compact ? 0.06 : 0.07)))
        // Tall enough to hit easily (the frame, not the drawn capsule).
        .frame(minHeight: compact ? 32 : 44)
        .contentShape(.rect)
        .animation(.snappy(duration: 0.25), value: selected)
        .sensoryFeedback(.selection, trigger: selected)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityName)
    }
}

/// Lays segments side by side, each as wide as the widest one wants, so the thumb is the same
/// size on every segment. Narrower than that on offer, they share the width equally.
private struct EqualWidthHStack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = segmentWidth(proposal: proposal, subviews: subviews)
        let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height }.max() ?? 0
        return CGSize(width: width * CGFloat(subviews.count), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let width = bounds.width / CGFloat(subviews.count)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + width * CGFloat(index), y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }

    private func segmentWidth(proposal: ProposedViewSize, subviews: Subviews) -> CGFloat {
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        guard let offered = proposal.width, offered.isFinite else { return widest }
        return min(widest, offered / CGFloat(subviews.count))
    }
}
