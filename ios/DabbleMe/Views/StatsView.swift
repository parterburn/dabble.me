import Charts
import SwiftUI

/// Journal > Stats: its years as buttons across the top, as on the web, and under them all the
/// years at once or the one picked: its Rewind, its totals in tiles, an overview, its writing days,
/// entries per month and hashtags. Counts only, but for a day held down in a year's grid, which
/// shows that day's entry.
struct StatsView: View {
    /// Another of the Journal's views (the Entries and Photos tiles open theirs).
    var show: (JournalMode) -> Void = { _ in }
    /// Only a year's or a month's entries, in the Journal (a square of Every Month, a year's Entries tile).
    var read: (JournalFilter) -> Void = { _ in }
    @Environment(AppModel.self) private var model
    @State private var stats: JournalStats?
    @State private var error: String?
    /// What everything under the years is about, once picked (`span` until then).
    @State private var picked: StatsSpan?
    /// The years looked at and the counts for all of them, kept while Stats is open.
    @State private var loadedYears: [Int: YearDays] = [:]
    @State private var failedYear: Int?
    @State private var allYears: AllYearsCounts?
    @State private var loads = 0

    private var today: JournalDay { model.today?.day ?? JournalDay(localDate: .now) }

    /// All the years, as on the web, until one's picked; the year itself for a journal in its first.
    private func span(_ stats: JournalStats) -> StatsSpan {
        let years = JournalYears.choices(stats, today: today)
        return picked ?? (years.count > 1 ? .all : .year(years.first ?? today.yearNumber))
    }

    fileprivate typealias Anchor = StatsAnchor

    var body: some View {
        Group {
            if let stats {
                let span = self.span(stats)
                ScrollViewReader { proxy in
                ScrollView {
                    page(stats, span, proxy)
                    .padding()
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                    .id(Anchor.top)
                }
                // The year's own numbers: as it's picked, and again when the stats are.
                .task(id: YearLoad(span: span, loads: loads)) {
                    if case .year(let year) = span { await load(year) }
                }
                // Asked for from elsewhere: on the year asked for (Today's grid of it), or, while
                // Stats was already open, back to all the years, as if it had just opened. Either
                // way at the top. (Also on first appearing, for a year asked for before then.)
                .onChange(of: model.statsRequest, initial: true) { old, new in
                    if let year = model.statsYearRequest {
                        model.statsYearRequest = nil
                        picked = .year(year)
                        proxy.scrollTo(Anchor.top, anchor: .top)
                    } else if old != new {
                        picked = nil
                        proxy.scrollTo(Anchor.top, anchor: .top)
                    }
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .paperPage()
    }

    /// Everything on the page, from the years down.
    private func page(_ stats: JournalStats, _ span: StatsSpan, _ proxy: ScrollViewProxy) -> some View {
        // Picked from further down the page (a row of the grid, the Streak tile): back
        // up to the years, where it shows as picked, and that year's own numbers.
        let pickAndRise: (StatsSpan) -> Void = { span in
            picked = span
            withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(Anchor.top, anchor: .top) }
        }
        return VStack(alignment: .leading, spacing: 28) {
            // The cards, all as far apart as the tiles are from each other.
            VStack(alignment: .leading, spacing: statsCardGap) {
                StatsYears(years: JournalYears.choices(stats, today: today, showing: span), counts: stats.entriesByYear, span: span) { picked = $0 }
                if case .year(let year) = span, showsRewind(year, stats) {
                    StatsRewindCard(year: year, isSoFar: year == today.yearNumber)
                }
                switch span {
                case .all:
                    tiles(stats, pick: pickAndRise) { anchor in
                        withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(anchor, anchor: .top) }
                    }
                case .year(let year):
                    yearTiles(year, stats) {
                        withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(Anchor.hashtags, anchor: .top) }
                    }
                }
                if showsOverview(span, stats) {
                    StatsOverview(source: overviewSource(span, stats), today: today)
                        .id(span) // each year's is its own
                }
            }
            // (In a stack of its own, so the scroll to it holds as one turns to the other.)
            VStack(alignment: .leading, spacing: 0) {
                switch span {
                case .all:
                    AllYearsSection(stats: stats, today: today, loads: loads, counts: $allYears, pick: { pickAndRise(.year($0)) }, read: read)
                case .year(let year):
                    YearSection(stats: stats, today: today, year: year, loaded: loadedYears[year], failed: failedYear == year,
                                write: model.me?.canWrite == false ? nil : { model.composingDay = StatsDay(day: $0) })
                }
            }
            .id(Anchor.section)
            // (The overview says these.)
            if span == .all && !showsOverview(span, stats) { footer(stats) }
        }
    }

    /// Something to ask Claude or ChatGPT with the Dabble Me connector on, about all the years.
    static let sentimentPromptForAllYears = "Using my Dabble Me journal, do a sentiment analysis of all my entries: how my mood has changed from year to year, what lifted it and what weighed on it, and the people, places and themes that keep coming back."

    /// And about the year shown.
    static func sentimentPrompt(year: Int) -> String {
        "Using my Dabble Me journal, do a sentiment analysis of my entries from \(year): how my mood trended month by month, what lifted it and what weighed on it, and the people, places and themes that show up when I'm at my best."
    }

    /// The whole journal's totals. Each tile goes to what it counts: the Journal, the Photos, the
    /// year the streak was in, and (for words, which aren't counted one by one) the hashtags.
    private func tiles(_ stats: JournalStats, pick: @escaping (StatsSpan) -> Void, scrollTo: @escaping (Anchor) -> Void) -> some View {
        StatTiles {
            StatTile(value: stats.totalEntries.formatted(), label: stats.totalEntries == 1 ? "Entry" : "Entries", icon: "slab-book",
                     hint: "Opens your journal") { show(.list) }
            StatTile(value: stats.photoEntries.formatted(), label: "Photos", icon: "slab-images",
                     hint: "Opens your photos") { show(.photos) }
            // The longest streak, with the year it was in ("Streak • 2024").
            StatTile(value: days(stats.longestStreak), label: stats.longestStreakYear.map { "Streak • \(String($0))" } ?? "Longest Streak",
                     icon: "slab-fire", hint: "Shows that year",
                     action: stats.longestStreakYear == nil ? nil : { if let year = stats.longestStreakYear { pick(.year(year)) } })
            StatTile(value: words(stats.totalWords), label: "Words", icon: "slab-language",
                     hint: stats.topHashtags.isEmpty ? nil : "Shows your top hashtags",
                     // (All the years' hashtags may still be on their way: then to where they'll be.)
                     action: stats.topHashtags.isEmpty ? nil : { scrollTo(allYears == nil ? .section : .hashtags) })
        }
    }

    /// The same of one year ("–" for what's still loading). Entries go to the Journal, only
    /// the year's showing. The Photos open on the newest, so only this year's go there.
    private func yearTiles(_ year: Int, _ stats: JournalStats, showHashtags: @escaping () -> Void) -> some View {
        let loaded = loadedYears[year]
        let entries = entryCount(year, stats)
        let filter = JournalFilter(year: year)
        return StatTiles {
            StatTile(value: entries.map { $0.formatted() } ?? "–", label: entries == 1 ? "Entry" : "Entries", icon: "slab-book",
                     hint: "Opens \(String(year)) in your journal",
                     action: model.months.contains(where: filter.includes) ? { read(filter) } : nil)
            StatTile(value: loaded.flatMap { $0.photoEntries ?? $0.photos?.count }.map { $0.formatted() } ?? "–", label: "Photos", icon: "slab-images",
                     hint: "Opens your photos", action: year == today.yearNumber ? { show(.photos) } : nil)
            StatTile(value: loaded.map { days(YearFigures(year: year, days: $0.days).longestStreak) } ?? "–", label: "Longest Streak", icon: "slab-fire")
            StatTile(value: loaded?.totalWords.map(words) ?? "–", label: "Words", icon: "slab-language",
                     hint: "Shows the year's top hashtags", action: loaded?.topHashtags?.isEmpty == false ? showHashtags : nil)
        }
    }

    /// The year's entries, known before the rest of it loads (nil from an older server until then).
    private func entryCount(_ year: Int, _ stats: JournalStats) -> Int? {
        stats.entries(in: year) ?? (year == today.yearNumber ? stats.entriesThisYear : loadedYears[year]?.days.count)
    }

    /// Any year's Rewind, any time (PRO), once it has enough entries for one.
    private func showsRewind(_ year: Int, _ stats: JournalStats) -> Bool {
        model.me?.isPro == true && (entryCount(year, stats) ?? 0) >= RewindSeason.minimumEntries
    }

    /// With Apple Intelligence on and a few entries to go on, an overview under the tiles. (Not of
    /// a year that couldn't be loaded.)
    private func showsOverview(_ span: StatsSpan, _ stats: JournalStats) -> Bool {
        guard JournalIntelligence.isEnabled(for: model.me) else { return false }
        switch span {
        case .all: return stats.totalEntries >= 5
        case .year(let year): return (entryCount(year, stats) ?? 0) >= 5 && failedYear != year
        }
    }

    private func overviewSource(_ span: StatsSpan, _ stats: JournalStats) -> StatsOverview.Source {
        switch span {
        case .all:
            return .init(name: "all", key: "3|\(today.iso)|\(stats.totalEntries)|\(stats.totalWords)",
                         facts: JournalIntelligence.statsFacts(stats, today: today), hashtags: stats.topHashtags.map(\.tag))
        case .year(let year):
            guard let loaded = loadedYears[year] else { return .init(name: String(year), key: nil, facts: [], hashtags: []) }
            let entries = entryCount(year, stats) ?? loaded.days.count
            // A year that's over is written about once; this one's afresh each day.
            let day = year == today.yearNumber ? today.iso : ""
            return .init(name: String(year), key: "3|\(day)|\(entries)|\(loaded.totalWords ?? 0)",
                         facts: JournalIntelligence.yearFacts(loaded, entries: entries, today: today), hashtags: loaded.topHashtags?.map(\.tag) ?? [])
        }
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

    private func words(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName))
    }

    /// A year's days, words, photos and hashtags.
    private func load(_ year: Int) async {
        failedYear = nil
        do {
            loadedYears[year] = try await model.statsYear(year)
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled, loadedYears[year] == nil { failedYear = year }
        }
    }

    private func load() async {
        do {
            stats = try await model.stats()
            loads += 1
            error = nil
        } catch is CancellationError {
        } catch {
            if stats == nil { self.error = error.localizedDescription }
        }
    }
}

/// What a year is loaded for: it's picked, or the stats have been counted again.
private struct YearLoad: Equatable {
    let span: StatsSpan
    let loads: Int
}

/// The journal's years across the top of Stats, as on the web: All years, then each with an entry,
/// the newest first, wrapping onto as many lines as they need. (For a journal in its first year
/// there's nothing to pick: just its name.)
private struct StatsYears: View {
    let years: [Int]
    /// Each year's entries, for VoiceOver (nil from an older server).
    let counts: [JournalStats.YearCount]?
    let span: StatsSpan
    let pick: (StatsSpan) -> Void

    var body: some View {
        if years.count > 1 {
            FlowLayout(spacing: 0) {
                pill("All years", .all)
                    .accessibilityIdentifier("StatsYear-All")
                ForEach(years, id: \.self) { year in
                    let count = counts?.first { $0.year == year }?.count
                    pill(String(year), .year(year))
                        .accessibilityValue(count.map { $0 == 1 ? "1 entry" : "\($0.formatted()) entries" } ?? "")
                        .accessibilityIdentifier("StatsYear-\(String(year))")
                }
            }
            .animation(.snappy(duration: 0.2), value: span)
            .sensoryFeedback(.selection, trigger: span)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Years")
        } else if let year = years.first {
            Text(String(year))
                .font(.system(.title2, design: .serif, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func pill(_ name: String, _ option: StatsSpan) -> some View {
        let isOn = option == span
        return Button { pick(option) } label: {
            // (One weight, picked or not, so the lines never wrap differently.)
            Text(name)
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(isOn ? Color("Written") : .clear, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The picked year's Rewind, right under the years: solid olive across the page, the one filled
/// thing on it.
private struct StatsRewindCard: View {
    let year: Int
    /// The year isn't over.
    let isSoFar: Bool
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 14) {
                appIcon("slab-backward")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(String(year)) Rewind")
                        .font(.custom("InstrumentSerif-Regular", size: 30, relativeTo: .title))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(isSoFar ? "Look back on your year so far" : "Look back on your year")
                        .font(.subheadline)
                }
                Spacer(minLength: 0)
                CardArrow()
            }
            .foregroundStyle(Color("OnAccent"))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color("AccentColor"), in: .rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(String(year)) Rewind")
        .accessibilityHint("Opens a look back on the year")
        .accessibilityIdentifier("StatsRewind")
        .fullScreenCover(isPresented: $showing) { RewindView(year: year) }
    }
}

/// The overviews written so far, by what they're about ("all", "2024"), each kept until its key
/// changes. Cleared at sign-out (`AppModel.clearJournalCopies`).
enum StatsOverviewStore {
    static let storageKey = "ai.stats.overviews"

    struct Saved: Codable, Equatable {
        let key: String
        let text: String
    }

    static func read(_ data: Data) -> [String: Saved] {
        (try? JSONDecoder().decode([String: Saved].self, from: data)) ?? [:]
    }

    static func adding(_ saved: Saved, for name: String, to data: Data) -> Data {
        var all = read(data)
        all[name] = saved
        return (try? JSONEncoder().encode(all)) ?? data
    }
}

/// A few sentences on the stats shown (all the years, or the one picked), written on the device
/// from the numbers alone (no entry text), once a day (kept for that day, and redone if the counts
/// change; a year that's over is written about once). In a well with a minimum height, so the page
/// doesn't jump when it arrives. Cut to three lines; tapped, it opens in full in a sheet with
/// questions to ask about the stats (`StatsAskSheet`).
private struct StatsOverview: View {
    struct Source {
        /// What it's about: "all", or the year.
        let name: String
        /// Changes when it should be written again; nil while the year's numbers load.
        let key: String?
        let facts: [String]
        /// The most used first, for the questions.
        let hashtags: [String]
    }

    let source: Source
    let today: JournalDay
    @Environment(AppModel.self) private var model
    @AppStorage(StatsOverviewStore.storageKey) private var saved = Data()
    @State private var failed = false
    @State private var asking: StatsAsk?

    private var text: String? {
        guard let key = source.key, let kept = StatsOverviewStore.read(saved)[source.name], kept.key == key, !kept.text.isEmpty else { return nil }
        return kept.text
    }
    /// What shows if the model can't write one: the plainest facts, as before.
    private var fallback: String { source.facts.prefix(3).joined(separator: " ") }

    var body: some View {
        let shown = text ?? (failed ? fallback : nil)
        Button {
            asking = StatsAsk(hashtags: source.hashtags) { [model] in try await model.statsHistory() }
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
            .well()
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(shown == nil)
        .accessibilityHint("Opens the overview in full, with questions to ask about your stats")
        .animation(.easeOut(duration: 0.25), value: text)
        .sheet(item: $asking) { ask in
            StatsAskSheet(overview: shown ?? fallback, samples: StatsSample.all(topHashtag: source.hashtags.first), ask: ask)
        }
        .task(id: source.key) {
            guard let key = source.key, text == nil else { return }
            failed = false
            do {
                let written = try await JournalIntelligence.statsOverview(facts: source.facts)
                saved = StatsOverviewStore.adding(.init(key: key, text: written), for: source.name, to: saved)
            } catch is CancellationError {
            } catch {
                failed = true
            }
        }
    }
}

/// Where Stats can scroll to.
fileprivate enum StatsAnchor { case top, section, hashtags }

/// The journal's years at once: a square for every month (tap one for its entries, or a year for
/// its own stats), the days of the week, the hashtags used most and a prompt for an AI connector.
/// As All years in the web's Stats, without its words and books.
private struct AllYearsSection: View {
    let stats: JournalStats
    let today: JournalDay
    /// How many times the stats have loaded: these are counted again each time.
    let loads: Int
    /// Counted from every day written, once they've loaded.
    @Binding var counts: AllYearsCounts?
    let pick: (Int) -> Void
    /// Shows only a month's entries in the Journal.
    let read: (JournalFilter) -> Void
    @Environment(AppModel.self) private var model
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Every Month")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text("The stronger the color, the more days you wrote.")
                        .font(.subheadline)
                        .foregroundStyle(.listNote)
                }
                // (The Journal's own months, until the days are counted.)
                YearsGrid(years: JournalYears.rows(stats, today: today), months: counts?.months ?? model.months, today: today,
                          onYear: pick, onMonth: { read(JournalFilter(year: $0.year, month: $0.month)) })
                summary
            }
            if let counts {
                StatsCard(title: "Days of the Week") {
                    CountBars(bars: weekdays(counts), label: "Entries by day of the week")
                }
                if !counts.hashtags.isEmpty {
                    StatsCard(title: "Top Hashtags") {
                        HashtagBars(hashtags: counts.hashtags, canSearch: model.me?.canSearch == true) { tag in
                            model.search(hashtag: tag)
                        }
                    }
                    .id(StatsAnchor.hashtags)
                }
            } else if failed {
                Text("Couldn't load your days of the week and hashtags.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                TypingDots(size: .small)
                    .frame(maxWidth: .infinity)
            }
            if let connectors = model.me?.aiConnectors {
                ConnectorCallout(
                    title: "Sentiment analysis",
                    message: "Analyze all your years of writing with the Claude or ChatGPT plugin.",
                    guide: connectors.guideUrl,
                    prompt: StatsView.sentimentPromptForAllYears
                )
            }
        }
        .task(id: loads) { await load() }
    }

    /// "1,204 entries • 34% of days since March 2019", centered under the grid.
    @ViewBuilder
    private var summary: some View {
        if let first = stats.firstEntryDay {
            let share = JournalYears.percent(stats.totalEntries, of: JournalYears.days(from: first, to: today))
            Text("\(stats.totalEntries == 1 ? "1 entry" : "\(stats.totalEntries.formatted()) entries") • \(share)% of days since \(first.monthTitle)")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("StatsAllYearsSummary")
                .frame(maxWidth: .infinity)
        }
    }

    /// From the reader's own first day of the week.
    private func weekdays(_ counts: AllYearsCounts) -> [CountBar] {
        let calendar = Calendar.current
        return (0..<7).map { offset in
            let day = (calendar.firstWeekday - 1 + offset) % 7
            return CountBar(id: String(day), initial: calendar.veryShortStandaloneWeekdaySymbols[day],
                            name: calendar.standaloneWeekdaySymbols[day], count: counts.weekdays[day])
        }
    }

    private func load() async {
        failed = false
        do {
            let history = try await model.statsHistory()
            counts = await Task.detached(priority: .userInitiated) { AllYearsCounts(history) }.value
        } catch is CancellationError {
        } catch {
            failed = counts == nil
        }
    }
}

/// A square for every month, a row for each year, the newest first: the more of a month's days
/// were written, the stronger its olive. A square opens the Journal with only its month showing,
/// and a year its own stats.
private struct YearsGrid: View {
    let years: [Int]
    /// The months with entries.
    let months: [MonthCount]
    let today: JournalDay
    let onYear: (Int) -> Void
    let onMonth: (MonthCount) -> Void
    @ScaledMetric(relativeTo: .footnote) private var labelWidth: CGFloat = 36
    private let spacing: CGFloat = 2
    private let rowHeight: CGFloat = 30

    var body: some View {
        let written = Dictionary(months.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        VStack(spacing: spacing) {
            HStack(spacing: spacing) {
                Color.clear.frame(width: labelWidth, height: 1)
                ForEach(0..<12, id: \.self) { month in
                    Text(Calendar.current.veryShortStandaloneMonthSymbols[month])
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                Color.clear.frame(width: labelWidth, height: 1)
            }
            .accessibilityHidden(true)
            ForEach(years, id: \.self) { year in
                row(year, (1...12).map { month in
                    let empty = MonthCount(year: year, month: month, count: 0)
                    return written[empty.key] ?? empty
                })
            }
        }
    }

    private func row(_ year: Int, _ months: [MonthCount]) -> some View {
        let total = months.reduce(0) { $0 + $1.count }
        return HStack(spacing: spacing) {
            Button { onYear(year) } label: {
                Text(String(year))
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(.tint)
                    .frame(width: labelWidth, height: rowHeight, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            ForEach(months) { month in
                Button { onMonth(month) } label: {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(color(month))
                        .frame(maxWidth: .infinity)
                        .frame(height: rowHeight)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(month.count == 0)
            }
            Text(total.formatted())
                .font(.footnote)
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .trailing)
        }
        // Read a year at a time, not 12 squares: what it holds, and its stats a tap away.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(year))
        .accessibilityValue(spoken(total, months))
        .accessibilityHint("Shows this year's stats")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onYear(year) }
    }

    /// "159 entries. January 12, February 9".
    private func spoken(_ total: Int, _ months: [MonthCount]) -> String {
        guard total > 0 else { return "No entries" }
        let names = Calendar.current.standaloneMonthSymbols
        let counts = months.filter { $0.count > 0 }.map { "\(names[$0.month - 1]) \($0.count)" }
        return "\(total == 1 ? "1 entry" : "\(total) entries"). \(counts.joined(separator: ", "))"
    }

    private func color(_ month: MonthCount) -> Color {
        if month.count > 0 { return Color("Written").mix(with: Color("AccentColor"), by: JournalYears.share(of: month)) }
        // A month gone by without an entry is a light grey, and one still to come isn't drawn.
        return month.key <= today.monthKey ? Color.secondary.opacity(0.1) : .clear
    }
}

/// Under a year's tiles: its days in a grid (tap a written day to read it; hold any day for a look
/// at its entry, or to write one), its entries per month, its hashtags and a prompt for an AI
/// connector.
private struct YearSection: View {
    let stats: JournalStats
    let today: JournalDay
    let year: Int
    /// The year's days, photos and hashtags, once they've loaded.
    let loaded: YearDays?
    let failed: Bool
    /// Writes an entry for a day that has none (nil for someone who can't write in the app).
    var write: ((JournalDay) -> Void)?
    @Environment(AppModel.self) private var model
    /// The grid's size, shared with its pinch (0 is the whole year across the width), and the
    /// size that fits it (the grid measures it).
    @AppStorage("stats.heatmapZoom") private var zoom: Double = 0
    @State private var fitCell: CGFloat = 0

    private var thisYear: Int { today.yearNumber }
    /// The year's days with an entry, or nil while an earlier year's are loading. This year's
    /// come with the stats.
    private var days: Set<String>? {
        year == thisYear ? Set(stats.writingDays.filter { $0.hasPrefix("\(thisYear)-") }) : loaded.map { Set($0.days) }
    }
    /// The year's hashtags; this year's are the past twelve months' until its own arrive (and
    /// stay so with an older server).
    private var hashtags: [HashtagCount] {
        loaded?.topHashtags ?? (year == thisYear ? stats.topHashtags : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                // The grid's name, and at the right its zoom.
                HStack(alignment: .center, spacing: 10) {
                    Text("Days with an Entry")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    zoomButtons
                }
                // A written day opens its entry in full, over Stats (Back comes back here).
                WritingHeatmap(year: year, days: days ?? [], photos: loaded?.photos ?? [:], today: today, onSelect: { day in
                    model.openDay(day, over: .stats)
                }, onWrite: write, onFit: { fitCell = $0 })
                .id(year) // each year opens at its newest weeks
                summary
                if failed {
                    Text("Couldn't load \(String(year)).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            StatsCard(title: "Entries per Month") {
                CountBars(bars: YearFigures.months(year: year, days: days ?? []).map { month in
                    CountBar(id: month.key, initial: JournalDay(month.key + "-01")?.formatted(.dateTime.month(.narrow)) ?? "",
                             name: month.title, count: month.count)
                }, label: "Entries per month")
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
    }

    /// The year's entries, as its tile counts them (nil while its days load).
    private var entryCount: Int? {
        guard let days else { return nil }
        return stats.entries(in: year) ?? (year == thisYear ? max(stats.entriesThisYear, days.count) : days.count)
    }

    // MARK: - Zoom

    /// The size the grid shows now (as `WritingHeatmap.cell` works it out).
    private var currentCell: CGFloat {
        zoom > 0 ? min(max(CGFloat(zoom), fitCell), WritingHeatmap.largest) : fitCell
    }
    /// The sizes − and + step through above the whole year: the month and weekday names (9),
    /// two in between, and photos (28) up to the largest.
    private var zoomStops: [CGFloat] {
        [WritingHeatmap.detailedCell, 14, 20, WritingHeatmap.photoCell, WritingHeatmap.largest].filter { $0 > fitCell + 0.25 }
    }
    private var canZoomIn: Bool { fitCell > 0 && currentCell < WritingHeatmap.largest - 0.25 }
    private var canZoomOut: Bool { fitCell > 0 && zoom > 0 && currentCell > fitCell + 0.25 }

    private func zoomIn() {
        guard let next = zoomStops.first(where: { $0 > currentCell + 0.25 }) else { return }
        withAnimation(.snappy(duration: 0.3)) { zoom = Double(next) }
    }

    private func zoomOut() {
        // Down to the next stop, or back to the whole year (kept as "fit", so it follows the width).
        let next = zoomStops.last(where: { $0 < currentCell - 0.25 })
        withAnimation(.snappy(duration: 0.3)) { zoom = next.map(Double.init) ?? 0 }
    }

    /// − | + in one capsule, as the year's pill: the pinch, for a tap. Hidden where the whole
    /// year already shows at the largest size (a wide iPad).
    @ViewBuilder
    private var zoomButtons: some View {
        if fitCell > 0 && fitCell < WritingHeatmap.largest - 0.25 {
            HStack(spacing: 0) {
                zoomButton("slab-minus", label: "Zoom Out", enabled: canZoomOut, action: zoomOut)
                Rectangle()
                    .fill(.quaternary)
                    .frame(width: 1, height: 16)
                zoomButton("slab-plus", label: "Zoom In", enabled: canZoomIn, action: zoomIn)
            }
            .background(Color.secondary.opacity(0.1), in: .capsule)
        }
    }

    private func zoomButton(_ icon: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            appIcon(icon)
                .resizable()
                .scaledToFit()
                .frame(width: 13, height: 13)
                .foregroundStyle(.primary)
                .frame(width: 40, height: 34)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .accessibilityLabel(label)
    }

    /// "37 entries • 11% of days", centered under the grid: the year's entries, and the share of
    /// its days with one (for this year, of the days so far, today included).
    @ViewBuilder
    private var summary: some View {
        if let days, let entries = entryCount {
            Text("\(entries == 1 ? "1 entry" : "\(entries.formatted()) entries") • \(JournalYears.percent(days.count, of: JournalYears.daysSoFar(in: year, today: today)))% of days")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityIdentifier("StatsYearSummary")
                .frame(maxWidth: .infinity)
        } else if !failed {
            TypingDots(size: .small)
                .frame(maxWidth: .infinity)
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

/// Between Stats' cards: the tiles, the Rewind above them and the overview below.
private let statsCardGap: CGFloat = 12

/// The four tiles, two by two.
private struct StatTiles<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: statsCardGap), GridItem(.flexible(), spacing: statsCardGap)], spacing: statsCardGap) { content }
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
                    .foregroundStyle(.wellText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .well()
        .contentShape(.rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

/// A calendar year of days as week columns (Sunday on top), like a contribution graph and the
/// web's. This year's days still to come are a light grey, so the grid shows how much of the year is
/// left, and it opens with today a few weeks from its right edge. Hold a day for a preview of its
/// entry, or (a day gone by without one) to write it. It opens with the whole year across the width
/// (on iPhone, small dots, single-letter months and missed days thin, softer rings). Pinch to make
/// the dots bigger (easier to tap a day; month names, Mon / Wed / Fri down the side and full rings
/// for missed days from `detailedCell`; near the most, the days' photos), which scrolls; pinch back in
/// for the whole year again. The size is kept. Under Today's five dots it's always the whole year
/// (`zooms` off), and all of it one button.
struct WritingHeatmap: View {
    let year: Int
    let days: Set<String>
    /// The days with a photo (YYYY-MM-DD) and its address: each shows as a thumbnail in its circle
    /// when the grid is zoomed in near the most (`photoCell`).
    var photos: [String: String] = [:]
    let today: JournalDay
    /// Whether it can be pinched bigger, and follows the size it was last pinched to.
    var zooms = true
    /// A day with an entry was tapped.
    let onSelect: (JournalDay) -> Void
    /// Writes an entry for a day without one, tapped or held down (nil: not offered).
    var onWrite: ((JournalDay) -> Void)?
    /// The size that shows the whole year across the width, as it's measured (for the zoom buttons).
    var onFit: (CGFloat) -> Void = { _ in }

    /// The size pinched to; 0 is the whole year across the width (a new key, so everyone starts
    /// there rather than at a size pinched to before it fit).
    @AppStorage("stats.heatmapZoom") private var zoom: Double = 0
    @State private var pinchStart: Double?
    /// The width the grid has, Mon / Wed / Fri included (measured).
    @State private var width: CGFloat = 0
    @ScaledMetric(relativeTo: .caption2) private var weekdayWidth: CGFloat = 24
    @Environment(AppModel.self) private var model
    static let largest: CGFloat = 32
    private let labelRow: CGFloat = 16
    private let labelSpacing: CGFloat = 6

    /// The dot size that shows every week of the year without scrolling.
    private var fitCell: CGFloat {
        // (Not measured yet: about a phone's, where that's the only size.)
        guard width > 0 else { return zooms ? 13 : 5 }
        let columns = Self.columns(in: year)
        let labelled = Self.fit(width - weekdayWidth - labelSpacing, columns: columns)
        if labelled >= Self.detailedCell { return min(labelled, Self.largest) }
        // Too small for the weekday names: the year without them, kept under the size that has them.
        return min(Self.fit(width, columns: columns), Self.detailedCell - 0.5)
    }
    /// The year's week columns (as `weeks` counts them), by arithmetic: this is read for every dot.
    static func columns(in year: Int) -> Int {
        // Sakamoto's day of the week for January 1 (0 is Sunday).
        let y = year - 1
        let leading = ((y + y / 4 - y / 100 + y / 400 + 1) % 7 + 7) % 7
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        return (leading + (leap ? 366 : 365) + 6) / 7
    }
    /// The dot size for `columns` across `width`, with `gap(for:)` between them.
    private static func fit(_ width: CGFloat, columns: Int) -> CGFloat {
        let pitch = width / CGFloat(max(columns, 1))
        return max(1, pitch >= 5 ? pitch * 0.8 : pitch - 1)
    }
    private var cell: CGFloat { zooms && zoom > 0 ? min(max(CGFloat(zoom), fitCell), Self.largest) : fitCell }
    /// From this size up: Mon / Wed / Fri, month names and open rings for the days missed. Below it
    /// (the whole year on an iPhone) those don't fit, and a missed day's ring is thinner and softer.
    static let detailedCell: CGFloat = 9
    private var detailed: Bool { cell >= Self.detailedCell }
    /// Photos show in their days only at the top of the pinch (28 to 32): below it every written
    /// day is the same olive, so the grid reads as the writing pattern at a glance.
    static let photoCell: CGFloat = 28
    private var showsPhotos: Bool { cell >= Self.photoCell }
    private var gap: CGFloat { Self.gap(for: cell) }
    /// A quarter of the dot: whole points from 12 up (3 at 12), down to 1 for the smallest.
    private static func gap(for cell: CGFloat) -> CGFloat {
        cell >= 12 ? max(3, (cell * 0.25).rounded()) : max(1, cell * 0.25)
    }
    /// The open ring of an unwritten day: the dots' 1.5 at their size, thicker as the grid zooms in.
    /// A missed day's ring: 1 pt and a softer olive while the whole year is across the width (a
    /// full-strength ring would weigh as much as a written day's dot there), the full olive above.
    private var ringWidth: CGFloat { detailed ? max(1.5, (cell * 0.08 * 2).rounded() / 2) : 1 }
    private var missedRing: AnyShapeStyle { detailed ? AnyShapeStyle(.tint) : AnyShapeStyle(.tint.opacity(0.55)) }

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
        // The reader's language; a letter when the whole year is across a phone.
        return (detailed ? Calendar.current.shortMonthSymbols : Calendar.current.veryShortMonthSymbols)[index - 1].uppercased()
    }

    var body: some View {
        let weeks = weeks
        HStack(alignment: .top, spacing: labelSpacing) {
            if detailed { weekdayLabels }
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
                                    // Circles, as Today's five dots: a written day filled, one
                                    // gone by unwritten an open ring in the same olive, and days
                                    // still to come a light grey.
                                    Circle()
                                        .fill(fill(for: week[index]))
                                        .overlay {
                                            if let day = week[index], !(day > today), !days.contains(day.iso) {
                                                Circle().strokeBorder(missedRing, lineWidth: ringWidth)
                                            }
                                        }
                                        // A day with a photo: its photo, once the grid is zoomed in
                                        // near the most (smaller, a photo is a few pixels that break up
                                        // the olive, so a written day reads the same with or without one).
                                        .overlay {
                                            if showsPhotos, let day = week[index], let url = EntrySummary.thumbnailURL(photos[day.iso], width: 96) {
                                                AsyncImage(url: url) { image in
                                                    image.resizable().scaledToFill()
                                                } placeholder: {
                                                    Color.clear
                                                }
                                                .frame(width: cell, height: cell)
                                                .clipShape(.circle)
                                                .allowsHitTesting(false)
                                                .transition(.opacity)
                                            }
                                        }
                                        .animation(.easeInOut(duration: 0.2), value: showsPhotos)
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
                    // Right on a day gone by without one (a ring): write one for it.
                    .gesture(SpatialTapGesture().onEnded { tap in
                        if let write = onWrite, let day = day(at: tap.location, in: weeks), !(day > today), !days.contains(day.iso) {
                            write(day)
                        } else if let day = writtenDay(near: tap.location, in: weeks) {
                            onSelect(day)
                        }
                    })
                }
                .padding(.vertical, 2)
            }
            .defaultScrollAnchor(.trailing)
            .scrollIndicators(.hidden)
            .scrollDisabled(!zooms)
            .onAppear { proxy.scrollTo(restingColumn(in: weeks), anchor: .trailing) }
            // Resizing keeps the same weeks in view (otherwise it jumps to the year's start).
            .onChange(of: cell) { proxy.scrollTo(restingColumn(in: weeks), anchor: .trailing) }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .onChange(of: width > 0 ? fitCell : 0, initial: true) { _, fit in onFit(fit) }
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    let start = pinchStart ?? Double(cell)
                    pinchStart = start
                    let size = min(start * value.magnification, Double(Self.largest))
                    // Back down to the whole year: kept as "fit", so it follows the width.
                    zoom = size <= Double(fitCell) + 0.25 ? 0 : size
                }
                .onEnded { _ in pinchStart = nil },
            including: zooms ? .all : .subviews
        )
        .accessibilityElement()
        .accessibilityLabel("Writing days in \(String(year))")
        .accessibilityValue("\(days.count) days with an entry")
    }

    /// The column at the grid's right edge when it opens: the year's last, or, this year, a few
    /// weeks past today's, so the days written are in view with the start of what's left.
    private func restingColumn(in weeks: [[JournalDay?]]) -> Int {
        guard let current = weeks.firstIndex(where: { $0.contains { $0?.iso == today.iso } }) else { return weeks.count - 1 }
        return min(current + Self.weeksAhead, weeks.count - 1)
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
        .frame(width: weekdayWidth, alignment: .trailing)
        .padding(.top, labelRow + 4 + 2)
        .accessibilityHidden(true)
    }

    /// The day whose circle `point` is on (not a gap between them).
    private func day(at point: CGPoint, in weeks: [[JournalDay?]]) -> JournalDay? {
        let pitch = cell + gap
        let column = Int(point.x / pitch), row = Int(point.y / pitch)
        guard point.x >= 0, point.y >= 0, weeks.indices.contains(column), (0..<7).contains(row) else { return nil }
        let center = CGPoint(x: CGFloat(column) * pitch + cell / 2, y: CGFloat(row) * pitch + cell / 2)
        guard hypot(center.x - point.x, center.y - point.y) <= cell / 2 else { return nil }
        return weeks[column][row]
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
        // Days still to come are a light grey fill; the ones that went by unwritten are rings (above),
        // at every size, so a missed day and one still to come differ in shape, not just shade.
        if day > today { return AnyShapeStyle(Color.secondary.opacity(0.14)) }
        return AnyShapeStyle(.clear)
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

/// A month of a year, or a day of the week, with its entries.
private struct CountBar: Identifiable {
    let id: String
    /// Under the bar ("M"), and in full once it's picked ("March 2025").
    let initial: String
    let name: String
    let count: Int
}

/// One bar per month or weekday (a single series, so no legend). Tap or drag to read one: its
/// count over its bar, and its name in full where the initials were.
private struct CountBars: View {
    let bars: [CountBar]
    /// What they are, read aloud.
    let label: String
    @State private var selected: String?

    private var selectedBar: CountBar? { bars.first { $0.id == selected } }

    var body: some View {
        Chart(bars) { bar in
            BarMark(x: .value("Name", bar.id), y: .value("Entries", bar.count), width: .ratio(0.6))
                .clipShape(.rect(topLeadingRadius: 4, topTrailingRadius: 4))
                .foregroundStyle(selected == nil || selected == bar.id ? AnyShapeStyle(.tint) : AnyShapeStyle(.tint.opacity(0.35)))
                .annotation(position: .top, spacing: 4) {
                    if selected == bar.id {
                        Text(bar.count.formatted())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }
        }
        .chartXSelection(value: $selected)
        .chartXAxis {
            AxisMarks(values: bars.map(\.id)) { value in
                AxisValueLabel {
                    if let id = value.as(String.self) {
                        // Kept (unseen) while one is picked, so the chart doesn't change height.
                        Text(bars.first { $0.id == id }?.initial ?? "")
                            .opacity(selectedBar == nil ? 1 : 0)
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
            if let selectedBar {
                Text(selectedBar.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("StatsSelectedMonth")
            }
        }
        .frame(height: 160)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityValue(bars.map { "\($0.name): \($0.count)" }.joined(separator: ", "))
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
    /// The Journal view it was picked in, where Back from the written entry lands (else the list).
    var over: JournalMode? = nil
    var id: String { day.iso }
}
