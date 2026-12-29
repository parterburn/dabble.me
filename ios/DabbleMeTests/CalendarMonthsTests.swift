import Foundation
import Testing
@testable import DabbleMe

/// The months and days of the Journal's Calendar.
struct CalendarMonthsTests {
    private let today = JournalDay("2026-02-10")!

    @Test func runsFromTheFirstEntrysMonthToThisOne() {
        let months = [MonthCount(year: 2025, month: 12, count: 1), MonthCount(year: 2025, month: 10, count: 3)]
        #expect(CalendarMonths.keys(months: months, today: today) == ["2025-10", "2025-11", "2025-12", "2026-01", "2026-02"])
        #expect(CalendarMonths.keys(months: [], today: today) == ["2026-02"], "Nothing written yet")
        // An entry dated ahead (written before a flight west, say) can still be reached.
        #expect(CalendarMonths.keys(months: [MonthCount(year: 2026, month: 3, count: 1)], today: today) == ["2026-02", "2026-03"])
    }

    @Test func turnsToAMonthOrTheNearestInAYear() {
        let months = [MonthCount(year: 2026, month: 2, count: 1), MonthCount(year: 2024, month: 11, count: 1), MonthCount(year: 2024, month: 7, count: 1)]
        #expect(CalendarMonths.key(for: JournalFilter(year: 2024, month: 7), from: "2026-02", months: months) == "2024-07")
        #expect(CalendarMonths.key(for: JournalFilter(year: 2024), from: "2026-11", months: months) == "2024-11", "The same month")
        #expect(CalendarMonths.key(for: JournalFilter(year: 2024), from: "2026-02", months: months) == "2024-07")
        #expect(CalendarMonths.key(for: JournalFilter(year: 2020), from: "2026-02", months: months) == nil)
    }

    @Test func laysOutALeapFebruaryFromAnyFirstDay() throws {
        // February 1, 2024 is a Thursday, and there's a 29th.
        let february = try #require(JournalDay("2024-02-01"))
        for (firstWeekday, lead) in [(1, 4), (2, 3), (7, 5)] {
            let weeks = JournalYears.weeks(ofMonth: february, firstWeekday: firstWeekday)
            let days = weeks.joined()
            #expect(days.prefix { $0 == nil }.count == lead)
            #expect(days.compactMap { $0?.iso }.last == "2024-02-29")
            #expect(days.compactMap { $0 }.count == 29)
            #expect(weeks.allSatisfy { $0.count == 7 })
        }
        // The calendar keeps room for six weeks: no month needs more.
        for month in 1...12 {
            for firstWeekday in 1...7 {
                let day = try #require(JournalDay(String(format: "2026-%02d-01", month)))
                #expect(JournalYears.weeks(ofMonth: day, firstWeekday: firstWeekday).count <= 6)
            }
        }
    }
}
