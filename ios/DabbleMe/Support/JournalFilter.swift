import Foundation

/// The Journal's list narrowed to a year or one of its months, as the web's "Filter by year" does.
struct JournalFilter: Hashable, Sendable {
    let year: Int
    /// 1 to 12, or nil for the whole year.
    var month: Int?

    func includes(_ month: MonthCount) -> Bool {
        month.year == year && (self.month == nil || month.month == self.month)
    }

    /// The same by a month's key ("2024-03").
    func includes(monthKey: String) -> Bool {
        MonthCount(key: monthKey, count: 0).map(includes) ?? false
    }

    /// The server's months, whatever calendar the reader's phone is on, in their language.
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        return calendar
    }()

    /// "2024" or "Mar 2024", for the chip.
    var shortTitle: String {
        guard let month else { return String(year) }
        return "\(Self.calendar.shortStandaloneMonthSymbols[month - 1]) \(year)"
    }

    /// "2024" or "March 2024", read aloud.
    var title: String {
        guard let month else { return String(year) }
        return "\(Self.calendar.standaloneMonthSymbols[month - 1]) \(year)"
    }

    /// A line of the list a month's name opens.
    struct Choice: Identifiable, Hashable {
        /// Nil: All Entries.
        let filter: JournalFilter?
        let name: String
        let count: Int
        var id: JournalFilter? { filter }
        var isMonth: Bool { filter?.month != nil }
    }

    /// All Entries, then each year, newest first. The year that's chosen (else this one, or the
    /// newest there is) has its months under it. `months` come newest first, from the server.
    static func choices(months: [MonthCount], chosen: JournalFilter?, thisYear: Int) -> [Choice] {
        let byYear = Dictionary(grouping: months, by: \.year)
        let years = byYear.keys.sorted(by: >)
        let open = [chosen?.year, thisYear].compactMap { $0 }.first { byYear[$0] != nil } ?? years.first
        var choices = [Choice(filter: nil, name: "All Entries", count: months.reduce(0) { $0 + $1.count })]
        for year in years {
            let inYear = byYear[year] ?? []
            choices.append(Choice(filter: JournalFilter(year: year), name: String(year), count: inYear.reduce(0) { $0 + $1.count }))
            guard year == open else { continue }
            choices += inYear.sorted { $0.month > $1.month }.map {
                Choice(filter: JournalFilter(year: year, month: $0.month), name: Self.calendar.standaloneMonthSymbols[$0.month - 1], count: $0.count)
            }
        }
        return choices
    }
}
