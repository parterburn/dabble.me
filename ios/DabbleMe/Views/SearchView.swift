import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    /// The last "focus the search field" request handled (tapping Search again, or a quick action).
    @State private var handledFocusRequest = 0
    /// What the results on screen are for (empty before a search).
    @State private var submitted = SearchFilters()
    /// The Date chip's range: picked, or read out of a question (`dateFromQuestion`). Applies to
    /// every search until it's cleared; a question's own date goes with the next search.
    @State private var dateRange: SearchDateRange?
    @State private var dateFromQuestion = false
    @State private var showsDatePicker = false
    /// Apple Intelligence is reading a question into filters.
    @State private var isReading = false
    /// Bumped by each new search, so an older one's results don't land over it.
    @State private var generation = 0
    @State private var results: [EntrySummary] = []
    @State private var nextPage: Int?
    @State private var totalCount = 0
    @State private var isSearching = false
    @State private var error: String?
    /// Every hashtag in the journal, the one used last first.
    @State private var hashtags: [HashtagCount] = []
    @State private var isSearchActive = false
    @FocusState private var isSearchFocused: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorScheme) private var colorScheme
    @State private var path = NavigationPath()
    /// On a wide screen, the result open beside the list (see `EntryPaneLayout`).
    @State private var routing = EntryPaneRouting()
    @State private var expanded: Set<Int> = []
    @State private var actions = EntryActions()
    /// For the timeline scrubber over the results (as on the Journal).
    @State private var scrollProgress: CGFloat = 0
    @State private var isScrolling = false
    /// Where the filter bar ends, down from the top of the screen: the results start there at rest.
    @State private var barBottom: CGFloat = 0
    /// What iOS keeps clear above the page (the clock, on most iPhones).
    @State private var topInset: CGFloat?
    /// The whole screen's height, whatever the keyboard covers.
    @State private var screenHeight: CGFloat = 0
    /// How far the page before a search is scrolled.
    @State private var startScroll = StartScroll()
    /// On iPhone, a search asked for elsewhere (a #hashtag in an entry) is about to run.
    @State private var isOpening = false
    /// The most room the page before a search needs over the keyboard, for the tags to be in view:
    /// the field, the dates, how to search, and the first tags. (As much as text grows, it grows.)
    @ScaledMetric(relativeTo: .body) private var startRoom: CGFloat = 305
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isComingFromElsewhere: Bool { hasOwnField && (isOpening || model.searchRequest != nil) }

    /// Before a search: the hashtags and tips, with the iPhone's field lower, over them.
    private var isAtStart: Bool { submitted.isEmpty && !isReading && !isComingFromElsewhere }

    /// How far below the top the iPhone's field rests before a search, a little nearer the thumb: less on a
    /// small iPhone or with large text, and none where the keyboard would cover the tags. (With its
    /// suggestions it's 2/5 of the screen or a little under, and about 305 points on the short
    /// ones: an iPhone SE, or a closed iPhone Duo.) Worked out ahead, so the field doesn't move as the keyboard or the tags come.
    private var startDrop: CGFloat {
        guard hasOwnField, screenHeight > 0 else { return 0 }
        let keyboard = max(screenHeight * 0.4, 305)
        let above = topInset.map { $0 == 0 ? 16 : $0 } ?? 0 // the clock, or the field's own margin
        let spare = screenHeight - keyboard - above - startRoom
        return max(0, min(screenHeight * 0.07, spare)).rounded()
    }

    /// Results open beside the list: a wide screen, once there's something to open (not over
    /// the hashtags and tips before a search).
    private var showsPane: Bool {
        sizeClass == .regular && model.me?.canSearch != false && (!submitted.isEmpty || routing.paneEntry != nil)
    }

    /// Paper, before a search and during one (black in the dark, where the cards are the lighter of
    /// the two). Only the results' own rows are white, under each month's band of paper.
    private var pageColor: Color {
        colorScheme == .dark ? Color(.systemBackground) : Color("Paper")
    }

    var body: some View {
        EntryPaneLayout(showsPane: showsPane, routing: $routing, listBarSharesTabRow: true) {
            // Beside the pane, rows are shorter with a small photo: the entry is open on the right.
            stack.environment(\.compactTimelineRows, showsPane)
        }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
            // (The keyboard is part of what iOS keeps clear, so the sum stays the same with it up.)
            .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom } action: { screenHeight = $0 }
            .animation(.snappy(duration: 0.25), value: showsPane)
            .onChange(of: path.count) { _, count in routing.pathChanged(count: count) }
            .onChange(of: model.deletedEntryID) { _, id in routing.entryDeleted(id) }
            // Opened or closed (iPhone Duo), or an iPad's window resized: the open result moves
            // between the pane and the stack.
            .onChange(of: sizeClass) { routing.widthChanged(wide: sizeClass == .regular, path: &path) }
    }

    /// Opens a result: beside the list on a wide screen, over it otherwise.
    private func open(_ route: EntryRoute) {
        routing.open(route, wide: showsPane, path: &path)
    }

    /// On iPhone the search field is the app's own (`SearchField`), at the top of the page: the
    /// system's hangs under a navigation bar, which has nothing in it here and is only an empty
    /// band over the field until a search is typed. On iPad that bar holds the tabs (or a window's
    /// controls), so there it's the system's.
    private var hasOwnField: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private var stack: some View {
        NavigationStack(path: $path) {
            Group {
                if model.me?.canSearch == false {
                    ProInfoView(feature: .search, showsDoneButton: false)
                } else {
                    // In a stack, so the field over it is one field throughout: hung on the pages
                    // themselves, it's made anew (and loses the keyboard) as one gives way to another.
                    ZStack { resultsList }
                        // The whole page, even around just a spinner, so the bar stays at the top.
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // Swiping down (or scrolling the results) hides the keyboard, even on the
                        // screens that don't scroll (no results yet, nothing found).
                        .scrollDismissesKeyboard(.immediately)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            if hasOwnField {
                                // A search from elsewhere opens with the field already at the top.
                                topBar.modifier(StartDrop(drop: startDrop, isAtStart: isAtStart, scroll: startScroll, color: pageColor,
                                                          animates: !reduceMotion && !isComingFromElsewhere))
                            } else {
                                topBar
                            }
                        }
                        // The next page before a search is a new one, at its top.
                        .onChange(of: isAtStart) { _, atStart in
                            if !atStart { startScroll.offset = 0 }
                        }
                        .background(pageColor.ignoresSafeArea())
                        .contentShape(.rect)
                        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
                            if value.translation.height > 40 { isSearchFocused = false }
                        })
                        .modifier(SystemSearchField(isOn: !hasOwnField, text: $query, isPresented: $isSearchActive, isFocused: $isSearchFocused))
                        // Like Today, the Journal and Settings: no empty bar above the page.
                        .toolbarVisibility(hasOwnField ? .hidden : .automatic, for: .navigationBar)
                        // With results showing, search is already "active", so focus the field itself.
                        // Also on first appearing: a quick action can ask before Search exists.
                        .onChange(of: model.searchFocusRequest, initial: true) { _, request in
                            guard request > handledFocusRequest else { return }
                            handledFocusRequest = request
                            if hasOwnField {
                                // Tapped with a result open, the tab goes back to the results, no more.
                                if path.isEmpty { isSearchFocused = true }
                            } else {
                                isSearchActive = true
                                isSearchFocused = true
                            }
                        }
                        // The keyboard put away with nothing typed: search is over, and the bar
                        // goes back to how it rests (not left open with its X beside it).
                        .onChange(of: isSearchFocused) { _, focused in
                            if !focused, query.isEmpty, isSearchActive { isSearchActive = false }
                        }
                        .onSubmit(of: .search) { Task { await search(reset: true) } }
                        .onChange(of: query) { _, newValue in
                            if newValue.isEmpty { clear() }
                        }
                        .onChange(of: model.searchRequest, initial: true) { _, request in
                            guard let request else { return }
                            isOpening = true
                            model.searchRequest = nil
                            path = NavigationPath() // e.g. a #hashtag tapped in an entry opened from these results
                            query = request
                            Task {
                                await search(reset: true)
                                isOpening = false
                            }
                        }
                }
            }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title) // the tab says where you are
            .navigationDestination(for: EntryRoute.self) {
                    EntryDetailView(entryID: $0.id, startDay: $0.day)
                        .environment(\.pushedEntry, PushedEntryLink { id, day in routing.pushedShowing(id: id, day: day) })
                        .reachesPane(showsPane)
                }
            .entryActionSheets(actions) { open(EntryRoute(id: $0)) }
            .sheet(isPresented: $showsDatePicker) {
                SearchDateSheet(selection: dateRange, years: journalYears, today: JournalDay(localDate: .now)) { range in
                    showsDatePicker = false
                    Task { await setDates(range) }
                }
            }
            .reachesPane(showsPane)
        }
    }

    /// What stays at the top while the results scroll.
    private var topBar: some View {
        VStack(spacing: 0) {
            if hasOwnField {
                SearchField(text: $query, isFocused: $isSearchFocused) { Task { await search(reset: true) } }
                    // Any larger, and its buttons leave no room for the words.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .padding(.horizontal, 16)
                    // On iPhone Duo the clock is at the side: with nothing over the page, the field
                    // takes a margin of its own.
                    .padding(topInset == 0 ? .top : [])
                    .padding(.bottom, 10)
            }
            filterBar
        }
        .background(pageColor, ignoresSafeAreaEdges: [.top, .horizontal])
    }

    /// Under the search field: the Date chip, and the words a question was read as (each one
    /// removable), so a wrong reading is plain to see and quick to fix. How many entries matched
    /// sits at the right of the Date chip, or on its own line under word chips, or where the dates
    /// need the width (a long range, large text).
    private var filterBar: some View {
        Group {
            if submitted.terms.isEmpty || isReading {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        filterChips.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        matchCount
                    }
                    .padding(.horizontal, 16)
                    chipsOverCount
                }
            } else {
                chipsOverCount
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { barBottom = $0 }
        .animation(.snappy(duration: 0.2), value: submitted)
        .animation(.snappy(duration: 0.2), value: isReading)
    }

    private var chipsOverCount: some View {
        VStack(alignment: .leading, spacing: 0) {
            scrollingFilterChips
            matchCount
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
        }
    }

    @ViewBuilder
    private var matchCount: some View {
        if !results.isEmpty, !isReading {
            Text(totalCount == 1 ? "1 entry" : "\(totalCount.formatted()) entries")
                .font(.subheadline)
                .monospacedDigit()
                .listNote()
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel(totalCount == 1 ? "1 matching entry" : "\(totalCount.formatted()) matching entries")
        }
    }

    private var scrollingFilterChips: some View {
        ScrollView(.horizontal) { filterChips.padding(.horizontal, 16) }
            .scrollIndicators(.hidden)
            // Not the tab bar's room (`tabBarClearance`), which every scroll view in the tab inherits.
            .contentMargins(.bottom, 0, for: .scrollContent)
    }

    private var filterChips: some View {
        HStack(spacing: 8) {
            // Always first, so it stays put while a search is read and run.
            SearchFilterChip(label: dateRange?.label ?? "Any Date", icon: "slab-calendar", isOn: dateRange != nil,
                             onTap: { showsDatePicker = true },
                             onRemove: dateRange == nil ? nil : { Task { await setDates(nil) } })
                .accessibilityHint("Picks the dates to search")
            if !isReading {
                if submitted.readFromQuestion {
                    appIcon("slab-sparkles")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 15, height: 15)
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Read by Apple Intelligence")
                }
                ForEach(submitted.terms) { term in
                    SearchFilterChip(label: term.label, detail: term.alternatives.isEmpty ? nil : "+\(term.alternatives.count)",
                                     isOn: true, onTap: nil, onRemove: { Task { await remove(term) } })
                        .accessibilityValue(term.alternatives.isEmpty ? "" : "or " + term.alternatives.joined(separator: ", "))
                }
            }
        }
        .padding(.vertical, 6)
    }

    /// Years with entries, newest first, for the date picker's year list.
    private var journalYears: [Int] {
        let years = Set(model.months.map(\.year))
        guard !years.isEmpty else {
            let thisYear = Calendar.current.component(.year, from: .now)
            return Array((thisYear - 9...thisYear).reversed())
        }
        return years.sorted(by: >)
    }

    @ViewBuilder
    private var resultsList: some View {
        if isAtStart {
            // Before a search: how to search, your hashtags, a way to a day, and where to ask more.
            // (No pull to refresh here: the hashtags reload each time Search comes up.)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Search for a word, a #hashtag, an \"exact phrase\", or either of two words with hiking OR camping.")
                        .font(.footnote.leading(.tight)) // a list footer's line spacing, as in Settings
                        .listNote()
                    if !hashtags.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Your tags")
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            HashtagCloud(hashtags: hashtags) { tag in
                                query = "#\(tag)"
                                Task { await search(reset: true) }
                            }
                        }
                    }
                    VStack(spacing: 12) {
                        Button {
                            model.showsDayPicker = true
                        } label: {
                            SearchRow(icon: "slab-calendar", title: "Jump to a Day")
                        }
                        .accessibilityLabel("Jump to a Day")
                        .accessibilityHint("Opens a calendar of the days you wrote")
                        // The MCP connector: unfolds to the Claude and ChatGPT plugins and how to add it elsewhere.
                        if let connectors = model.me?.aiConnectors {
                            ChatWithJournalCard(connectors: connectors)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding()
                .padding(.top, startDrop)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            // Only as far as the field goes with it.
            .onScrollGeometryChange(for: CGFloat.self) { [startDrop] in
                min($0.contentOffset.y + $0.contentInsets.top, startDrop)
            } action: { _, new in startScroll.offset = new }
            .onAppear { Task { await loadHashtags() } }
        } else if isReading || (isSearching && results.isEmpty) || (isComingFromElsewhere && submitted.isEmpty) {
            VStack(spacing: 12) {
                ProgressView()
                Text(isReading ? "Reading your search…" : "Searching…")
                    .font(.subheadline)
                    .listNote()
            }
            .accessibilityElement(children: .combine)
        } else if let error, results.isEmpty {
            ContentUnavailableView {
                Label("Search failed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Try Again") { Task { await run(submitted, page: 1) } }
            }
        } else if results.isEmpty {
            ContentUnavailableView.search(text: submitted.summary)
        } else {
            // Each month's results sit under a sticky "Month YYYY" (pinned just under the search
            // field), like the Journal.
            ScrollViewReader { proxy in
            List {
                ForEach(resultMonths, id: \.key) { month in
                    Section {
                        ForEach(month.entries) { entry in
                            TimelineEntryRow(entry: entry, isExpanded: expanded.contains(entry.id), actions: actions,
                                             onExpand: {
                                                 // Beside the pane, a tap reads the whole entry there rather than unfolding it here.
                                                 if showsPane { open(EntryRoute(id: entry.id)) } else { withAnimation(.snappy(duration: 0.25)) { _ = expanded.insert(entry.id) } }
                                             },
                                             onOpen: { open(EntryRoute(id: entry.id)) })
                            .entryRowMenu(entry, actions: actions) { open(EntryRoute(id: entry.id)) }
                            .timelineRowLayout()
                            .listRowBackground(openRowBackground(entry.id))
                            .task {
                                if entry.id == results.last?.id { await search(reset: false) }
                            }
                        }
                    } header: {
                        MonthHeader(title: month.title, isBand: true)
                    }
                }
                if nextPage != nil {
                    NextPageRow(failed: error != nil && !isSearching) { Task { await search(reset: false) } }
                        .listRowSeparator(.hidden)
                }
            }
            .contentMargins(.top, 0, for: .scrollContent)
            .listStyle(.plain)
            .listSectionSpacing(0) // a month's band starts right under the last one's entries
            .timelinePinsDates(headerHeight: MonthHeader.bandHeight)
            .environment(\.defaultMinListHeaderHeight, 0) // no taller than its background
            .modifier(PulledGap(color: pageColor, restTop: barBottom))
            // Pull to reset: collapses expanded results and runs the search again.
            .refreshDots {
                withAnimation(.snappy(duration: 0.25)) { expanded = [] }
                await run(submitted, page: 1, keepingResults: true)
            }
            // The Journal's timeline scrubber, over the months the results (loaded so far) fall
            // in: drag to a month, or tap it for the calendar.
            .scrollIndicators(scrubberMonths.count >= 3 ? .hidden : .automatic)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                let scrollable = geometry.contentSize.height - geometry.containerSize.height
                return scrollable > 0 ? min(max((geometry.contentOffset.y + geometry.contentInsets.top) / scrollable, 0), 1) : 0
            } action: { _, progress in
                scrollProgress = progress
            }
            .onScrollPhaseChange { _, phase in isScrolling = phase.isScrolling }
            .overlay(alignment: .trailing) {
                if scrubberMonths.count >= 3 {
                    // Held in from the list's edge beside the pane: on iPhone Duo that's the fold.
                    TimelineScrubber(months: scrubberMonths, progress: scrollProgress, isScrolling: isScrolling,
                                     inset: showsPane ? TimelineScrubber.foldInset : 0, onSelect: { month in
                        if let first = resultMonths.first(where: { $0.key == month.key })?.entries.first {
                            proxy.scrollTo(first.id, anchor: .top)
                        }
                    }, onTap: {
                        model.showsDayPicker = true
                    })
                }
            }
            }
        }
    }

    /// The result open in the pane, tinted so it's clear which one that is.
    private func openRowBackground(_ id: Int) -> Color? {
        showsPane && routing.openID == id ? Color.accentColor.opacity(0.1) : nil
    }

    /// Results in their order (newest first), grouped by month for the sticky headers.
    private var resultMonths: [(key: String, title: String, entries: [EntrySummary])] {
        var months: [(key: String, title: String, entries: [EntrySummary])] = []
        for entry in results {
            let key = entry.day?.monthKey ?? String(entry.date.prefix(7))
            if months.last?.key == key {
                months[months.count - 1].entries.append(entry)
            } else {
                months.append((key, entry.day?.monthTitle ?? key, [entry]))
            }
        }
        return months
    }

    /// The results' months with how many results each has, for the scrubber.
    private var scrubberMonths: [MonthCount] {
        resultMonths.compactMap { month in
            let parts = month.key.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 2 else { return nil }
            return MonthCount(year: parts[0], month: parts[1], count: month.entries.count)
        }
    }

    private func loadHashtags() async {
        if let tags = try? await model.lastUsedHashtags() { hashtags = tags }
    }

    private func clear() {
        // Whatever's still loading or being read is for a search that's gone.
        generation += 1
        isSearching = false
        isReading = false
        isOpening = false
        submitted = SearchFilters()
        results = []
        nextPage = nil
        totalCount = 0
        error = nil
        if dateFromQuestion {
            dateRange = nil
            dateFromQuestion = false
        }
    }

    /// `reset`: a new search from what's typed (and the Date chip); otherwise the next page.
    /// `keepingResults`: a pull to reset keeps the list up (and its pull running) until the new results come.
    private func search(reset: Bool, keepingResults: Bool = false) async {
        guard !isSearching, !isReading else { return }
        if reset {
            guard let filters = await filtersForQuery() else { return }
            guard !filters.isEmpty else { return clear() }
            await run(filters, page: 1, keepingResults: keepingResults)
        } else if let next = nextPage, !submitted.isEmpty {
            await run(submitted, page: next)
        }
    }

    /// What to search for: a question read by Apple Intelligence into words and dates, where it
    /// can; otherwise the text as typed (the usual syntax) within the Date chip's range.
    /// Nil when the field was cleared, or dates picked, while the question was being read: that
    /// newer action stands.
    private func filtersForQuery() async -> SearchFilters? {
        let text = query.trimmingCharacters(in: .whitespaces)
        #if DEBUG
        // Screenshots: -DabbleDebugReadingSearch YES holds the search as it looks while a question is
        // read, then reads each word as a chip (GitHub's simulators have no Apple Intelligence).
        if UserDefaults.standard.bool(forKey: "DabbleDebugReadingSearch") {
            isReading = true
            try? await Task.sleep(for: .seconds(10))
            isReading = false
            return SearchFilters(terms: text.split(separator: " ").map { SearchTerm(word: String($0)) },
                                 dates: dateRange, readFromQuestion: true)
        }
        #endif
        if SearchQuestion.looksLikeQuestion(text), JournalIntelligence.isEnabled(for: model.me) {
            let started = generation
            isReading = true
            // Only tags in use lately: a word that's one of these finds just the entries tagged with it.
            let read = try? await SearchQuestion.read(text, hashtags: hashtags.prefix(40).map(\.tag), today: JournalDay(localDate: .now))
            guard started == generation else { return nil } // (what replaced it has set `isReading`)
            isReading = false
            if var read, !read.terms.isEmpty || read.dates != nil {
                if let dates = read.dates {
                    dateRange = dates
                    dateFromQuestion = true
                } else {
                    dropQuestionDate()
                    read.dates = dateRange
                }
                return read
            }
        }
        dropQuestionDate()
        return SearchFilters(text: text, dates: dateRange)
    }

    /// The last question's dates don't carry over to a new search; dates picked by hand do.
    private func dropQuestionDate() {
        guard dateFromQuestion else { return }
        dateRange = nil
        dateFromQuestion = false
    }

    /// A date range picked (or cleared) on the chip: the search on screen runs again with it,
    /// or, before a search, it searches what's typed (or just those dates).
    private func setDates(_ range: SearchDateRange?) async {
        generation += 1 // a question still being read gives way to this
        isReading = false
        dateRange = range
        dateFromQuestion = false
        if submitted.isEmpty {
            guard range != nil else { return }
            let text = query.trimmingCharacters(in: .whitespaces)
            // Typed but not searched yet: the typed words, read the usual way (no model), in those dates.
            await run(SearchFilters(text: text, dates: range), page: 1)
        } else {
            var filters = submitted
            filters.dates = range
            if filters.isEmpty { clear() } else { await run(filters, page: 1) }
        }
    }

    /// A word chip's ✕: the search runs again without it.
    private func remove(_ term: SearchTerm) async {
        var filters = submitted
        filters.terms.removeAll { $0.id == term.id }
        if filters.isEmpty { clear() } else { await run(filters, page: 1) }
    }

    private func run(_ filters: SearchFilters, page: Int, keepingResults: Bool = false) async {
        if page == 1 {
            generation += 1
            isReading = false
            submitted = filters
            if !keepingResults { results = [] }
        }
        let current = generation
        isSearching = true
        defer { if current == generation { isSearching = false } }
        do {
            let result = try await model.search(filters, page: page)
            guard current == generation else { return } // a newer search started meanwhile
            results = page == 1 ? result.entries : results + result.entries
            nextPage = result.nextPage
            totalCount = result.totalCount
            error = nil
        } catch is CancellationError {
        } catch {
            guard current == generation else { return }
            self.error = error.localizedDescription
        }
    }
}

/// iOS's own search field, in the navigation bar: always visible at the top, not tucked away when
/// the results scroll.
private struct SystemSearchField: ViewModifier {
    let isOn: Bool
    @Binding var text: String
    @Binding var isPresented: Bool
    let isFocused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        if isOn {
            content
                .searchable(text: $text, isPresented: $isPresented,
                            placement: .navigationBarDrawer(displayMode: .always), prompt: SearchField.prompt)
                .searchFocused(isFocused)
        } else {
            content
        }
    }
}

/// The iPhone's search field, which looks and works like the system's: an X in it that empties it,
/// and, with a search open, a round X beside it that closes the search.
private struct SearchField: View {
    static let prompt = "Search your journal"

    @Binding var text: String
    let isFocused: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric private var height: CGFloat = 44
    @ScaledMetric private var closeSize: CGFloat = 22

    private var isOpen: Bool { isFocused.wrappedValue || !text.isEmpty }

    var body: some View {
        HStack(spacing: 11) {
            field
            if isOpen {
                Button {
                    text = ""
                    isFocused.wrappedValue = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: closeSize))
                        .foregroundStyle(.primary)
                        .frame(width: height, height: height)
                        .contentShape(.circle)
                        .modifier(GlassCapsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: isOpen)
    }

    private var field: some View {
        HStack(spacing: 7) {
            // Gives its room to the words when the text is very large.
            if !(isOpen && typeSize.isAccessibilitySize) {
                Image(systemName: "magnifyingglass")
                    .accessibilityHidden(true)
            }
            TextField(Self.prompt, text: $text, prompt: Text(Self.prompt).foregroundStyle(Color(.secondaryLabel)))
                .focused(isFocused)
                .submitLabel(.search)
                .onSubmit(onSubmit)
                .accessibilityAddTraits(.isSearchField)
        }
        .fontWeight(.medium)
        .padding(.leading, 12)
        .padding(.trailing, text.isEmpty ? 12 : height)
        .frame(minHeight: height)
        .contentShape(.capsule)
        .onTapGesture { isFocused.wrappedValue = true }
        .modifier(GlassCapsule())
        // Over the field rather than in it, so the field is all one thing to VoiceOver.
        .overlay(alignment: .trailing) {
            if !text.isEmpty {
                Button {
                    text = ""
                    isFocused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.primary)
                        .frame(width: height)
                        .frame(maxHeight: .infinity)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 3)
                .accessibilityLabel("Clear text")
            }
        }
    }
}

/// How far the page before a search is scrolled. (An object of its own, so only the field follows
/// it, not the whole of Search on every frame of a scroll.)
@MainActor @Observable
private final class StartScroll {
    var offset: CGFloat = 0
}

/// Rests the iPhone's search field lower before a search. It's moved rather than given more room,
/// and scrolls with the page until it reaches the top, so there's no empty band over it. As a
/// search runs it goes up to the top.
private struct StartDrop: ViewModifier {
    let drop: CGFloat
    let isAtStart: Bool
    let scroll: StartScroll
    let color: Color
    let animates: Bool

    func body(content: Content) -> some View {
        content
            // Moves as one: the chips and the X have animations of their own, and would trail the field.
            .geometryGroup()
            // On its way up it passes over results already in: this keeps them from showing above it.
            .background(alignment: .top) {
                color.frame(height: drop).offset(y: -drop).allowsHitTesting(false)
            }
            .offset(y: isAtStart && drop > 0 ? max(0, drop - scroll.offset) : 0)
            .animation(animates ? .snappy(duration: 0.3) : nil, value: isAtStart)
    }
}

/// The gap a pull to refresh opens between the filter bar and the first month, in the bar's color
/// rather than the list's white. (On its own, as the gap changes on every frame of a pull.)
private struct PulledGap: ViewModifier {
    let color: Color
    /// Where the list's content starts at rest, down from the top of the screen.
    let restTop: CGFloat
    /// Where it starts now.
    @State private var top: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // Not from the insets, which iOS grows while it refreshes.
            .onScrollGeometryChange(for: CGFloat.self) { max(0, -$0.contentOffset.y) } action: { _, new in top = new }
            .overlay(alignment: .top) {
                color
                    .frame(height: restTop > 0 ? max(0, top - restTop) : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

/// A filter under the search field: tap it to change it, ✕ to take it off.
private struct SearchFilterChip: View {
    let label: String
    var icon: String? = nil
    var detail: String? = nil
    let isOn: Bool
    let onTap: (() -> Void)?
    let onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            if let onTap {
                Button(action: onTap) { content }
                    .buttonStyle(.plain)
                    .accessibilityLabel(label)
            } else {
                content
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(label)
            }
            if let onRemove {
                Button(action: onRemove) {
                    appIcon("slab-close")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 9, height: 9)
                        .padding(4)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Remove \(label)")
            }
        }
        .font(.subheadline)
        .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
        .padding(.leading, 11)
        .padding(.trailing, onRemove == nil ? 11 : 6)
        .padding(.vertical, 6)
        .background(isOn ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(Color.secondary.opacity(0.1)), in: .capsule)
    }

    private var content: some View {
        HStack(spacing: 5) {
            if let icon {
                appIcon(icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 13, height: 13)
            }
            Text(label)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .foregroundStyle(.secondary)
            }
            if onTap != nil, !isOn {
                appIcon("slab-angle-down")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 9, height: 9)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(.rect)
    }
}

/// Picks the dates to search: quick ranges, a season, a year, or any two days.
struct SearchDateSheet: View {
    let selection: SearchDateRange?
    let years: [Int]
    let today: JournalDay
    let onPick: (SearchDateRange?) -> Void
    @State private var from = Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now
    @State private var to = Date.now
    @Environment(\.dismiss) private var dismiss

    private var quick: [(title: String, range: SearchDateRange)] {
        let (year, month) = SearchDateRange.parts(today)
        return [
            ("Past Week", .last(7, today: today)),
            ("This Month", .month(month, of: year).clamped(to: today)),
            ("Last Month", .month(month == 1 ? 12 : month - 1, of: month == 1 ? year - 1 : year)),
            ("This Year", .year(year).clamped(to: today)),
            ("Last Year", .year(year - 1)),
        ]
    }

    /// The last four seasons, newest first (the one we're in, so far).
    private var seasons: [SearchDateRange] {
        var (season, year) = SearchDateRange.current(today: today)
        var list: [SearchDateRange] = []
        let order = SearchDateRange.Season.allCases
        for _ in 0..<4 {
            list.append(SearchDateRange.season(season, of: year).clamped(to: today))
            let index = order.firstIndex(of: season)!
            if index == 0 { season = .winter; year -= 1 } else { season = order[index - 1] }
        }
        return list
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row(nil, "Any Date")
                    ForEach(quick, id: \.title) { row($0.range, $0.title) }
                }
                Section {
                    ForEach(seasons, id: \.self) { row($0) }
                } header: {
                    Text("Seasons").listHeading()
                }
                Section {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(years, id: \.self) { year in
                                let range = SearchDateRange.year(year)
                                let isOn = selection?.label == range.label
                                Button { onPick(range.clamped(to: today)) } label: {
                                    Text(String(year))
                                        .foregroundStyle(isOn ? Color.accentColor : Color.primary)
                                }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .tint(isOn ? .accentColor : .secondary)
                                .accessibilityAddTraits(isOn ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .scrollIndicators(.hidden)
                } header: {
                    Text("Year").listHeading()
                }
                Section {
                    DatePicker("From", selection: $from, in: ...Date.now, displayedComponents: .date)
                    DatePicker("To", selection: $to, in: ...Date.now, displayedComponents: .date)
                    Button("Search These Days") {
                        onPick(.custom(from: JournalDay(localDate: from), to: JournalDay(localDate: to)))
                    }
                } header: {
                    Text("Between Two Days").listHeading()
                }
            }
            .paperList()
            .navigationTitle("Dates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if let selection, let start = selection.from, let end = selection.to {
                    from = start.localDate
                    to = end.localDate
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ range: SearchDateRange?, _ title: String? = nil) -> some View {
        Button {
            onPick(range)
        } label: {
            HStack {
                // Color.primary, as .primary in a list's button is a shade of the olive tint.
                Text(title ?? range?.label ?? "Any Date")
                    .foregroundStyle(Color.primary)
                Spacer()
                if selection?.from == range?.from && selection?.to == range?.to {
                    appIcon("slab-check")
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Selected")
                }
            }
            .contentShape(.rect)
        }
    }
}

/// The hashtags used last, then the rest behind a link (as on dabble.me), sized by how often
/// they're used. Tap one to search for it.
struct HashtagCloud: View {
    /// The one used last first.
    let hashtags: [HashtagCount]
    let onSelect: (String) -> Void
    @State private var showsAll = false

    static let shownFirst = 6

    private var hiddenCount: Int { showsAll ? 0 : max(hashtags.count - Self.shownFirst, 0) }

    var body: some View {
        let counts = hashtags.map(\.count)
        let low = Double(counts.min() ?? 1)
        let high = Double(counts.max() ?? 1)
        VStack(alignment: .leading, spacing: 6) {
            FlowLayout(spacing: 8) {
                ForEach(hashtags.prefix(hashtags.count - hiddenCount)) { hashtag in
                    // 0...1 by frequency, on a square-root scale so one huge tag doesn't flatten the rest.
                    // Among all of them, so none changes size when the rest are shown.
                    let weight = high > low ? sqrt((Double(hashtag.count) - low) / (high - low)) : 0.5
                    Button {
                        onSelect(hashtag.tag)
                    } label: {
                        Text("#\(hashtag.tag)")
                            .font(.system(size: 14 + 12 * weight, weight: weight > 0.6 ? .semibold : .regular, design: .serif))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.tint.opacity(0.08 + 0.14 * weight), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .accessibilityLabel("#\(hashtag.tag)")
                    .accessibilityValue(hashtag.count == 1 ? "1 entry" : "\(hashtag.count) entries")
                    .accessibilityHint("Searches for this hashtag")
                }
            }
            if hiddenCount > 0 {
                Button {
                    withAnimation(.snappy(duration: 0.25)) { showsAll = true }
                } label: {
                    Text(hiddenCount == 1 ? "Show 1 more tag" : "Show \(hiddenCount.formatted()) more tags")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Lays out views left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = size(of: subviews[index], within: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    /// A view's own size, or, for one wider than the whole row (a very long #tag), the size it
    /// takes when given the row's width.
    private func size(of subview: LayoutSubview, within width: CGFloat) -> CGSize {
        let size = subview.sizeThatFits(.unspecified)
        guard size.width > width, width.isFinite else { return size }
        return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = size(of: subviews[index], within: width)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// Search's "Chat with your journal" card. Tapping it unfolds the ways in: the Claude and ChatGPT
/// plugins (their sites, so they open in Safari or their apps, not the in-app browser), the
/// connector address for any other AI app, and our MCP connector page (in the app) for more.
private struct ChatWithJournalCard: View {
    let connectors: Me.AIConnectors
    @State private var isExpanded = false
    @State private var copied = false

    /// What another AI app adds as a custom connector (the web's "Other AI apps" address).
    private var connectorAddress: URL { AppConfig.webURL("mcp") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    appIcon("slab-claude")
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Chat with your journal")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("Ask questions and spot patterns with your AI assistant.")
                            .font(.footnote)
                            .foregroundStyle(.wellText)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 8)
                    appIcon("slab-angle-down")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 12, height: 12)
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .padding(14)
                .contentShape(.rect)
            }
            .accessibilityLabel("Chat with your journal")
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows how to connect your AI assistant")

            if isExpanded {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(spacing: 0) {
                        pluginLink("Claude", url: connectors.claudeUrl)
                        Divider()
                        pluginLink("ChatGPT", url: connectors.chatgptUrl)
                    }
                    .wellInset()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Another AI app? Add a custom connector with this address, then sign in to Dabble Me when it asks.")
                            .font(.footnote)
                            .foregroundStyle(.wellText)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Text(connectorAddress.absoluteString)
                                .font(.footnote.monospaced())
                                .textSelection(.enabled)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Spacer(minLength: 4)
                            Button {
                                UIPasteboard.general.string = connectorAddress.absoluteString
                                copied = true
                            } label: {
                                appIcon(copied ? "slab-check" : "slab-copy")
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 14, height: 14)
                                    .foregroundStyle(.tint)
                                    .frame(width: 32, height: 32)
                                    .contentShape(.rect)
                            }
                            .accessibilityLabel(copied ? "Copied" : "Copy connector address")
                        }
                        .padding(.leading, 10)
                        .padding(.trailing, 2)
                        .wellInset()
                    }

                    if connectors.requiresPro {
                        Text("Connecting an AI assistant needs Dabble Me PRO.")
                            .font(.footnote)
                            .foregroundStyle(.wellText)
                    }

                    // Our page: opens in the app, like other dabble.me links.
                    Link(destination: connectors.guideUrl) {
                        Text("More about the Dabble Me connector")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tint)
                    }
                }
                .padding([.horizontal, .bottom], 14)
                .transition(.opacity)
            }
        }
        .well()
        .clipShape(.rect(cornerRadius: 14))
        .sensoryFeedback(.success, trigger: copied)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    /// A plugin's page on its own site; not ours, so it leaves the app for Safari (or the app itself).
    private func pluginLink(_ name: String, url: URL) -> some View {
        Link(destination: url) {
            HStack {
                Text("Add to \(name)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.tint)
                Spacer()
                ExternalLinkIcon()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(.rect)
        }
        .accessibilityHint("Opens the \(name) plugin in Safari")
    }
}

/// A tappable card on Search's start screen: an icon, a title (over a line about it, if any), and an arrow.
private struct SearchRow: View {
    let icon: String
    let title: String
    var message: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            appIcon(icon)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.wellText)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 8)
            appIcon("slab-angle-right")
                .resizable()
                .scaledToFit()
                .frame(width: 12, height: 12)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .well()
        .contentShape(.rect(cornerRadius: 14))
    }
}

/// Stats' pointer to the Claude/ChatGPT connector (set up on dabble.me), for what the numbers
/// don't do. With `prompt`, something to ask once connected, with a Copy button.
struct ConnectorCallout: View {
    let title: String
    let message: String
    let guide: URL
    var prompt: String? = nil
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, icon: "slab-claude")
                .font(.subheadline.weight(.semibold))
            Text(message)
                .font(.footnote)
                .foregroundStyle(.wellText)
            if let prompt {
                Text(prompt)
                    .font(.system(.footnote, design: .serif))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .wellInset()
                    .accessibilityLabel("Prompt: \(prompt)")
            }
            // The two buttons the same size; the copy icon small, beside its words.
            HStack(spacing: 10) {
                if let prompt {
                    Button {
                        UIPasteboard.general.string = prompt
                        copied = true
                    } label: {
                        HStack(spacing: 5) {
                            appIcon(copied ? "slab-check" : "slab-copy")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 13, height: 13)
                            Text(copied ? "Copied" : "Copy Prompt")
                        }
                        .frame(minHeight: 20)
                    }
                    .filledButtonStyle()
                }
                Link(destination: guide) {
                    Text("Connect AI Assistant")
                        .frame(minHeight: 20)
                }
                .buttonStyle(.bordered)
            }
            .buttonBorderShape(.capsule)
            .font(.footnote.weight(.semibold))
            .controlSize(.regular)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .well()
        .sensoryFeedback(.success, trigger: copied)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}
