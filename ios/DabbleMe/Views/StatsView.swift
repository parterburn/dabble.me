import Charts
import SwiftUI

/// Journal > Stats: the whole journal's totals in tiles, then one year at a time (this year, or
/// another picked from the year's menu): its writing days, entries per month and hashtags. Counts
/// only, but for a day held down in the grid, which shows that day's entry.
struct StatsView: View {
    /// Another of the Journal's views (the Entries and Photos tiles open theirs).
    var show: (JournalMode) -> Void = { _ in }
    @Environment(AppModel.self) private var model
    @State private var stats: JournalStats?
    @State private var error: String?
    /// The year everything under the tiles is about; nil is this year. Here so the Streak tile can
    /// turn it to its year.
    @State private var year: Int?
    /// The dots were tapped: this year's grid zooms in on the last five days (it sets this back).
    @State private var focusLastDays = false

    fileprivate typealias Anchor = StatsAnchor

    var body: some View {
        Group {
            if let stats {
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        // In its season (November to January): the year's Rewind, or what it takes.
                        RewindCard(stats: stats, today: model.today?.day ?? JournalDay(localDate: .now))
                        // The dots from Today's corner (and the widget), at the right as they were there,
                        // with what they say beside them: under the Rewind's card, over the tiles.
                        // (Not with none of the five written: Today doesn't show them then either.)
                        // Tapped, they turn to this year and zoom its grid in on those five days.
                        if let days = model.lastFiveDays, days.contains(true) {
                            Button {
                                year = nil
                                focusLastDays = true
                                withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(Anchor.year, anchor: .top) }
                            } label: {
                                HStack(spacing: 10) {
                                    Text(LastFiveDays.sentence(days))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    LastFiveDays(days: days, size: 9)
                                        .accessibilityHidden(true)
                                }
                                .padding(.vertical, 6) // a taller target than the dots alone
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.trailing, 4)
                            // Close between the two: a caption, not a section.
                            .padding(.top, -16)
                            .padding(.bottom, -20)
                            .accessibilityHint("Shows them in this year's days")
                            .accessibilityIdentifier("StatsLastFiveDays")
                        }
                        tiles(stats) { anchor in
                            withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(anchor, anchor: .top) }
                        }
                        if showsOverview(stats) {
                            StatsOverview(stats: stats, today: model.today?.day ?? JournalDay(localDate: .now))
                        }
                        YearSection(stats: stats, today: model.today?.day ?? JournalDay(localDate: .now), picked: $year,
                                    focusLastDays: $focusLastDays,
                                    write: model.me?.canWrite == false ? nil : { model.composingDay = StatsDay(day: $0) })
                        if !showsOverview(stats) { footer(stats) } // the overview says these
                    }
                    .padding()
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                }
                }
            } else if let error {
                ContentUnavailableView {
                    Label("Couldn't load your stats", icon: "slab-chart-bar")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { Task { await load() } }
                }
            } else {
                ProgressView()
            }
        }
        .refreshDots { await load() }
        .task { if stats == nil { await load() } }
        // An entry written, changed or deleted anywhere in the app (Stats may be sitting open
        // behind another tab): the numbers are counted again after it.
        .onChange(of: model.entriesChanged) { Task { await load() } }
    }

    /// Something to ask Claude or ChatGPT with the Dabble Me connector on, about the year shown.
    static func sentimentPrompt(year: Int) -> String {
        "Using my Dabble Me journal, do a sentiment analysis of my entries from \(year): how my mood trended month by month, what lifted it and what weighed on it, and the people, places and themes that show up when I'm at my best."
    }

    /// Each tile goes to what it counts: the Journal, the Photos, the streak's year in the year
    /// card below, and (for words, which aren't counted one by one) the hashtags.
    private func tiles(_ stats: JournalStats, scrollTo: @escaping (Anchor) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            StatTile(value: stats.totalEntries.formatted(), label: stats.totalEntries == 1 ? "Entry" : "Entries", icon: "slab-book",
                     hint: "Opens your journal") { show(.list) }
            StatTile(value: stats.photoEntries.formatted(), label: "Photos", icon: "slab-images",
                     hint: "Opens your photos") { show(.photos) }
            // The longest streak, with the year it was in ("Streak • 2024"). The year's own entries
            // are beside the year below.
            StatTile(value: days(stats.longestStreak), label: stats.longestStreakYear.map { "Streak • \(String($0))" } ?? "Longest Streak",
                     icon: "slab-fire", hint: "Shows that year") {
                if let streakYear = stats.longestStreakYear {
                    year = streakYear == Int((model.today?.day ?? JournalDay(localDate: .now)).year) ? nil : streakYear
                }
                scrollTo(.year)
            }
            StatTile(value: stats.totalWords.formatted(.number.notation(.compactName)), label: "Words", icon: "slab-language",
                     hint: stats.topHashtags.isEmpty ? nil : "Shows your top hashtags",
                     action: stats.topHashtags.isEmpty ? nil : { scrollTo(.hashtags) })
        }
    }

    /// With Apple Intelligence on and a few entries to go on, an overview under the tiles.
    private func showsOverview(_ stats: JournalStats) -> Bool {
        stats.totalEntries >= 5 && JournalIntelligence.isEnabled(for: model.me)
    }

    @ViewBuilder
    private func footer(_ stats: JournalStats) -> some View {
        let parts = [
            stats.firstEntryDay.map { "Writing since \($0.formatted(.dateTime.month(.wide).year()))" },
            stats.busiestWeekday.map { "Most often on \($0)s" },
        ].compactMap { $0 }
        if !parts.isEmpty {
            Text(parts.joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }

    private func days(_ count: Int) -> String {
        count == 1 ? "1 day" : "\(count.formatted()) days"
    }

    private func load() async {
        do {
            stats = try await model.stats()
            error = nil
        } catch is CancellationError {
        } catch {
            if stats == nil { self.error = error.localizedDescription }
        }
    }
}

/// A few sentences on the stats, written on the device from the numbers alone (no entry text),
/// once a day (kept for that day, and redone if the entry count changes). In a well with a
/// minimum height, so the page doesn't jump when it arrives. Cut to three lines; tapped, it opens
/// in full in a sheet with questions to ask about the stats (`StatsAskSheet`).
private struct StatsOverview: View {
    let stats: JournalStats
    let today: JournalDay
    @Environment(AppModel.self) private var model
    @AppStorage("ai.stats.key") private var savedKey = ""
    @AppStorage("ai.stats.text") private var savedText = ""
    @State private var failed = false
    @State private var asking: StatsAsk?

    private var key: String { "2|\(today.iso)|\(stats.totalEntries)|\(stats.totalWords)" }
    /// (One kept from before overviews were given their capital gets it here.)
    private var text: String? { savedKey == key && !savedText.isEmpty ? JournalIntelligence.capitalizingFirst(savedText) : nil }
    /// What shows if the model can't write one: the plainest facts, as before.
    private var fallback: String { JournalIntelligence.statsFacts(stats, today: today).prefix(3).joined(separator: " ") }

    var body: some View {
        let shown = text ?? (failed ? fallback : nil)
        Button {
            asking = StatsAsk(hashtags: stats.topHashtags.map(\.tag)) { [model] in try await model.statsHistory() }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Overview", icon: "slab-sparkles")
                        .font(.caption.weight(.semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(.tint)
                    Spacer()
                    if shown != nil {
                        Text("Ask")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                        appIcon("slab-angle-right")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 10, height: 10)
                            .foregroundStyle(.tint)
                    }
                }
                if let shown {
                    // Three lines and an ellipsis: the rest is a tap away.
                    Text(shown)
                        .font(.system(.callout, design: .serif))
                        .lineSpacing(3)
                        .lineLimit(3)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                        .transition(.opacity)
                        .accessibilityIdentifier("StatsOverview")
                } else {
                    Text("A few sentences about how and when you write, from the numbers on this page, are being written on your device now.")
                        .font(.system(.callout, design: .serif))
                        .lineSpacing(3)
                        .lineLimit(3)
                        .redacted(reason: .placeholder)
                        .accessibilityLabel("Writing an overview of your stats")
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
            .background(Color("Paper"), in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(shown == nil)
        .accessibilityHint("Opens the overview in full, with questions to ask about your stats")
        .animation(.easeOut(duration: 0.25), value: text)
        .sheet(item: $asking) { ask in
            StatsAskSheet(overview: shown ?? fallback, samples: StatsSample.all(topHashtag: stats.topHashtags.first?.tag), ask: ask)
        }
        .task(id: key) {
            guard text == nil else { return }
            failed = false
            do {
                let written = try await JournalIntelligence.statsOverview(facts: JournalIntelligence.statsFacts(stats, today: today))
                savedText = written
                savedKey = key
            } catch is CancellationError {
            } catch {
                failed = true
            }
        }
    }
}

/// What a Stats tile can scroll to.
fileprivate enum StatsAnchor { case year, hashtags }

/// Everything in Stats that's about one year, under that year's menu: its days in a grid (tap a
/// written day to read it; hold any day for a look at its entry, or to write one), its entries
/// per month, its hashtags and a prompt for an AI connector. This year until another's picked;
/// an earlier year's numbers are loaded as it is.
private struct YearSection: View {
    let stats: JournalStats
    let today: JournalDay
    /// The year shown; nil is this year.
    @Binding var picked: Int?
    /// Set when the dots are tapped: this year's grid zooms in on the last five days.
    @Binding var focusLastDays: Bool
    /// Writes an entry for a day that has none (nil for someone who can't write in the app).
    var write: ((JournalDay) -> Void)?
    @Environment(AppModel.self) private var model
    /// The years loaded: their days, and their hashtags.
    @State private var loaded: [Int: YearDays] = [:]
    @State private var failed: Int?

    private var thisYear: Int { Int(today.year) ?? 0 }
    private var year: Int { picked ?? thisYear }
    /// From the first entry's year to this one, newest first.
    private var years: [Int] {
        let first = min(stats.firstEntryDay.flatMap { Int($0.year) } ?? thisYear, thisYear)
        return Array((first...thisYear).reversed())
    }
    /// The year's days with an entry, or nil while an earlier year's are loading. This year's
    /// come with the stats.
    private var days: Set<String>? {
        year == thisYear ? Set(stats.writingDays.filter { $0.hasPrefix("\(today.year)-") }) : loaded[year].map { Set($0.days) }
    }
    /// January to December of the year, counted from its days.
    private var months: [MonthCount] {
        var counts = [Int](repeating: 0, count: 12)
        for day in days ?? [] {
            if let month = Int(day.dropFirst(5).prefix(2)), (1...12).contains(month) { counts[month - 1] += 1 }
        }
        return counts.enumerated().map { MonthCount(year: year, month: $0.offset + 1, count: $0.element) }
    }
    /// The year's hashtags; this year's are the past twelve months' until its own arrive (and
    /// stay so with an older server).
    private var hashtags: [HashtagCount] {
        loaded[year]?.topHashtags ?? (year == thisYear ? stats.topHashtags : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    title
                    Spacer(minLength: 8)
                    summary
                }
                // A written day opens its entry in full, over Stats (Back comes back here).
                WritingHeatmap(year: year, days: days ?? [], photos: loaded[year]?.photos ?? [:], today: today, onSelect: { day in
                    model.openDay(day, over: .stats)
                }, onWrite: write, focusLastDays: year == thisYear ? $focusLastDays : .constant(false))
                .id(year) // each year opens at its newest weeks
                if failed == year {
                    Text("Couldn't load \(String(year)).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .id(StatsAnchor.year)
            StatsCard(title: "Entries per Month") {
                MonthBars(months: months)
            }
            if !hashtags.isEmpty {
                StatsCard(title: year == thisYear ? "Top Hashtags This Year" : "Top Hashtags in \(String(year))") {
                    HashtagBars(hashtags: hashtags, canSearch: model.me?.canSearch == true) { tag in
                        model.search(hashtag: tag)
                    }
                }
                .id(StatsAnchor.hashtags)
            }
            if let connectors = model.me?.aiConnectors {
                ConnectorCallout(
                    title: "Sentiment analysis",
                    message: "Analyze your writing in \(String(year)) with the Claude or ChatGPT plugin.",
                    guide: connectors.guideUrl,
                    prompt: StatsView.sentimentPrompt(year: year)
                )
            }
        }
        .task(id: "\(year)|\(stats.totalEntries)") { await load(year) }
    }

    private func menuTitle(_ year: Int) -> String {
        guard let count = stats.entriesByYear?.first(where: { $0.year == year })?.count ?? (stats.entriesByYear == nil ? nil : 0) else { return String(year) }
        return "\(year) • \(count == 1 ? "1 entry" : "\(count.formatted()) entries")"
    }

    /// The year, large, in a pill with a chevron: the menu that turns the whole section to another.
    @ViewBuilder
    private var title: some View {
        if years.count > 1 {
            Menu {
                Picker("Year", selection: Binding(get: { year }, set: { picked = $0 == thisYear ? nil : $0 })) {
                    // In the menu, each year with its entries ("2026 • 23 entries"); the pill shows
                    // the year alone.
                    ForEach(years, id: \.self) { Text(menuTitle($0)).tag($0) }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(String(year))
                        .font(.system(.title2, design: .serif, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    appIcon("slab-angle-down")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 12, height: 12)
                        .foregroundStyle(.tint)
                }
                .padding(.leading, 14)
                .padding(.trailing, 12)
                .padding(.vertical, 7)
                .background(Color.secondary.opacity(0.1), in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain) // the year's own black, not the tint
            .accessibilityLabel("Year, \(String(year))")
            .accessibilityHint("Chooses another year")
        } else {
            Text(String(year))
                .font(.system(.title2, design: .serif, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// "37 entries • 11% of days": the year's entries, and the share of its days with one (for
    /// this year, of the days so far, today included).
    @ViewBuilder
    private var summary: some View {
        if let days {
            let entries = year == thisYear ? max(stats.entriesThisYear, days.count) : days.count
            Text("\(entries == 1 ? "1 entry" : "\(entries.formatted()) entries") • \(Self.percent(days.count, of: dayCount))% of days")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityIdentifier("StatsYearSummary")
        } else if failed != year {
            TypingDots(size: .small)
        }
    }

    /// The year's days: all of them for a finished year, those up to today for this one.
    private var dayCount: Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        if year == thisYear { return calendar.ordinality(of: .day, in: .year, for: today.date) ?? 1 }
        return calendar.range(of: .day, in: .year, for: JournalDay("\(year)-06-01")?.date ?? today.date)?.count ?? 365
    }

    /// 100 only for the whole of it; never 0 once there's any.
    static func percent(_ written: Int, of total: Int) -> Int {
        guard written > 0, total > 0 else { return 0 }
        if written >= total { return 100 }
        return min(max(Int((Double(written) * 100 / Double(total)).rounded()), 1), 99)
    }

    /// This year's too: its days come with the stats, but its hashtags (the calendar year's) don't.
    private func load(_ year: Int) async {
        failed = nil
        do {
            loaded[year] = try await model.statsYear(year)
        } catch is CancellationError {
        } catch {
            if year != thisYear, loaded[year] == nil { failed = year }
        }
    }
}

private struct StatsCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content
        }
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    let icon: String
    var hint: String?
    /// Where a tap goes (nowhere, for a tile with nothing to show).
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) { tile }
                .buttonStyle(.plain)
                .accessibilityHint(hint ?? "")
        } else {
            tile
        }
    }

    private var tile: some View {
        // The icon beside the number (not above it), in light grey.
        HStack(alignment: .center, spacing: 10) {
            appIcon(icon)
                .resizable()
                .scaledToFit()
                .frame(width: 20, height: 20)
                .foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.system(.title, design: .serif, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(label)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 14))
        .contentShape(.rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

/// A calendar year of days as week columns (Sunday on top), like a contribution graph and the
/// web's. This year's days still to come are outlines only, so the grid shows how much of the year is
/// left, and it opens with today a few weeks from its right edge. Hold a day for a preview of its
/// entry, or (a day gone by without one) to write it. Month names along the top, Mon / Wed / Fri down the side. Pinch to make the
/// squares bigger (easier to tap a day) or smaller (more of the year at once); the size is kept.
private struct WritingHeatmap: View {
    let year: Int
    let days: Set<String>
    /// The days with a photo (YYYY-MM-DD) and its address: each shows as a thumbnail in its square.
    var photos: [String: String] = [:]
    let today: JournalDay
    /// A day with an entry was tapped.
    let onSelect: (JournalDay) -> Void
    /// Writes an entry for a day held down that has none (nil: not offered).
    var onWrite: ((JournalDay) -> Void)?
    /// Set from the dots in Stats: zoom all the way in with today's week at the right edge, so
    /// the last five days are in view. Set back once done.
    @Binding var focusLastDays: Bool

    @AppStorage("stats.heatmapCell") private var cellSize: Double = 13
    @State private var pinchStart: Double?
    /// Zoomed in from the dots: today's week rests at the right edge (no weeks ahead) until a pinch.
    @State private var focused = false
    @Environment(AppModel.self) private var model
    private static let sizes = 9.0...32.0
    private let labelRow: CGFloat = 16

    private var cell: CGFloat { CGFloat(cellSize) }
    private var gap: CGFloat { max(3, (cell * 0.25).rounded()) }

    private var weeks: [[JournalDay?]] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let last = calendar.date(from: DateComponents(year: year, month: 12, day: 31)) else { return [] }
        let end = last
        // Start each column on a Sunday.
        let weekday = calendar.component(.weekday, from: start)
        guard let firstSunday = calendar.date(byAdding: .day, value: -(weekday - 1), to: start) else { return [] }
        var weeks: [[JournalDay?]] = []
        var day = firstSunday
        while day <= end {
            var week: [JournalDay?] = []
            for _ in 0..<7 {
                week.append(day >= start && day <= end ? JournalDay(localDate: day, calendar: calendar) : nil)
                day = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            }
            weeks.append(week)
        }
        return weeks
    }

    /// "JAN" over the first column of each month (the year is the card's title).
    private func monthLabels(_ weeks: [[JournalDay?]]) -> [String?] {
        let months = weeks.map { week in week.compactMap { $0 }.first.map { String($0.iso.prefix(7)) } } // "2025-11"
        return months.indices.map { index in
            guard let month = months[index] else { return nil }
            if index == 0 {
                // Skip a sliver of a month at the start: its label would run into the next one.
                return months.prefix(3).allSatisfy { $0 == month } ? monthName(month) : nil
            }
            return months[index - 1] == month ? nil : monthName(month)
        }
    }

    private func monthName(_ key: String) -> String? {
        let parts = key.split(separator: "-")
        guard parts.count == 2, let index = Int(parts[1]), (1...12).contains(index) else { return nil }
        return Calendar.current.shortMonthSymbols[index - 1].uppercased() // the reader's language
    }

    var body: some View {
        let weeks = weeks
        HStack(alignment: .top, spacing: 6) {
            weekdayLabels
            ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: gap) {
                        ForEach(Array(monthLabels(weeks).enumerated()), id: \.offset) { _, label in
                            Text(label ?? "")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .fixedSize()
                                .frame(width: cell, height: labelRow, alignment: .leading)
                        }
                    }
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(Array(weeks.enumerated()), id: \.offset) { column, week in
                            VStack(spacing: gap) {
                                ForEach(0..<7, id: \.self) { index in
                                    RoundedRectangle(cornerRadius: cell * 0.23)
                                        .fill(fill(for: week[index]))
                                        .overlay {
                                            // Days still to come: an outline in the grey of a day
                                            // gone by unwritten, with nothing in it.
                                            if let day = week[index], day > today {
                                                RoundedRectangle(cornerRadius: cell * 0.23)
                                                    .strokeBorder(Color.secondary.opacity(0.22), lineWidth: 1)
                                            }
                                        }
                                        // A day with a photo: the photo, tiny (pinch for more of it).
                                        .overlay {
                                            if let day = week[index], let url = EntrySummary.thumbnailURL(photos[day.iso], width: 96) {
                                                AsyncImage(url: url) { image in
                                                    image.resizable().scaledToFill()
                                                } placeholder: {
                                                    Color.clear
                                                }
                                                .frame(width: cell, height: cell)
                                                .clipShape(.rect(cornerRadius: cell * 0.23))
                                                .allowsHitTesting(false)
                                            }
                                        }
                                        .frame(width: cell, height: cell)
                                        .modifier(HeldSquare(day: week[index], days: days, today: today, reach: gap / 2,
                                                             model: model, open: onSelect, write: onWrite))
                                }
                            }
                            .id(column)
                        }
                    }
                    // One tap handler for the grid: the squares are small, so a tap a little off a
                    // written day (on an empty neighbor or a gap) still opens the nearest one.
                    .contentShape(.rect)
                    .gesture(SpatialTapGesture().onEnded { tap in
                        if let day = writtenDay(near: tap.location, in: weeks) { onSelect(day) }
                    })
                }
                .padding(.vertical, 2)
            }
            .defaultScrollAnchor(.trailing)
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(restingColumn(in: weeks), anchor: .trailing) }
            // Resizing keeps the same weeks in view (otherwise it jumps to the year's start).
            .onChange(of: cellSize) { proxy.scrollTo(restingColumn(in: weeks), anchor: .trailing) }
            // Initial too: a year picked away from this one comes back as a new grid with it set.
            .onChange(of: focusLastDays, initial: true) {
                guard focusLastDays else { return }
                focusLastDays = false
                focused = true
                withAnimation(.snappy(duration: 0.3)) {
                    cellSize = Self.sizes.upperBound
                    proxy.scrollTo(restingColumn(in: weeks), anchor: .trailing)
                }
            }
            }
        }
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    let start = pinchStart ?? cellSize
                    pinchStart = start
                    focused = false
                    cellSize = min(max(start * value.magnification, Self.sizes.lowerBound), Self.sizes.upperBound)
                }
                .onEnded { _ in pinchStart = nil }
        )
        .accessibilityElement()
        .accessibilityLabel("Writing days in \(String(year))")
        .accessibilityValue("\(days.count) days with an entry")
    }

    /// The column at the grid's right edge when it opens: the year's last, or, this year, a few
    /// weeks past today's, so the days written are in view with the start of what's left.
    private func restingColumn(in weeks: [[JournalDay?]]) -> Int {
        guard let current = weeks.firstIndex(where: { $0.contains { $0?.iso == today.iso } }) else { return weeks.count - 1 }
        return min(current + (focused ? 0 : Self.weeksAhead), weeks.count - 1)
    }
    private static let weeksAhead = 4

    /// Mon, Wed and Fri beside their rows, like the web.
    private var weekdayLabels: some View {
        VStack(alignment: .trailing, spacing: gap) {
            ForEach(0..<7, id: \.self) { row in
                Text(row == 1 ? "Mon" : row == 3 ? "Wed" : row == 5 ? "Fri" : "")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .frame(height: cell)
            }
        }
        .padding(.top, labelRow + 4 + 2)
        .accessibilityHidden(true)
    }

    /// The written day under `point`, or else the closest written one within a square of it.
    private func writtenDay(near point: CGPoint, in weeks: [[JournalDay?]]) -> JournalDay? {
        let pitch = cell + gap
        var best: (day: JournalDay, distance: CGFloat)?
        let column = Int(point.x / pitch), row = Int(point.y / pitch)
        for c in (column - 1)...(column + 1) where weeks.indices.contains(c) {
            for r in (row - 1)...(row + 1) where (0..<7).contains(r) {
                guard let day = weeks[c][r], days.contains(day.iso) else { continue }
                let center = CGPoint(x: CGFloat(c) * pitch + cell / 2, y: CGFloat(r) * pitch + cell / 2)
                let distance = hypot(center.x - point.x, center.y - point.y)
                if distance <= pitch * 1.1, distance < (best?.distance ?? .infinity) { best = (day, distance) }
            }
        }
        return best?.day
    }

    private func fill(for day: JournalDay?) -> AnyShapeStyle {
        guard let day else { return AnyShapeStyle(.clear) }
        if days.contains(day.iso) { return AnyShapeStyle(.tint) }
        // Days still to come are empty (outlined, above); the ones that went by unwritten are grey.
        return day > today ? AnyShapeStyle(.clear) : AnyShapeStyle(Color.secondary.opacity(0.14))
    }
}

/// A square of the grid, held down: the day's preview and menu (`dayPreview`), for a day that's
/// been (not one still to come). The hold reaches half a gap past the square, which is small.
private struct HeldSquare: ViewModifier {
    let day: JournalDay?
    let days: Set<String>
    let today: JournalDay
    let reach: CGFloat
    let model: AppModel
    let open: (JournalDay) -> Void
    let write: ((JournalDay) -> Void)?

    func body(content: Content) -> some View {
        if let day, !(day > today) {
            content
                .contentShape(Rectangle().inset(by: -reach))
                .dayPreview(day, isWritten: days.contains(day.iso), model: model, open: { open(day) }, write: write.map { write in { write(day) } })
        } else {
            content
        }
    }
}

/// One bar per month (a single series, so no legend). Tap or drag to read a month: its count over
/// its bar, and its name in full ("March 2025") where the months' initials were.
private struct MonthBars: View {
    let months: [MonthCount]
    @State private var selected: String?

    private var selectedMonth: MonthCount? { months.first { $0.key == selected } }

    var body: some View {
        Chart(months) { month in
            BarMark(x: .value("Month", month.key), y: .value("Entries", month.count), width: .ratio(0.6))
                .clipShape(.rect(topLeadingRadius: 4, topTrailingRadius: 4))
                .foregroundStyle(selected == nil || selected == month.key ? AnyShapeStyle(.tint) : AnyShapeStyle(.tint.opacity(0.35)))
                .annotation(position: .top, spacing: 4) {
                    if selected == month.key {
                        Text(month.count.formatted())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }
        }
        .chartXSelection(value: $selected)
        .chartXAxis {
            AxisMarks(values: months.map(\.key)) { value in
                AxisValueLabel {
                    if let key = value.as(String.self) {
                        // Kept (unseen) while a month is picked, so the chart doesn't change height.
                        Text(JournalDay(key + "-01")?.formatted(.dateTime.month(.narrow)) ?? "")
                            .opacity(selectedMonth == nil ? 1 : 0)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel()
            }
        }
        .overlay(alignment: .bottom) {
            if let selectedMonth {
                Text(selectedMonth.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("StatsSelectedMonth")
            }
        }
        .frame(height: 160)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Entries per month")
        .accessibilityValue(months.map { "\(MonthCount(key: $0.key, count: 0)?.shortTitle ?? $0.key): \($0.count)" }.joined(separator: ", "))
    }
}

private struct HashtagBars: View {
    let hashtags: [HashtagCount]
    let canSearch: Bool
    let onSelect: (String) -> Void

    var body: some View {
        let most = max(hashtags.map(\.count).max() ?? 1, 1)
        VStack(spacing: 10) {
            ForEach(hashtags) { hashtag in
                Button {
                    onSelect(hashtag.tag)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("#\(hashtag.tag)")
                                .foregroundStyle(canSearch ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                            Spacer()
                            Text(hashtag.count.formatted())
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .font(.subheadline)
                        GeometryReader { proxy in
                            Capsule()
                                .fill(.tint.opacity(0.35))
                                .frame(width: max(4, proxy.size.width * CGFloat(hashtag.count) / CGFloat(most)))
                        }
                        .frame(height: 4)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!canSearch)
                .accessibilityLabel("#\(hashtag.tag), \(hashtag.count) entries")
            }
        }
    }
}

/// A day's entries, from Stats → Past Year, in a sheet like A Random Memory: each one whole and
/// scrollable, with Open to go to it in the Journal.
/// A day to write an entry for (`AppModel.composingDay`): the composer's sheet opens on it.
struct StatsDay: Identifiable {
    let day: JournalDay
    /// The entry starts from the writer's template (a held Write button on Today).
    var withTemplate = false
    var id: String { day.iso }
}
