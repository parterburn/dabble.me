import Foundation

/// What Stats shows: the whole journal, or one year of it.
enum StatsSpan: Hashable, Sendable {
    case all
    case year(Int)
}

/// The sums behind Today's month and year, and Stats.
enum JournalYears {
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// A day's month as rows of seven, each row starting on `firstWeekday` (1 is Sunday): nil
    /// before the 1st and after the last day.
    static func weeks(ofMonth day: JournalDay, firstWeekday: Int = Calendar.current.firstWeekday) -> [[JournalDay?]] {
        guard let first = JournalDay(day.monthKey + "-01"),
              let count = utc.range(of: .day, in: .month, for: first.date)?.count else { return [] }
        let lead = (utc.component(.weekday, from: first.date) - firstWeekday + 7) % 7
        var days = [JournalDay?](repeating: nil, count: lead)
        for offset in 0..<count { days.append(first.adding(days: offset)) }
        while days.count % 7 != 0 { days.append(nil) }
        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<($0 + 7)]) }
    }

    /// The days of a year there have been: all of them for a finished year, those up to today
    /// (included) for this one.
    static func daysSoFar(in year: Int, today: JournalDay) -> Int {
        if year == today.yearNumber { return utc.ordinality(of: .day, in: .year, for: today.date) ?? 1 }
        guard let middle = JournalDay(String(format: "%04d-06-01", year)) else { return 365 }
        return utc.range(of: .day, in: .year, for: middle.date)?.count ?? 365
    }

    /// The days from `first` to `last`, both included.
    static func days(from first: JournalDay, to last: JournalDay) -> Int {
        max((utc.dateComponents([.day], from: first.date, to: last.date).day ?? 0) + 1, 1)
    }

    /// 100 only for the whole of it; never 0 once there's any.
    static func percent(_ written: Int, of total: Int) -> Int {
        guard written > 0, total > 0 else { return 0 }
        if written >= total { return 100 }
        return min(max(Int((Double(written) * 100 / Double(total)).rounded()), 1), 99)
    }

    /// How much of a month was written, 0 to 1.
    static func share(of month: MonthCount) -> Double {
        guard let first = JournalDay(month.key + "-01"),
              let days = utc.range(of: .day, in: .month, for: first.date)?.count else { return 0 }
        return min(Double(month.count) / Double(days), 1)
    }

    /// The year of the first entry, if that was before this year. Nil while all there is is this
    /// year's, whose own stats say it already. (`months` is the journal's.)
    static func firstEarlierYear(_ months: [MonthCount], today: JournalDay) -> Int? {
        guard let first = months.filter({ $0.count > 0 }).map(\.year).min(), first < today.yearNumber else { return nil }
        return first
    }

    /// When the last entry was, for five dots with none filled: "You last wrote 9 days ago". Past
    /// 30 days it names the month, as a big count of days reads like a scolding. Nil with nothing
    /// written. (The web's words: `last_five_days_in_words`.) `days` reaches back at least 30 days
    /// (`AppModel.writtenDays`); `months` is the journal's, newest first.
    static func lastWrote(days: Set<String>, months: [MonthCount], today: JournalDay) -> String? {
        if let iso = days.filter({ $0 <= today.iso }).max(), let last = JournalDay(iso) {
            let ago = Self.days(from: last, to: today) - 1
            if ago == 0 { return "You wrote today" }
            if ago <= 30 { return "You last wrote \(ago == 1 ? "yesterday" : "\(ago) days ago")" }
        }
        guard let month = months.first(where: { $0.count > 0 && $0.key <= today.monthKey }),
              let day = JournalDay(month.key + "-01") else { return nil }
        let name = month.year == today.yearNumber ? day.formatted(.dateTime.month(.wide)) : day.monthTitle
        return "You last wrote in \(name)"
    }

    /// Every year from the first entry's to this one, newest first.
    static func years(_ stats: JournalStats, today: JournalDay) -> [Int] {
        let first = min(stats.firstEntryDay?.yearNumber ?? today.yearNumber, today.yearNumber)
        return Array((first...today.yearNumber).reversed())
    }

    /// The years to pick from in Stats, newest first: those with an entry, as on the web, and this
    /// one even before its first. `showing`: a year without entries that was picked in the grid is
    /// among them while it shows.
    static func choices(_ stats: JournalStats, today: JournalDay, showing: StatsSpan = .all) -> [Int] {
        guard let written = stats.entriesByYear else { return years(stats, today: today) }
        var years = Set(written.map(\.year)).union([today.yearNumber])
        if case .year(let year) = showing { years.insert(year) }
        return years.sorted(by: >)
    }

    /// The years All Years draws a row for: every one, with or without entries, unless a very old
    /// entry would add dozens of empty rows (then those with entries). As on the web.
    static func rows(_ stats: JournalStats, today: JournalDay) -> [Int] {
        let all = years(stats, today: today)
        guard all.count > 30, let written = stats.entriesByYear else { return all }
        return written.map(\.year)
    }
}

extension JournalDay {
    /// The calendar year, whatever the reader's own calendar counts it as.
    var yearNumber: Int { Int(iso.prefix(4)) ?? 0 }
}

/// What a year's days (YYYY-MM-DD, in any order) add up to.
struct YearFigures: Equatable, Sendable {
    /// January to December, with the days written in each.
    let months: [MonthCount]
    /// The most days written in a row, within the year.
    let longestStreak: Int
    /// The day of the week written on most ("Sunday"; the earlier in the week, on a tie), nil with
    /// nothing written.
    let busiestWeekday: String?

    init(year: Int, days: [String]) {
        let written = Set(days).compactMap { JournalDay($0) }.sorted()
        var weekdays: [Int: [JournalDay]] = [:]
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        var longest = 0, run = 0
        var last: JournalDay?
        for day in written {
            weekdays[utc.component(.weekday, from: day.date), default: []].append(day)
            run = last?.adding(days: 1) == day ? run + 1 : 1
            longest = max(longest, run)
            last = day
        }
        months = Self.months(year: year, days: Set(days))
        longestStreak = longest
        busiestWeekday = weekdays.max { ($0.value.count, -$0.key) < ($1.value.count, -$1.key) }?
            .value.first?.formatted(.dateTime.weekday(.wide))
    }

    /// The months alone, without reading the days as dates: Stats draws them again at every step of
    /// a pinch on its grid.
    static func months(year: Int, days: Set<String>) -> [MonthCount] {
        var counts = [Int](repeating: 0, count: 12)
        for day in days {
            if let month = Int(day.dropFirst(5).prefix(2)), (1...12).contains(month) { counts[month - 1] += 1 }
        }
        return counts.enumerated().map { MonthCount(year: year, month: $0.offset + 1, count: $0.element) }
    }
}

/// What All Years counts from every day written: the months, the days of the week, and the hashtags.
struct AllYearsCounts: Equatable, Sendable {
    /// The months with entries, newest first.
    let months: [MonthCount]
    /// The days written on each day of the week, Sunday's first.
    let weekdays: [Int]
    /// The ten hashtags on the most days, each in the spelling used most (then most lately).
    let hashtags: [HashtagCount]

    init(_ history: StatsHistory) {
        let days = StatsLedger(history)?.days ?? []
        var months: [MonthCount] = []
        var weekdays = [Int](repeating: 0, count: 7)
        // uses["run"]["Run"] = (days, the last of them): days are oldest first.
        var uses: [String: [String: (days: Int, last: Int)]] = [:]
        for day in days {
            if let last = months.last, last.year == day.year, last.month == day.month {
                months[months.count - 1].count += 1
            } else {
                months.append(MonthCount(year: day.year, month: day.month, count: 1))
            }
            weekdays[day.weekday - 1] += 1
            for tag in day.tags {
                let count = uses[tag.lowercased()]?[tag]?.days ?? 0
                uses[tag.lowercased(), default: [:]][tag] = (days: count + 1, last: day.ordinal)
            }
        }
        self.months = months.reversed()
        self.weekdays = weekdays
        let counted = uses.values.compactMap { spellings -> HashtagCount? in
            guard let most = spellings.max(by: { ($0.value.days, $0.value.last) < ($1.value.days, $1.value.last) }) else { return nil }
            return HashtagCount(tag: most.key, count: spellings.values.reduce(0) { $0 + $1.days })
        }
        hashtags = Array(counted.sorted { $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count }.prefix(10))
    }
}
