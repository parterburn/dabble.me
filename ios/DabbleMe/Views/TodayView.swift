import SwiftUI

/// Today: write today's entry, and look back at this date in earlier years. Entries here are the
/// Journal's rows (tap to expand, again to open; swipe right for Actions, left to Open), and each
/// memory's date sticks at the top while you read it.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var path = NavigationPath()
    /// On a wide screen, the entry open beside Today (see `EntryPaneLayout`).
    @State private var routing = EntryPaneRouting()
    @State private var composing = false
    /// The prompt was tapped: today's entry opens with it in, ready to answer.
    @State private var answering: TappedPrompt?
    private struct TappedPrompt: Identifiable {
        let id = UUID()
        let text: String
    }
    /// A Write button was held (so the tap that ends the hold doesn't also open the composer).
    @State private var heldWrite = false
    @State private var showingProInfo = false
    /// How many times the wordmark's been tapped to type itself out, and whether it's at it.
    @State private var retypes = 0
    /// Taps on the Today tab, over the app's life: the wordmark types itself out on every tenth.
    @AppStorage("today.tabTaps") private var tabTaps = 0
    /// The year whose Rewind card has been opened or swiped away on Today (it's shown until then).
    /// The year whose Rewind card was swiped away.
    @AppStorage("today.rewindTapped") private var rewindTapped = 0
    /// The year whose card was opened and the day it first was ("2026|2026-12-13"): the card
    /// stays a few days more (`RewindSeason.cardDaysAfterOpening`).
    @AppStorage("today.rewindOpened") private var rewindOpened = ""
    /// The Rewind year's writing days, looked up for its card (it needs a few to have a Rewind).
    @State private var rewindDays: [Int: Set<String>] = [:]
    private static let tapsBetweenTyping = 10
    /// Said, not left to the list, whose own sides are different on a wide screen: every card and
    /// line of text on Today is 16 in, as `TodayCard` is. (Top and bottom are the list's own.)
    private static let cardInsets = EdgeInsets(top: 15, leading: 16, bottom: 15, trailing: 16)
    @State private var isRetyping = false
    @AppStorage(ShakeSetting.storageKey) private var shakeForRandomEntry = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A prompt Apple Intelligence wrote from recent entries (PRO, on device), for this day only.
    /// With Apple Intelligence on (PRO), Today's prompt is written from recent entries on the device,
    /// once a day (kept for that day), instead of the general daily prompt.
    @AppStorage("ai.prompt.day") private var aiPromptDay = ""
    @AppStorage("ai.prompt.text") private var aiPromptText = ""
    @State private var isWritingPrompt = false
    @State private var promptError: String?
    @State private var expanded: Set<Int> = []
    /// The last five days in the corner were tapped: this month and the year show above the day.
    @State private var showsMonthAndYear = false
    @State private var actions = EntryActions()
    /// How far past the bottom Today is pulled: far enough, and letting go opens a random memory.
    @State private var bottomPull: CGFloat = 0
    private let randomMemoryPull: CGFloat = 90

    private var isWide: Bool { sizeClass == .regular }

    private var failedPayment: Me.FailedPayment? {
        #if DEBUG
        // Screenshots: -DabbleDebugFailedPayment "<notice>" stands in for a failed renewal.
        if let notice = UserDefaults.standard.string(forKey: "DabbleDebugFailedPayment") {
            return Me.FailedPayment(notice: notice, url: AppConfig.webURL("billing/pay"))
        }
        #endif
        return model.me?.failedPayment
    }

    /// Entries open beside Today: a wide screen, once there's one to open (with nothing written
    /// yet, or On This Day still a PRO feature, Today keeps the whole width).
    private var showsPane: Bool {
        isWide && (routing.paneEntry != nil || model.today?.hasEntryToOpen == true)
    }

    var body: some View {
        EntryPaneLayout(showsPane: showsPane, routing: $routing) {
            // Beside the pane, rows are shorter with a small photo: the entry is open on the right.
            stack.environment(\.compactTimelineRows, showsPane)
        }
            .animation(.snappy(duration: 0.25), value: showsPane)
            .onChange(of: path.count) { _, count in routing.pathChanged(count: count) }
            .onChange(of: model.deletedEntryID) { _, id in routing.entryDeleted(id) }
            // Opened or closed (iPhone Duo), or an iPad's window resized: the open entry moves
            // between the pane and the stack.
            .onChange(of: sizeClass) { routing.widthChanged(wide: isWide, path: &path) }
    }

    /// Opens an entry: beside Today on a wide screen, over it otherwise.
    private func open(_ route: EntryRoute) {
        routing.open(route, wide: isWide, path: &path)
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            // (In a reader, so a tap on the widget can scroll to what it showed.)
            ScrollViewReader { proxy in
                // A list (not a plain scroll view) so On This Day rows swipe like the Journal's.
                List {
                    if let today = model.today {
                        // The header (the nav bar is hidden here): the wordmark, small, with the
                        // last five days as dots across from it.
                        HStack(alignment: .center) {
                            // An easter egg: tapped, it types itself out again, as it does at launch.
                            // (Only while it's at it: scrolled away and back, it's simply there.)
                            Wordmark(size: 28, typesOut: isRetyping, showsCursor: isRetyping, pace: .unhurried)
                                .id(retypes)
                                .contentShape(.rect)
                                .onTapGesture { retypeWordmark() }
                                .sensoryFeedback(.impact(weight: .light), trigger: retypes)
                            Spacer(minLength: 8)
                            // Not before there's an entry: five empty rings say nothing yet.
                            if (model.me?.entryCount ?? 0) > 0 {
                                lastFiveDaysButton(proxy)
                            }
                        }
                        .id(TodayFocus.top.anchor)
                        .plainRow()
                        .listRowInsets(Self.cardInsets)
                        if showsMonthAndYear {
                            MonthAndYear(today: today.day ?? JournalDay(localDate: .now), sideBySide: isWide && !showsPane, open: openDay)
                                .listRowSeparator(.hidden)
                                // (Alone on a wide screen, Today is a column down the middle, with
                                // no edges for the paper to reach: the cards are paper there.)
                                .listRowBackground(MonthAndYearBackdrop(isShown: !isWide || showsPane))
                                .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16))
                                .transition(.opacity)
                        }
                        // First, since PRO ends if it's missed.
                        if let failure = failedPayment {
                            FailedPaymentBanner(failure: failure)
                                .plainRow()
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 12, trailing: 16))
                        }
                        // Around the new year: the year's Rewind, above the day. Not while the dots
                        // have the year open, which names it too: Today has one at a time.
                        if !showsMonthAndYear, let year = rewindYear, let days = rewindDays[year], days.count >= RewindSeason.minimumEntries {
                            RewindBanner(year: year, isPro: model.me?.isPro == true) {
                                // Opened: it stays (going at once was a jolt), for a few days.
                                if !rewindOpened.hasPrefix("\(year)|"), let day = today.day { rewindOpened = "\(year)|\(day.iso)" }
                            } dismiss: {
                                withAnimation(.snappy(duration: 0.3)) { rewindTapped = year }
                            }
                            .plainRow()
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: roomUnderRewind(today), trailing: 16))
                            .transition(.opacity)
                        }
                        // Today's date titles the day's section. No year: it's always today.
                        // Once today's written, a pencil at the far right edits it (PRO).
                        HStack(spacing: 8) {
                            // Tapped: Jump to a Day's calendar, on this month.
                            Button {
                                model.dayPickerOpensOn = nil
                                model.showsDayPicker = true
                            } label: {
                                SectionTitle(today.day?.formatted(.dateTime.weekday(.wide).month(.wide).day()) ?? today.date,
                                             icon: "slab-calendar")
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain) // the title's own black (and only this button takes the tap)
                            .accessibilityLabel(today.day?.long ?? today.date)
                            .accessibilityHint("Opens Jump to a Day")
                            Spacer(minLength: 8)
                            if let entry = today.entry, model.me?.canEdit == true {
                                editTodayButton(entry)
                            }
                        }
                            .plainRow()
                            // Close above the prompt card (which has its own space); a little more
                            // above today's entry, whose card starts at the row's edge.
                            .listRowInsets(EdgeInsets(top: 14, leading: 20, bottom: today.entry == nil ? 0 : 8, trailing: 20))
                        ForEach(UnsentEntries.shared.listed) { item in
                            UnsentRow(item: item, showsDate: item.date != today.date)
                                .padding(16)
                                .background(Color("Paper"), in: .rect(cornerRadius: 16))
                                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary))
                                .padding(.vertical, 8)
                                .plainRow()
                                .listRowInsets(Self.cardInsets)
                        }
                        // (Today's own is one of those: nothing to prompt for.)
                        if today.entry != nil || !model.wroteToday { todaySection(today) }
                        if model.showsOfflineCopy {
                            StatusLine(OfflineJournal.message, systemImage: "wifi.slash")
                                .foregroundStyle(.secondary)
                                .plainRow()
                                .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
                        }
                        // (Offline on a day Today was never loaded for, what it looks back on isn't known.)
                        if !model.showsOfflineCopy || !today.onThisDay.isEmpty || today.throwback != nil { onThisDaySection(today) }
                    } else if let error = model.timelineError {
                        ContentUnavailableView {
                            Label("Couldn't load today", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(error)
                        } actions: {
                            // (Borderless: in a list, the row would otherwise take the tap.)
                            Button("Try Again") { Task { await model.refresh() } }
                                .buttonStyle(.borderless)
                        }
                        .plainRow()
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                            .plainRow()
                    }
                }
                .listStyle(.plain)
                .listSectionSpacing(0) // a memory's date sits right under its section's title
                .environment(\.defaultMinListRowHeight, 1) // rows as tall as their content (the section titles)
                // Pull to reset: collapses expanded entries and reloads today. On the list itself,
                // inside the sheets and entry pages below, so they don't inherit a pull-to-refresh.
                .refreshDots {
                    withAnimation(.snappy(duration: 0.25)) { expanded = [] }
                    // Long enough to see it happen.
                    async let pause: Void? = try? Task.sleep(for: .milliseconds(600))
                    await model.loadToday()
                    _ = await pause
                }
                .timelinePinsDates()
                // (Counted again when the journal's total moves: an entry written for that year.)
                .task(id: "\(rewindYear ?? 0)|\(model.me?.entryCount ?? 0)") {
                    guard let year = rewindYear else { return }
                    // (Stats' days are PRO; a free account's come from its entries.)
                    if model.me?.isPro == true {
                        if let days = try? await model.writingDays(year: year) { rewindDays[year] = Set(days) }
                    } else if let entries = try? await model.entries(year: year) {
                        rewindDays[year] = Set(entries.compactMap { $0.day?.iso })
                    }
                }
                // A readable width on its own; beside the pane, the whole column, so the open row's
                // tint runs edge to edge as on the Journal.
                .frame(maxWidth: showsPane ? .infinity : 680)
                .frame(maxWidth: .infinity)
                .entryActionSheets(actions) { open(EntryRoute(id: $0)) }
                .navigationTitle("Today") // back-button label on entries opened from here
                .toolbarVisibility(.hidden, for: .navigationBar)
                .navigationDestination(for: EntryRoute.self) {
                    EntryDetailView(entryID: $0.id, startDay: $0.day)
                        .environment(\.pushedEntry, PushedEntryLink { id, day in routing.pushedShowing(id: id, day: day) })
                        .reachesPane(showsPane)
                }
                // An easter egg: keep pulling up past the bottom and let go for a random memory, in the
                // same sheet as a shake. Only on letting go of a drag (a flick that bounces doesn't count).
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    // Past the furthest it can scroll. Content shorter than the screen (still loading)
                    // can't scroll at all, so it isn't "past the bottom" until it's actually pulled.
                    let visible = geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom
                    let maxOffset = max(geometry.contentSize.height - visible, 0) - geometry.contentInsets.top
                    return geometry.contentOffset.y - maxOffset
                } action: { _, overscroll in
                    bottomPull = max(0, overscroll)
                }
                .onScrollPhaseChange { old, new in
                    guard old == .interacting, new != .interacting, bottomPull >= randomMemoryPull,
                          model.hasLoaded, !model.months.isEmpty, !model.showsRandomEntry else { return }
                    model.showsRandomEntry = true
                }
                .overlay(alignment: .bottom) {
                    if bottomPull > 12 {
                        let armed = bottomPull >= randomMemoryPull
                        Text(armed ? "Let go for a random memory" : "Keep pulling for a random memory")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(armed ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .opacity(min(1, (bottomPull - 12) / 40))
                            .padding(.bottom, 12)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .sensoryFeedback(.impact(weight: .light), trigger: bottomPull >= randomMemoryPull) { _, armed in armed }
                // A request to write (a reminder, the widget, a quick action). One that prefers
                // yesterday waits for Today to load, then asks whether yesterday's been written.
                .onChange(of: "\(model.composeRequest)|\(model.today?.date ?? "")|\(model.me != nil)", initial: true) {
                    guard model.composeRequest else { return }
                    if model.composeByMorningRule {
                        // "New Entry" from the widget, a link or the app's icon: morning by the
                        // phone's clock (Today's date is the phone's too), once Today has loaded.
                        guard model.today != nil, model.me != nil else { return }
                        model.composeByMorningRule = false
                        model.composePrefersYesterday = AppModel.isMorning(at: .now, in: .autoupdatingCurrent)
                    }
                    guard model.composePrefersYesterday else {
                        model.composeRequest = false
                        composing = true
                        return
                    }
                    guard model.today != nil else { return }
                    model.composeRequest = false
                    model.composePrefersYesterday = false
                    Task {
                        if model.me?.canWrite != false, let yesterday = model.yesterday, await model.yesterdayIsUnwritten() {
                            model.composingDay = StatsDay(day: yesterday)
                        } else {
                            composing = true
                        }
                    }
                }
                // From the widget's "Edit today": today's entry, open for editing, once Today has
                // loaded it (the app may be starting up). Nothing written after all: write it.
                .onChange(of: "\(model.editTodayRequest)|\(model.today?.date ?? "")|\(model.today?.entry?.id ?? 0)", initial: true) {
                    guard model.editTodayRequest, let today = model.today else { return }
                    model.editTodayRequest = false
                    if let entry = today.entry {
                        if model.me?.canEdit == true { Task { await actions.edit(entry.id, model: model) } }
                    } else {
                        composing = true
                    }
                }
                // Once written, the new entry opens in full under the closing composer.
                .sheet(isPresented: $composing) { NewEntryComposer(model: model) { open(EntryRoute(id: $0.id)) } }
                .sheet(item: $answering) { tapped in
                    NewEntryComposer(model: model, prompt: tapped.text) { open(EntryRoute(id: $0.id)) }
                }
                // Now and then (every tenth tap on the Today tab), not every time.
                .onChange(of: model.todayTabTaps) {
                    tabTaps += 1
                    if tabTaps % Self.tapsBetweenTyping == 0 { retypeWordmark() }
                }
                // A link to Today: its own page, whatever entry was left open over it.
                .onChange(of: model.todayRootRequest) { path = NavigationPath() }
                // And one written for another day from here ("Write Yesterday's Entry").
                .onChange(of: model.todayEntryRequest) { _, id in
                    guard let id else { return }
                    model.todayEntryRequest = nil
                    open(EntryRoute(id: id))
                }
                .sheet(isPresented: $showingProInfo) { ProInfoView(feature: .writing) }
                .alert("Couldn't write a prompt", isPresented: .present($promptError)) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(promptError ?? "")
                }
                // From the widget's right side: the entry it showed, or the look back, scrolled to
                // once Today has loaded.
                .onChange(of: "\(model.todayFocusRequest.map { $0.anchor } ?? "")|\(model.today?.date ?? "")", initial: true) {
                    guard let focus = model.todayFocusRequest, model.today != nil else { return }
                    model.todayFocusRequest = nil
                    Task { await show(focus, with: proxy) }
                }
            }
            .reachesPane(showsPane)
        }
    }

    /// Scrolls to what the widget showed. An entry Today doesn't list (the widget's a day
    /// behind, or its look back passed over one Today shows) is looked for once more in a fresh
    /// Today, and failing that opens in the Journal, as the widget's entries used to.
    private func show(_ focus: TodayFocus, with proxy: ScrollViewProxy) async {
        if !lists(focus) { await model.loadToday() }
        guard lists(focus) else {
            if case .entry(let id) = focus {
                model.selectedTab = .journal
                model.openEntryRequest = id
            }
            return
        }
        // Once the list has its rows (the app may be starting up, or coming to this tab).
        try? await Task.sleep(for: .milliseconds(350))
        // An entry a little down from the top, so its date (pinned above it) has room.
        let anchor: UnitPoint = if case .entry = focus { UnitPoint(x: 0.5, y: 0.2) } else { .top }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.35)) { proxy.scrollTo(focus.anchor, anchor: anchor) }
    }

    /// Whether Today's list has a row for it: the look back's title always, an entry when it's
    /// among On This Day's or is the Rewind shown in their place.
    private func lists(_ focus: TodayFocus) -> Bool {
        guard let today = model.today else { return false }
        switch focus {
        case .top, .lookBack: return true
        case .entry(let id):
            if today.onThisDay.contains(where: { $0.id == id }) { return true }
            return today.onThisDayAvailable && today.onThisDay.isEmpty && today.throwback?.id == id
        }
    }

    /// Types the wordmark out again, its cursor blinking a little after the last letter.
    private func retypeWordmark() {
        guard !isRetyping, !reduceMotion else { return }
        isRetyping = true
        retypes += 1
        Task {
            try? await Task.sleep(for: .milliseconds(Wordmark.typingDuration(.unhurried) + 1500))
            isRetyping = false
        }
    }

    // MARK: - Today

    @ViewBuilder
    private func todaySection(_ today: TodaySummary) -> some View {
        if let entry = today.entry {
            // On the prompt box's Paper card, so today stands apart from On This Day. The card is
            // the row's background, so the entry keeps its swipes. Its words run the card's
            // whole width: the date is the title right above.
            row(entry.summary, showsDate: false)
                .listRowSeparator(.hidden)
                // 16 in from the card on every side (the row pads itself 6 above and below, and
                // the card is inset 2 at its top and 10 at its foot; a line's own height adds a
                // little over the first one).
                .listRowInsets(EdgeInsets(top: 9, leading: 32, bottom: 20, trailing: 32))
                .listRowBackground(TodayCard(isOpen: isOpenInPane(entry.id)))
        } else {
            VStack(alignment: .leading, spacing: 14) {
                let usesAI = JournalIntelligence.isEnabled(for: model.me)
                let personal = usesAI && aiPromptDay == today.date && !aiPromptText.isEmpty ? aiPromptText : nil
                if usesAI, personal == nil, isWritingPrompt {
                    // Writing today's prompt; the general one would just flash and change.
                    Text("A prompt for you")
                        .font(.caption.weight(.semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(.tint)
                    Text("What stood out to you about today, and why?")
                        .font(.system(.title3, design: .serif))
                        .redacted(reason: .placeholder)
                        .accessibilityLabel("Writing a prompt for you")
                } else if let prompt = personal ?? today.prompt {
                    HStack {
                        Text(personal != nil ? "A prompt for you" : "Today's prompt")
                            .font(.caption.weight(.semibold))
                            .textCase(.uppercase)
                            .foregroundStyle(.tint)
                        Spacer()
                        if usesAI, personal != nil {
                            // Another prompt: an icon in the card's top-right corner.
                            Button {
                                Task { await writePrompt(for: today) }
                            } label: {
                                if isWritingPrompt {
                                    TypingDots(size: .small)
                                } else {
                                    appIcon("slab-arrows-rotate")
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 16, height: 16)
                                        .foregroundStyle(.tint)
                                }
                            }
                            .buttonStyle(.plain)
                            .frame(width: 32, height: 32) // the tap target stays comfortable
                            .contentShape(.rect)
                            .padding(.vertical, -8) // keep the label row's height
                            .disabled(isWritingPrompt)
                            .accessibilityLabel("Another Prompt")
                        }
                    }
                    // 20 points, the size dabble.me shows it at.
                    let words = Text(prompt)
                        .font(.system(.title3, design: .serif))
                        .contentTransition(.opacity)
                    if model.me?.canWrite == false {
                        words.accessibilityIdentifier("TodayPrompt")
                    } else {
                        // It looks the same, and a tap answers it.
                        Button { answering = TappedPrompt(text: prompt) } label: {
                            words
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens today's entry with this prompt in it")
                        .accessibilityIdentifier("TodayPrompt")
                    }
                } else {
                    Text("How was your day?")
                        .font(.system(.title3, design: .serif))
                }
                if model.me?.canWrite == false {
                    Text("Reply to today's Dabble Me email and it'll show up here as your entry.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    writeButtons(today)
                }
            }
            .padding(20)
            .background(Color("Paper"), in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary))
            .padding(.vertical, 8)
            .plainRow()
            .listRowInsets(Self.cardInsets)
            .task(id: "\(today.date)|\(JournalIntelligence.isEnabled(for: model.me))") {
                guard JournalIntelligence.isEnabled(for: model.me), aiPromptDay != today.date else { return }
                await writePrompt(for: today, quietly: true)
            }
        }
    }

    /// The main call to action, and under it, while yesterday has no entry, a quieter way to
    /// write that one instead (for people who write about a day the morning after).
    @ViewBuilder
    private func writeButtons(_ today: TodaySummary) -> some View {
        let yesterday = model.yesterday
        VStack(spacing: 10) {
            Button {
                // Not the tap that ends a hold.
                if heldWrite { heldWrite = false; return }
                composing = true
            } label: {
                Text("Write Today's Entry")
                    .fontWeight(.medium) // the main call to action
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .filledButtonStyle()
            .controlSize(.large)
            // Held, with a template (Settings → Entry Templates): the entry starts from the one used last.
            // (Through the composer for a given day, as yesterday's is: what it's to start with
            // travels with the request.)
            .writesWithTemplate(held: $heldWrite) {
                model.composingDay = StatsDay(day: today.day ?? JournalDay(localDate: .now), withTemplate: true)
            }
            if let yesterday, isUnwritten(yesterday) {
                Button {
                    if heldWrite { heldWrite = false; return }
                    model.composingDay = StatsDay(day: yesterday)
                } label: {
                    Text("Write Yesterday's Entry")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.tint)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .writesWithTemplate(held: $heldWrite) {
                    model.composingDay = StatsDay(day: yesterday, withTemplate: true)
                }
                .padding(.bottom, -6) // the card's own padding is enough under a line of text
            }
        }
        // Yesterday's month, if the Journal hasn't loaded it (it loads its newest by itself).
        .task(id: "\(yesterday?.monthKey ?? "")|\(model.hasLoaded)") {
            if let yesterday, model.hasLoaded { await model.loadMonth(yesterday.monthKey) }
        }
    }

    /// Nothing written on that day, as far as the Journal's months say: false until they've loaded.
    private func isUnwritten(_ day: JournalDay) -> Bool {
        guard model.hasLoaded, !model.showsOfflineCopy, !UnsentEntries.shared.days.contains(day.iso) else { return false }
        guard model.months.contains(where: { $0.key == day.monthKey }) else { return true }
        guard let entries = model.monthEntries[day.monthKey] else { return false }
        return !entries.contains { $0.date == day.iso }
    }

    /// `quietly`: the automatic one when Today opens; if it fails, the general prompt stays.
    private func writePrompt(for today: TodaySummary, quietly: Bool = false) async {
        guard !isWritingPrompt else { return }
        isWritingPrompt = true
        defer { isWritingPrompt = false }
        let day = today.day ?? JournalDay(localDate: .now)
        let recent = JournalIntelligence.dated((try? await model.recentEntries()) ?? [], today: day)
        let curated = await model.curatedPrompts()
        do {
            let text = try await JournalIntelligence.startingPrompt(curated: curated, recent: recent, today: day)
            withAnimation {
                aiPromptDay = today.date
                aiPromptText = text
            }
            WidgetSync.update(from: model)
        } catch is CancellationError {
        } catch {
            if !quietly { promptError = error.localizedDescription }
        }
    }

    // MARK: - On This Day

    /// The pencil beside today's date, a round button like the Journal's New Entry: straight into
    /// editing today's entry, to add to the day (or to its edit page on dabble.me, for one the app
    /// can't edit). Held, the entry's Actions, as its three dots open. Not a Button: one also taps
    /// when a hold is let go, and these two gestures leave each other alone.
    private func editTodayButton(_ entry: EntryDetail) -> some View {
        let edit = { _ = Task { await actions.edit(entry.id, model: model) } }
        let showActions = { _ = Task { await actions.showActions(for: entry.id, model: model) } }
        return appIcon("slab-edit")
            .resizable()
            .scaledToFit()
            .frame(width: 20, height: 20)
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .modifier(ToolbarCircle())
            .contentShape(.circle)
            .onTapGesture { edit() }
            .onLongPressGesture(minimumDuration: 0.45) {
                HoldHaptic.play()
                showActions()
            }
            .accessibilityElement()
            .accessibilityLabel("Edit Today's Entry")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { edit() }
            .accessibilityAction(named: "More Actions") { showActions() }
    }

    /// Under the Rewind line, so the date is as far below it as On This Day is below today's entry
    /// (33 to the title) or the prompt card (46). The date's row starts 14 above its title, and is
    /// taller, with the title in its middle, when it has the pencil.
    private func roomUnderRewind(_ today: TodaySummary) -> CGFloat {
        if today.entry == nil { return 32 }
        return model.me?.canEdit == true ? 10 : 19
    }

    /// Around the new year (December 10 to January 10) Today shows the year's Rewind as a card
    /// above the day, until it's swiped away, or five days on from first being opened (a free
    /// account's opens a teaser with the way to PRO). Its year, or nil the rest of the time. (Stats' year row opens any
    /// year's Rewind, any time, PRO.)
    private var rewindYear: Int? {
        guard let day = model.today?.day, RewindSeason.isHeadline(on: day),
              let year = RewindSeason.year(on: day), year != rewindTapped,
              !RewindSeason.cardHasRun(year: year, opened: rewindOpened, on: day) else { return nil }
        return year
    }

    /// Today's corner: the last five days as marks, filled where written and an open ring where
    /// not (faint until they're known). A tap opens this month and the year above the day, or
    /// puts them away.
    private func lastFiveDaysButton(_ proxy: ScrollViewProxy) -> some View {
        let days = model.lastFiveDays
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                showsMonthAndYear.toggle()
                // They open above the day, out of sight for someone who's read a little way down.
                if showsMonthAndYear { proxy.scrollTo(TodayFocus.top.anchor, anchor: .top) }
            }
        } label: {
            LastFiveDays(days: days ?? Array(repeating: false, count: 5), size: 9)
                .opacity(days == nil ? 0.35 : 1)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Color.accentColor.opacity(showsMonthAndYear ? 0.14 : 0), in: .capsule)
                .padding(.vertical, 8) // room to tap: the dots alone are small
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.vertical, -8) // (the header keeps its height)
        .padding(.trailing, -10) // the dots, not what's behind them, end where the cards do
        .accessibilityLabel("Month and Year")
        .accessibilityValue(days.map(LastFiveDays.sentence) ?? "")
        .accessibilityHint(showsMonthAndYear ? "Closes this month and year" : "Shows this month and year")
        .accessibilityIdentifier("LastFiveDays")
    }

    /// A written day picked from the month or the year: its entry, over Today.
    private func openDay(_ day: JournalDay) {
        Task {
            if let id = await model.entryID(on: day) { open(EntryRoute(id: id)) }
        }
    }

    /// On This Day when there's something from this exact date in past years; otherwise a Rewind
    /// (any past entry, as in the daily email; the API calls it `throwback`), or, with nothing to look back on yet, a nudge to write.
    /// Free accounts see On This Day as a PRO feature instead.
    @ViewBuilder
    private func onThisDaySection(_ today: TodaySummary) -> some View {
        if !today.onThisDayAvailable {
            memoriesSection(today)
        } else if today.onThisDay.isEmpty {
            throwbackSection(today.throwback, today: today)
        } else {
            memoriesSection(today)
        }
    }

    @ViewBuilder
    private func throwbackSection(_ throwback: EntrySummary?, today: TodaySummary) -> some View {
        SectionTitle("Rewind", icon: "slab-backward")
            .id(TodayFocus.lookBack.anchor)
            .sectionTitleRow()
        if let throwback {
            Section {
                row(throwback)
                    .id(TodayFocus.entry(throwback.id).anchor)
                    .timelineRowLayout()
                    .listRowSeparator(.hidden, edges: .bottom) // Today's last row: no line under it
                    .listRowBackground(isOpenInPane(throwback.id) ? Color.openInPane : nil)
            } header: {
                MonthHeader(title: Self.throwbackTitle(throwback, today: today), isDay: true)
            }
        } else {
            Text("This is where your past entries come back to you. Write a little today, and one day you'll find it waiting here.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .plainRow()
                .listRowInsets(Self.cardInsets)
        }
    }

    /// "2 years, 3 months ago • August 2024": on one line, and the day itself is on the row
    /// under it (SAT 10).
    private static func throwbackTitle(_ entry: EntrySummary, today: TodaySummary) -> String {
        guard let day = entry.day else { return entry.date }
        guard let now = today.day else { return day.monthTitle }
        return "\(day.ago(from: now)) • \(day.monthTitle)"
    }

    @ViewBuilder
    private func memoriesSection(_ today: TodaySummary) -> some View {
        // A little more under it than a Rewind's: several days can follow, each with its own date.
        SectionTitle("On This Day", icon: "slab-backward")
            .id(TodayFocus.lookBack.anchor)
            .sectionTitleRow(bottom: 10)
        if !today.onThisDayAvailable {
            // "Dabble Me PRO" in olive: a tap opens Settings → Plan.
            ProUpsellLine(before: "See what you wrote on this date in past years with ")
                .font(.callout)
                .foregroundStyle(.secondary)
                .plainRow()
                .listRowInsets(Self.cardInsets)
            // Meanwhile, a look back that's free: the random memory sheet (also a shake away),
            // once there's an entry from a day before today to come up in it.
            if (model.me?.entryCount ?? 0) - (today.entry == nil ? 0 : 1) >= 1 {
                // Olive words, not a button's shape: it says what a shake does (a tap does it too),
                // or, for someone who's switched the shake off, what pulling past Today's end does.
                Button {
                    model.showsRandomEntry = true
                } label: {
                    // The dice close to its words (a Label leaves more room between them).
                    HStack(spacing: 8) {
                        appIcon("slab-dice")
                        Text(shakeForRandomEntry ? "Shake for a Random Entry" : "Keep scrolling for a Random Memory")
                    }
                        .fontWeight(.medium)
                        .foregroundStyle(.tint)
                        .padding(.vertical, 6)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .plainRow()
                .listRowInsets(Self.cardInsets)
            }
        }
        // One section per memory, so its date sticks at the top while you scroll through it.
        ForEach(today.onThisDay) { memory in
            let isLast = memory.id == today.onThisDay.last?.id
            Section {
                row(memory)
                    .id(TodayFocus.entry(memory.id).anchor)
                    .timelineRowLayout()
                    // A line between memories, as between the Journal's entries, and none under the
                    // last. Drawn here: a plain list leaves out the line under a section's last row,
                    // and each memory is a section of its own.
                    .listRowSeparator(.hidden)
                    .listRowBackground(MemoryDivider(shown: !isLast, isOpen: isOpenInPane(memory.id)))
            } header: {
                MonthHeader(title: Self.memoryTitle(memory), isDay: true)
            }
        }
    }

    /// "1 year ago • November 2025".
    private static func memoryTitle(_ memory: EntrySummary) -> String {
        let month = memory.day?.monthTitle ?? memory.date
        guard let years = memory.yearsAgo else { return month }
        return "\(years == 1 ? "1 year" : "\(years) years") ago • \(month)"
    }

    /// The entry open in the pane, tinted so it's clear which one that is.
    private func isOpenInPane(_ id: Int) -> Bool { showsPane && routing.openID == id }

    /// The Journal's row: tap to expand a long one (or open it); swipe right for Actions, left to Open.
    private func row(_ entry: EntrySummary, showsDate: Bool = true) -> some View {
        TimelineEntryRow(entry: entry, showsDate: showsDate, isExpanded: expanded.contains(entry.id), actions: actions,
                         onExpand: {
                             // Beside the pane, a tap reads the whole entry there rather than unfolding it here.
                             if showsPane { open(EntryRoute(id: entry.id)) } else { withAnimation(.snappy(duration: 0.25)) { _ = expanded.insert(entry.id) } }
                         },
                         onOpen: { open(EntryRoute(id: entry.id)) })
            .entryRowMenu(entry, actions: actions) { open(EntryRoute(id: entry.id)) }
    }
}

extension TodaySummary {
    /// Today lists an entry: today's own, or one from the look back under it.
    var hasEntryToOpen: Bool {
        entry != nil || !onThisDay.isEmpty || (onThisDayAvailable && throwback != nil)
    }
}

private extension Color {
    /// Behind the row whose entry is open in the pane, as on the Journal.
    static var openInPane: Color { accentColor.opacity(0.1) }
}

private extension View {
    /// On This Day's and Throwback's title: room above it, little below, so the first entry's
    /// date follows close behind.
    func sectionTitleRow(bottom: CGFloat = 2) -> some View {
        plainRow()
            .listRowInsets(EdgeInsets(top: 23, leading: 20, bottom: bottom, trailing: 20))
    }

    /// A list row that's just page content: no separator, no row background.
    func plainRow() -> some View {
        listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// A row's background with a line along its bottom, edge to edge, in the list's separator
/// color: the line between On This Day's memories.
private struct MemoryDivider: View {
    let shown: Bool
    /// This memory is open in the pane beside Today.
    let isOpen: Bool
    var body: some View {
        (isOpen ? Color.openInPane : .clear).overlay(alignment: .bottom) {
            if shown {
                Rectangle()
                    .fill(Color(uiColor: .separator))
                    .frame(height: 1) // as thick as the Journal's separators
            }
        }
    }
}

/// The last five days as a row of marks, oldest first and today's last. A written day is
/// filled; a day with no entry is an open ring in the same color. Up to five and no further:
/// nothing to lose that can't be had back within the week. The widget draws the same row, and
/// Stats' grid of days uses the same marks.
struct LastFiveDays: View {
    let days: [Bool]
    var size: CGFloat = 8

    var body: some View {
        HStack(spacing: size * 0.6) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, written in
                Group {
                    if written {
                        Circle().fill(.tint)
                    } else {
                        Circle().strokeBorder(.tint, lineWidth: 1.5)
                    }
                }
                .frame(width: size, height: size)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.sentence(days))
    }

    /// "3 of the last 5 days have entries."
    static func sentence(_ days: [Bool]) -> String {
        let written = days.filter { $0 }.count
        switch written {
        case 0: return "None of the last \(days.count) days have entries."
        case days.count: return "All of the last \(days.count) days have entries."
        default: return "\(written) of the last \(days.count) days \(written == 1 ? "has an entry" : "have entries")."
        }
    }
}

private struct SectionTitle: View {
    let title: String
    var icon: String?

    init(_ title: String, icon: String? = nil) {
        self.title = title
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 8) {
            if let icon {
                // Light grey: a label's icon, not a button (Today's other icons are tappable).
                appIcon(icon)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.system(.title3, design: .serif, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// The Paper card behind Today's Entry, the same as the prompt box's.
private struct TodayCard: View {
    /// Today's entry is open in the pane beside it.
    let isOpen: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 16)
            .fill(Color("Paper"))
            .overlay(RoundedRectangle(cornerRadius: 16).fill(isOpen ? Color.openInPane : .clear))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary))
            // Inset like the prompt box, which sits within the list's margins.
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 10)
    }
}

/// The circle a navigation bar gives its buttons (glass, where there is glass), for a button of
/// the same standing that isn't in a bar.
private struct ToolbarCircle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: .circle)
        } else {
            content
                .background(Color(uiColor: .secondarySystemBackground), in: .circle)
                .shadow(color: .black.opacity(0.08), radius: 4, y: 1)
        }
    }
}

private extension View {
    /// A Write button held, when the writer has a template: `write` opens the composer on it.
    /// Without a template a hold is just a tap. (`held` tells the button's own tap, which
    /// follows the hold, to do nothing.)
    func writesWithTemplate(held: Binding<Bool>, write: @escaping () -> Void) -> some View {
        simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
            guard EntryTemplate.preferred != nil else { return }
            held.wrappedValue = true
            HoldHaptic.play()
            write()
        })
        .accessibilityAction(named: "Write with Template") {
            if EntryTemplate.preferred != nil { write() }
        }
    }
}
