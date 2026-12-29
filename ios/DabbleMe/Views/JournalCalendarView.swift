import SwiftUI

/// Journal > Calendar: a month at a time, as the web's on a phone. A day with an entry is filled in,
/// with its photo when it has one, and opens it; a day gone by without one opens the composer on it.
/// The arrows or a swipe turn the month, and its name opens the years and months there are.
struct JournalCalendarView: View {
    /// Changes each time its pill is tapped: the calendar turns to this month.
    let showsToday: Int
    let open: (EntryRoute) -> Void
    /// Reads the month in Entries.
    let read: (JournalFilter) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The month showing ("2026-07"); nil until it's turned, which is this one.
    @State private var turnedTo: String?
    /// Counts the turns to a month further off than the next: each is a new row of months, opening
    /// there. (Told to go that far, the one there was keeps its old idea of where it is, and undoes
    /// the next turn.)
    @State private var jumps = 0
    @State private var choosing = false
    @State private var page = CGSize.zero
    /// Months that couldn't be loaded.
    @State private var failed: Set<String> = []
    @State private var tries = 0
    /// Photos already asked for ahead of their month showing.
    @State private var warmed: Set<URL> = []

    private var today: JournalDay { model.today?.day ?? JournalDay(localDate: .now) }
    /// (Within the months there are: its first entry deleted, the journal starts later.)
    private var key: String {
        guard let turnedTo, let first = keys.first, let last = keys.last else { return today.monthKey }
        return min(max(turnedTo, first), last)
    }
    private var keys: [String] { CalendarMonths.keys(months: model.months, today: today) }

    var body: some View {
        let keys = keys
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(keys)
                weekdays
                pager(keys)
                footer
            }
            .frame(maxWidth: 480)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize) // nothing to read down to, so the pills stay
        .background(Color(.systemBackground))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { page = $0 }
        .onChange(of: showsToday) { turn(to: today.monthKey) }
        .task(id: Need(key: key, isStale: model.isStale(key), isMissing: entries(in: key) == nil, isReady: model.hasLoaded, tries: tries)) { await load() }
    }

    // MARK: - The month's name and its arrows

    private func header(_ keys: [String]) -> some View {
        let place = keys.firstIndex(of: key)
        return HStack(spacing: 0) {
            Button { choosing = true } label: {
                HStack(spacing: 6) {
                    Text(title(key)).font(.title3.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(.tint)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(model.months.isEmpty)
            .accessibilityLabel(title(key))
            .accessibilityHint("Chooses a year or month")
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("CalendarMonth")
            .popover(isPresented: $choosing, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { chooser }
            Spacer(minLength: 8)
            arrow("slab-angle-left", "Previous month", to: place.flatMap { $0 > 0 ? keys[$0 - 1] : nil })
            arrow("slab-angle-right", "Next month", to: place.flatMap { $0 + 1 < keys.count ? keys[$0 + 1] : nil })
        }
        .padding(.leading, 12) // in line with the first of the Journal's views, over it
        .padding(.trailing, 4)
    }

    private func arrow(_ icon: String, _ name: String, to key: String?) -> some View {
        Button { if let key { turn(to: key, beside: true) } } label: {
            appIcon(icon)
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
                .foregroundStyle(.tint)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(key == nil ? 0.35 : 1)
        .disabled(key == nil)
        .accessibilityLabel(key.map { "\(name), \(title($0))" } ?? name)
    }

    /// The filter's list, without All Entries: here it turns the calendar.
    private var chooser: some View {
        let month = model.months.first { $0.key == key }
        let shown = JournalFilter(year: Int(key.prefix(4)) ?? today.yearNumber, month: month?.month ?? Int(key.suffix(2)))
        return JournalFilterList(choices: JournalFilter.choices(months: model.months, chosen: shown, thisYear: today.yearNumber).filter { $0.filter != nil },
                                 chosen: shown, width: min(page.width - 56, 380), maxHeight: page.height * 0.7) { picked in
            choosing = false
            if let picked, let key = CalendarMonths.key(for: picked, from: key, months: model.months) { turn(to: key) }
        }
        .presentationCompactAdaptation(.popover)
        .presentationBackground(Color(.systemBackground)) // solid: the page showing through smudges the words
    }

    /// `beside`: to the month next to this one, which slides over. Further than that, it's just there.
    private func turn(to key: String, beside: Bool = false) {
        if beside, !reduceMotion {
            withAnimation(.snappy(duration: 0.3)) { turnedTo = key }
        } else {
            turnedTo = key
            jumps += 1
        }
    }

    private func title(_ key: String) -> String { JournalDay(key + "-01")?.monthTitle ?? key }

    // MARK: - The days

    /// The days' letters, from the reader's own first day of the week.
    private var weekdays: some View {
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        let first = Calendar.current.firstWeekday - 1
        return HStack(spacing: 0) {
            ForEach(Array((symbols[first...] + symbols[..<first]).enumerated()), id: \.offset) { _, letter in
                Text(letter)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, CalendarMonthGrid.side)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .accessibilityHidden(true)
    }

    private func pager(_ keys: [String]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 0) {
                ForEach(keys, id: \.self) { key in
                    CalendarMonthGrid(first: JournalDay(key + "-01") ?? today, today: today, entries: entries(in: key), open: open,
                                      write: model.me?.canWrite == false ? nil : { model.composingDay = StatsDay(day: $0, over: .calendar) })
                        .containerRelativeFrame(.horizontal)
                        .accessibilityHidden(key != self.key) // the months either side are there, out of sight
                }
            }
            .scrollTargetLayout()
        }
        .id(jumps)
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: Binding(get: { key }, set: { if let key = $0 { turnedTo = key } }))
        // Six weeks' room, whatever the month needs, so nothing under it moves as it turns.
        .frame(height: CalendarMonthGrid.height)
    }

    /// A month's entries by day; nil while they aren't known.
    private func entries(in key: String) -> [String: EntrySummary]? {
        guard model.hasLoaded else { return nil }
        guard model.months.contains(where: { $0.key == key }) else { return [:] }
        guard let entries = model.calendarEntries(in: key) else { return nil }
        return Dictionary(entries.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Under the days

    @ViewBuilder
    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !model.hasLoaded, let error = model.timelineError {
                Text(error).foregroundStyle(.secondary)
                link("Try Again") { Task { await model.refresh() } }
            } else if failed.contains(key), entries(in: key) == nil {
                Text("Couldn't load this month.").foregroundStyle(.secondary)
                link("Try Again") { tries += 1 }
            } else {
                Text(model.me?.canWrite == false ? "Filled days have an entry. Tap one to read it."
                                                 : "Filled days have an entry. Tap an empty day to write one.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Beside each other where they fit.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { links }
                VStack(alignment: .leading, spacing: 0) { links }
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .padding(.top, 12)
    }

    @ViewBuilder
    private var links: some View {
        if let month = model.months.first(where: { $0.key == key }) {
            link("Read \(title(key))") { read(JournalFilter(year: month.year, month: month.month)) }
        }
        if key != today.monthKey {
            link("Go to This Month") { turn(to: today.monthKey) }
        }
    }

    private func link(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name)
                .fontWeight(.semibold)
                .foregroundStyle(.tint)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Loading

    /// When to load: another month, or entries that have changed since.
    private struct Need: Hashable {
        let key: String
        let isStale: Bool
        let isMissing: Bool
        let isReady: Bool
        let tries: Int
    }

    /// The month showing, then the ones either side of it, with their photos.
    private func load() async {
        guard model.hasLoaded else { return }
        let key = key
        failed.remove(key)
        await fetch(key)
        guard !Task.isCancelled else { return }
        if entries(in: key) == nil { failed.insert(key) }
        let keys = keys
        guard let place = keys.firstIndex(of: key) else { return }
        let near = [place - 1, place + 1].filter(keys.indices.contains).map { keys[$0] }
        for key in near { await fetch(key) }
        for key in near { await warmPhotos(of: key) }
    }

    /// Through to its end even when the month's turned again meanwhile, so coming back finds it. One
    /// already on its way (for the timeline, say) is waited for.
    private func fetch(_ key: String) async {
        while model.isLoading(key), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        guard !Task.isCancelled else { return }
        await Task { await model.loadMonth(key) }.value
    }

    /// Into the cache the days' photos come from.
    private func warmPhotos(of key: String) async {
        let photos = (entries(in: key) ?? [:]).values.compactMap(\.calendarPhoto).filter { !warmed.contains($0) }
        await withTaskGroup(of: URL?.self) { group in
            for photo in photos { group.addTask { (try? await URLSession.shared.data(from: photo)).map { _ in photo } } }
            for await photo in group { if let photo { warmed.insert(photo) } }
        }
    }
}

extension AppModel {
    /// A month's entries for a calendar's days; nil while they aren't loaded.
    func calendarEntries(in key: String) -> [EntrySummary]? {
        #if DEBUG
        // -DabbleDebugGridPhotos YES: on stand-in photos, as in Photos.
        if UserDefaults.standard.bool(forKey: "DabbleDebugGridPhotos") { return monthEntries[key]?.map(\.withStandInPhoto) }
        #endif
        return monthEntries[key]
    }
}

extension EntrySummary {
    /// The day's photo for its circle, at a size the lists already ask for (each new size of a
    /// photo is another one for the server to make).
    var calendarPhoto: URL? { imageProcessing ? nil : thumbnailURL(width: 300, height: 300) }
}

/// One month's days, in weeks.
private struct CalendarMonthGrid: View {
    let first: JournalDay
    let today: JournalDay
    /// Nil while they aren't known: the days show, and none can be tapped.
    let entries: [String: EntrySummary]?
    let open: (EntryRoute) -> Void
    let write: ((JournalDay) -> Void)?

    static let side: CGFloat = 6
    static let rowHeight: CGFloat = 52
    static let height = rowHeight * 6

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(JournalYears.weeks(ofMonth: first).enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                        Group {
                            if let day { cell(day) } else { Color.clear.accessibilityHidden(true) }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: Self.rowHeight)
                    }
                }
            }
        }
        .padding(.horizontal, Self.side)
        .opacity(entries == nil ? 0.5 : 1)
    }

    private func cell(_ day: JournalDay) -> some View {
        let entry = entries?[day.iso]
        let isAhead = entry == nil && day > today
        return Button {
            if let entry { open(EntryRoute(id: entry.id)) } else { write?(day) }
        } label: {
            CalendarDay(day: day, isWritten: entry != nil, photo: entry?.calendarPhoto, isToday: day == today, isAhead: isAhead)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(entries == nil || isAhead || (entry == nil && write == nil))
        .accessibilityLabel(label(day, entry))
        .accessibilityHint(entry == nil && !isAhead && write != nil ? "Starts an entry" : "")
        .accessibilityIdentifier("CalendarDay-\(day.iso)")
    }

    /// "July 4, entry with photo"
    private func label(_ day: JournalDay, _ entry: EntrySummary?) -> String {
        var parts = [day.formatted(.dateTime.month(.wide).day())]
        if day == today { parts.append("today") }
        if let entry { parts.append(entry.imageUrl != nil ? "entry with photo" : "entry") }
        return parts.joined(separator: ", ")
    }
}

/// A day's circle: its photo, darkened under a white number; olive with an entry and no photo (or
/// while the photo's on its way, or if it can't be had); a ring for today. Also the days of the
/// small calendar on Today (`MonthAndYear`).
struct CalendarDay: View {
    let day: JournalDay
    let isWritten: Bool
    let photo: URL?
    let isToday: Bool
    let isAhead: Bool
    var size: CGFloat = 46
    var font = Font.body

    var body: some View {
        ZStack {
            if isWritten { filling }
            if isToday { Circle().strokeBorder(.tint, lineWidth: 2) }
            if !isWritten || photo == nil { number(isWritten ? Color("OnAccent") : nil) }
        }
        .frame(maxWidth: size, maxHeight: size)
        .aspectRatio(1, contentMode: .fit)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // as large as two digits fit
    }

    /// Today's is a little smaller, clear of its ring.
    private var filling: some View {
        Circle().fill(.tint)
            .overlay {
                if let photo {
                    AsyncImage(url: photo) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                                .overlay(Color.black.opacity(0.5))
                                .overlay { number(.white).shadow(color: .black, radius: 2) }
                        } else {
                            number(Color("OnAccent"))
                        }
                    }
                }
            }
            .clipShape(.circle)
            .padding(isToday ? (size / 12).rounded() : 0)
    }

    private func number(_ color: Color?) -> some View {
        Text(day.dayNumber)
            .font(font.weight(isWritten ? .bold : isToday ? .semibold : .regular))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .foregroundStyle(color.map { AnyShapeStyle($0) } ?? (isAhead ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)))
            .padding(.horizontal, (size * 0.15).rounded())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
