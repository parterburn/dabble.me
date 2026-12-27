import Foundation

/// What Stats shows under its tiles: the whole journal, or one year of it.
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
