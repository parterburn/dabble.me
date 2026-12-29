import Foundation
import Testing
@testable import DabbleMe

/// The counting behind Today's month and year, and Stats' All Years: worked out by hand.
struct JournalYearsTests {
    /// Sunday December 27, 2026.
    private let today = JournalDay("2026-12-27")!

    private func stats(first: String?, years: [Int] = []) -> JournalStats {
        JournalStats(totalEntries: 1, totalWords: 1, photoEntries: 0, firstEntryDate: first, currentStreak: 0, longestStreak: 1,
                     entriesThisYear: 1, entriesByYear: years.map { .init(year: $0, count: 1) },
                     writingDays: [], months: [], busiestWeekday: nil, topHashtags: [])
    }

    @Test func groupsPhotosByYear() {
        let entries = ["2026-12-27", "2026-01-01", "2025-12-31", "2023-06-02"].enumerated().map { id, date in
            EntrySummary(id: id, date: date, excerpt: "", imageUrl: nil, imageProcessing: false, hashtags: [], updatedAt: "")
        }
        let years = PhotoYear.group(entries)
        #expect(years.map(\.year) == [2026, 2025, 2023])
        #expect(years.map { $0.entries.map(\.id) } == [[0, 1], [2], [3]])
        #expect(PhotoYear.group([]).isEmpty)
    }

    @Test func laysAMonthOutInWeeks() throws {
        // December 1, 2026 is a Tuesday: two days in with weeks from Sunday, one from Monday.
        let sunday = JournalYears.weeks(ofMonth: today, firstWeekday: 1)
        #expect(sunday.count == 5)
        #expect(sunday.allSatisfy { $0.count == 7 })
        #expect(sunday[0].map { $0?.dayNumber } == [nil, nil, "1", "2", "3", "4", "5"])
        #expect(sunday[4].map { $0?.iso } == ["2026-12-27", "2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", nil, nil])
        let monday = JournalYears.weeks(ofMonth: today, firstWeekday: 2)
        #expect(monday.count == 5)
        #expect(monday[0].map { $0?.dayNumber } == [nil, "1", "2", "3", "4", "5", "6"])
        // February 2026 starts on a Sunday and is four weeks exactly.
        let february = JournalYears.weeks(ofMonth: try #require(JournalDay("2026-02-14")), firstWeekday: 1)
        #expect(february.count == 4)
        #expect(february.joined().allSatisfy { $0 != nil })
    }

    @Test func countsTheDaysThereHaveBeen() throws {
        #expect(JournalYears.daysSoFar(in: 2026, today: today) == 361)
        #expect(JournalYears.daysSoFar(in: 2026, today: try #require(JournalDay("2026-01-01"))) == 1)
        #expect(JournalYears.daysSoFar(in: 2025, today: today) == 365)
        #expect(JournalYears.daysSoFar(in: 2024, today: today) == 366)
        #expect(JournalYears.days(from: try #require(JournalDay("2026-12-01")), to: today) == 27)
        #expect(JournalYears.days(from: today, to: today) == 1)
    }

    @Test func roundsAShareWithoutHidingAnyOrClaimingAll() {
        #expect(JournalYears.percent(0, of: 365) == 0)
        #expect(JournalYears.percent(1, of: 365) == 1)
        #expect(JournalYears.percent(159, of: 361) == 44)
        #expect(JournalYears.percent(364, of: 365) == 99)
        #expect(JournalYears.percent(365, of: 365) == 100)
        #expect(JournalYears.share(of: MonthCount(year: 2026, month: 2, count: 14)) == 0.5)
        #expect(JournalYears.share(of: MonthCount(year: 2026, month: 2, count: 0)) == 0)
    }

    @Test func saysWhenTheLastEntryWas() {
        func last(_ days: Set<String>, _ months: [MonthCount] = [MonthCount(year: 2026, month: 11, count: 4)]) -> String? {
            JournalYears.lastWrote(days: days, months: months, today: today)
        }
        #expect(last(["2026-11-02", "2026-12-18"]) == "You last wrote 9 days ago")
        #expect(last(["2026-12-26"]) == "You last wrote yesterday")
        // An entry dated ahead (written from further east) isn't the last one.
        #expect(last(["2026-12-18", "2026-12-28"]) == "You last wrote 9 days ago")
        // 30 days is still counted; past that it's the month, with its year when that's another.
        #expect(last(["2026-11-27"]) == "You last wrote 30 days ago")
        #expect(last(["2026-11-26"]) == "You last wrote in \(JournalDay("2026-11-01")!.formatted(.dateTime.month(.wide)))")
        #expect(last([], [MonthCount(year: 2025, month: 10, count: 1)]) == "You last wrote in \(JournalDay("2025-10-01")!.monthTitle)")
        #expect(last([], []) == nil)
    }

    @Test func namesTheFirstYearOnlyWhenItsAnEarlierOne() {
        func first(_ years: Int...) -> Int? {
            JournalYears.firstEarlierYear(years.map { MonthCount(year: $0, month: 5, count: 2) }, today: today)
        }
        #expect(first(2026, 2025, 2011) == 2011)
        #expect(first(2025) == 2025)
        #expect(first(2026) == nil)
        #expect(first() == nil)
        // A month whose entries were all deleted doesn't count.
        #expect(JournalYears.firstEarlierYear([MonthCount(year: 2026, month: 5, count: 2), MonthCount(year: 2020, month: 5, count: 0)], today: today) == nil)
    }

    @Test func listsEveryYearUnlessThatWouldBeDecadesOfNothing() {
        #expect(JournalYears.rows(stats(first: "2023-05-02", years: [2026, 2023]), today: today) == [2026, 2025, 2024, 2023])
        #expect(JournalYears.rows(stats(first: "1970-01-01", years: [2026, 2025, 1970]), today: today) == [2026, 2025, 1970])
        #expect(JournalYears.years(stats(first: nil), today: today) == [2026])
        // A first entry dated ahead of today doesn't turn the years around.
        #expect(JournalYears.years(stats(first: "2027-01-01"), today: today) == [2026])
    }

    /// Stats' buttons: the years with an entry, and this one even before its first.
    @Test func offersTheYearsWithEntriesAndThisOne() {
        #expect(JournalYears.choices(stats(first: "2019-05-02", years: [2023, 2019]), today: today) == [2026, 2023, 2019])
        #expect(JournalYears.choices(stats(first: "2019-05-02", years: [2023, 2019]), today: today, showing: .year(2021)) == [2026, 2023, 2021, 2019])
        #expect(JournalYears.choices(stats(first: "2026-05-02", years: [2026]), today: today) == [2026])
        #expect(JournalYears.choices(stats(first: nil), today: today) == [2026])
    }

    @Test func aYearsDaysAddUp() {
        // Across the end of a month; a Saturday, a Sunday, a Monday, then a Monday on its own.
        let figures = YearFigures(year: 2026, days: ["2026-03-01", "2026-02-28", "2026-03-02", "2026-06-15"])
        #expect(figures.longestStreak == 3)
        #expect(figures.months.map(\.count) == [0, 1, 2, 0, 0, 1, 0, 0, 0, 0, 0, 0])
        #expect(figures.busiestWeekday == JournalDay("2026-06-15")!.formatted(.dateTime.weekday(.wide)))
        #expect(YearFigures(year: 2026, days: []).longestStreak == 0)
        #expect(YearFigures(year: 2026, days: []).busiestWeekday == nil)
    }

    @Test func countsMonthsWeekdaysAndHashtags() {
        let counts = AllYearsCounts(StatsHistory(today: "2026-12-27", days: [
            .init(date: "2025-12-28", words: 10, tags: ["run", "Leo"]), // a Sunday
            .init(date: "2026-12-21", words: 10, tags: ["Run"]), // a Monday
            .init(date: "2026-12-26", words: 10, tags: ["Leo", "books"]), // a Saturday
            .init(date: "2026-12-27", words: 10) // a Sunday
        ]))
        #expect(counts.months == [MonthCount(year: 2026, month: 12, count: 3), MonthCount(year: 2025, month: 12, count: 1)])
        #expect(counts.weekdays == [2, 1, 0, 0, 0, 0, 1])
        // Counted whatever the capitals, in the later spelling when two are used as much.
        #expect(counts.hashtags == [HashtagCount(tag: "Leo", count: 2), HashtagCount(tag: "Run", count: 2), HashtagCount(tag: "books", count: 1)])
    }
}
