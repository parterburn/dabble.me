import SwiftUI

/// What the five dots in Today's corner open, above the day: this month as a small calendar and
/// the year so far as dots, once it has an entry, as beside Today on the web. A written day opens
/// its entry, one gone by without opens the composer on it. With none of the five days written, it
/// says when the last was.
struct MonthAndYear: View {
    let today: JournalDay
    /// Beside each other, on a wide screen.
    let sideBySide: Bool
    /// Opens a written day's entry.
    let open: (JournalDay) -> Void
    @Environment(AppModel.self) private var model

    private var write: ((JournalDay) -> Void)? {
        model.me?.canWrite == false ? nil : { model.composingDay = StatsDay(day: $0) }
    }

    var body: some View {
        let written = model.writtenDays
        let yearDays = written.filter { $0.hasPrefix("\(today.yearNumber)-") }
        let allStats = self.allStats
        let layout = sideBySide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) : AnyLayout(VStackLayout(spacing: 16))
        VStack(alignment: .leading, spacing: 8) {
            if model.lastFiveDays?.contains(true) == false,
               let last = JournalYears.lastWrote(days: written, months: model.months, today: today) {
                Text(last)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("LastWrote")
            }
            layout {
                MonthCard(today: today, written: written, photos: photos, open: open, write: write, onPaper: !sideBySide) {
                    model.selectedTab = .journal
                    model.journalModeRequest = .calendar
                }
                // Neither, and there's no second column for them.
                if !yearDays.isEmpty || allStats != nil {
                    VStack(spacing: 16) {
                        if !yearDays.isEmpty {
                            YearCard(today: today, days: yearDays, onPaper: !sideBySide)
                        }
                        if let allStats {
                            AllStatsCard(count: allStats.count, since: allStats.since, onPaper: !sideBySide)
                        }
                    }
                }
            }
        }
        // The days, or the month's entries for their photos, couldn't be had earlier (offline,
        // say): asked for again.
        .task {
            if model.recentWrittenDays == nil { WidgetSync.update(from: model) }
            await model.loadMonth(today.monthKey)
        }
    }

    /// How many entries there are in all and since when, with one from an earlier year.
    private var allStats: (count: Int, since: Int)? {
        guard let first = JournalYears.firstEarlierYear(model.months, today: today), let count = model.me?.entryCount, count > 0 else { return nil }
        return (count, first)
    }

    /// This month's photos by day, from the entries the Journal already has.
    private var photos: [String: URL] {
        let entries = model.calendarEntries(in: today.monthKey) ?? []
        return Dictionary(entries.compactMap { entry in entry.calendarPhoto.map { (entry.date, $0) } }, uniquingKeysWith: { first, _ in first })
    }
}

/// This month, its days as in the Journal's Calendar, a little smaller: olive with an entry, or its
/// photo; today ringed, days still to come faint. (The web's, always there beside Write Today's
/// Entry, is paler so as not to compete with it; this one is only there once opened.) Its name
/// opens the Journal's Calendar.
private struct MonthCard: View {
    let today: JournalDay
    let written: Set<String>
    let photos: [String: URL]
    let open: (JournalDay) -> Void
    let write: ((JournalDay) -> Void)?
    let onPaper: Bool
    let openCalendar: () -> Void
    @ScaledMetric(relativeTo: .callout) private var circle: CGFloat = 36

    /// The days' letters, from the reader's own first day of the week.
    private var letters: [String] {
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        let first = Calendar.current.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardLink(title: today.formatted(.dateTime.month(.wide)), hint: "Opens the Journal's Calendar", action: openCalendar)
            HStack(spacing: 0) {
                ForEach(Array(letters.enumerated()), id: \.offset) { _, letter in
                    Text(letter)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 2)
            .accessibilityHidden(true)
            ForEach(Array(JournalYears.weeks(ofMonth: today).enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                        if let day {
                            square(day)
                        } else {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                }
            }
        }
        // In from the card's sides, the days' own room makes up the rest.
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .modifier(WellCard(onPaper: onPaper))
    }

    private func square(_ day: JournalDay) -> some View {
        let isWritten = written.contains(day.iso)
        let isToday = day.iso == today.iso
        let isAhead = !isWritten && day > today
        return Button {
            if isWritten { open(day); return }
            write?(day)
        } label: {
            CalendarDay(day: day, isWritten: isWritten, photo: photos[day.iso], isToday: isToday, isAhead: isAhead,
                        size: min(circle, 42), font: .callout)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain) // (and only the day tapped takes the tap, not the row)
        .disabled(isAhead || (!isWritten && write == nil))
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityValue(isWritten ? "Written" : isAhead ? "" : "No entry")
        .accessibilityHint(isWritten ? "Opens the entry" : isAhead ? "" : "Writes an entry")
    }
}

/// The year so far: its days as Stats' dots, the whole year across, which open Stats on this year.
/// Its name opens the year's Rewind once there's enough for one.
private struct YearCard: View {
    let today: JournalDay
    /// This year's days with an entry.
    let days: Set<String>
    let onPaper: Bool
    @Environment(AppModel.self) private var model
    @State private var showingRewind = false

    private var year: Int { today.yearNumber }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if days.count >= RewindSeason.minimumEntries {
                CardLink(title: "\(String(year)) Rewind", hint: "Opens a look back on the year") { showingRewind = true }
            } else {
                CardTitle(title: String(year))
            }
            Text(summary)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.top, -4) // close under the title, which has a button's height
                .padding(.bottom, 12)
                .accessibilityIdentifier("YearSoFar")
            // (The dots are too small here to tap one: all of them are one button.)
            Button { model.openStats(year) } label: {
                WritingHeatmap(year: year, days: days, today: today, zooms: false, onSelect: { _ in })
                    .allowsHitTesting(false)
                    .overlay(Color.clear.contentShape(.rect)) // the button's own tap, gaps included
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Writing days in \(String(year))")
            .accessibilityValue("\(days.count) days with an entry")
            .accessibilityHint("Shows this year's stats")
            .accessibilityAction { model.openStats(year) }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .modifier(WellCard(onPaper: onPaper))
        .fullScreenCover(isPresented: $showingRewind) {
            if model.me?.isPro == true { RewindView(year: year) } else { RewindTeaser(year: year) }
        }
    }

    /// "159 entries so far, on 44% of days".
    private var summary: String {
        let share = JournalYears.percent(days.filter { $0 <= today.iso }.count, of: JournalYears.daysSoFar(in: year, today: today))
        let entries = days.count == 1 ? "1 entry" : "\(days.count.formatted()) entries"
        return share > 0 ? "\(entries) so far, on \(share)% of days" : "\(entries) so far"
    }
}

/// How many entries there are in all and since when: the way to Stats for all the years. Only with an
/// entry from an earlier year (`JournalYears.firstEarlierYear`), or it would be this year's again.
private struct AllStatsCard: View {
    let count: Int
    let since: Int
    let onPaper: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.openStats(nil) } label: {
            HStack(spacing: 8) {
                Text("Stats for \(count == 1 ? "1 entry" : "\(count.formatted()) entries") since \(String(since))")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                CardArrow().foregroundStyle(.tint)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 50)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(WellCard(onPaper: onPaper))
    }
}

private extension AppModel {
    /// Stats on a year, or on all of them.
    func openStats(_ year: Int?) {
        statsYearRequest = year
        selectedTab = .journal
        statsRequest += 1
    }
}

private struct CardTitle: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(.title3, design: .serif, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(minHeight: 44)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A card's title that goes somewhere: the whole line is the button.
private struct CardLink: View {
    let title: String
    let hint: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                CardTitle(title: title)
                Spacer(minLength: 0)
                CardArrow().foregroundStyle(.tint)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(hint)
    }
}

struct CardArrow: View {
    var body: some View {
        appIcon("slab-angle-right")
            .resizable()
            .scaledToFit()
            .frame(width: 12, height: 12)
            .accessibilityHidden(true)
    }
}

/// The cards, as on the web: white on the paper behind them (`MonthAndYearBackdrop`). In the dark
/// they're the lighter of the two there as well, so it's the other way around: paper on black.
/// With no paper behind them, they're the paper card Today's prompt sits on.
private struct WellCard: ViewModifier {
    let onPaper: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(colorScheme == .dark || !onPaper ? Color("Paper") : Color(.systemBackground), in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary))
    }
}

/// Behind the month and the year, edge to edge, with a line where Today starts and ends around it.
struct MonthAndYearBackdrop: View {
    let isShown: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if isShown {
            (colorScheme == .dark ? Color(.systemBackground) : Color("Paper"))
                .overlay(alignment: .top) { Divider() }
                .overlay(alignment: .bottom) { Divider() }
        } else {
            Color.clear
        }
    }
}
