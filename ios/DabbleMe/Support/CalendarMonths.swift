import Foundation

/// Which months the Journal's Calendar has, by key ("2026-07").
enum CalendarMonths {
    /// Every month from the first entry's to this one, oldest first (to the last entry's, should
    /// one be dated later than today). `months` are those with entries, newest first.
    static func keys(months: [MonthCount], today: JournalDay) -> [String] {
        let first = min(months.last?.key ?? today.monthKey, today.monthKey)
        let last = max(months.first?.key ?? today.monthKey, today.monthKey)
        var parts = first.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return [today.monthKey] }
        var keys: [String] = []
        while keys.last != last, keys.count < 12 * 300 {
            keys.append(String(format: "%04d-%02d", parts[0], parts[1]))
            parts = parts[1] == 12 ? [parts[0] + 1, 1] : [parts[0], parts[1] + 1]
        }
        return keys
    }

    /// Where a line of the filter's list turns the calendar to: its month, or for a year the month
    /// that's showing, else that year's nearest one with entries.
    static func key(for picked: JournalFilter, from shown: String, months: [MonthCount]) -> String? {
        let wanted = picked.month ?? Int(shown.suffix(2)) ?? 1
        return months.filter { $0.year == picked.year }.min { abs($0.month - wanted) < abs($1.month - wanted) }?.key
    }
}
