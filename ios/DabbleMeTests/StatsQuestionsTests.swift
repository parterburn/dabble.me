import Foundation
import Testing
@testable import DabbleMe

/// The counting behind questions about Stats: every answer here is worked out by hand.
struct StatsQuestionsTests {
    /// Mondays from Wednesday June 15, 2011 to today (Wednesday December 2, 2026), plus every
    /// Friday of 2014; March entries are tagged #Silas (one in 2011 as #silas, with #hike).
    static let ledger: StatsLedger = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var day = calendar.date(from: DateComponents(year: 2011, month: 6, day: 15))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2))!
        var days: [StatsHistory.Day] = [.init(date: "2011-06-15", words: 50, tags: ["silas", "hike"])]
        while day <= end {
            let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
            if parts.weekday == 2 || (parts.year == 2014 && parts.weekday == 6) {
                days.append(.init(date: String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!), words: 100,
                                  photo: parts.day! < 8 ? true : nil, tags: parts.month == 3 ? ["Silas"] : nil))
            }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return StatsLedger(StatsHistory(today: "2026-12-02", days: days.sorted { $0.date < $1.date }))!
    }()

    @Test func averagesEntriesAYearOverFullYears() {
        let answer = Self.ledger.answer(.init(measure: .entries, math: .average, per: .year))
        // 2012–2025: 52 or 53 Mondays a year, plus 2014's 52 Fridays = 783 over 14 years.
        #expect(answer.text == "You write about 56 entries a year.")
        #expect(answer.detail == "783 entries over 14 full years, 2012 to 2025. Not counting 2011 (your first year) and 2026 so far.")
        // Asked as a total per year, it's the same average.
        #expect(Self.ledger.answer(.init(measure: .entries, per: .year)).text == answer.text)
    }

    @Test func findsTheBusiestYearAndDay() {
        let year = Self.ledger.answer(.init(measure: .entries, math: .most, per: .year))
        #expect(year.text == "Your busiest year was 2014, with 104 entries.")
        #expect(year.rows.first { $0.highlighted }?.label == "2014")
        let weekday = Self.ledger.answer(.init(measure: .entries, math: .most, per: .weekday))
        #expect(weekday.text.hasPrefix("You write most on Mondays, with "))
    }

    @Test func countsHashtagsWhateverTheirCase() {
        let answer = Self.ledger.answer(.init(measure: .hashtag, hashtag: "#SILAS"))
        // Every March Monday from 2012 to 2026 (2011's March was before the first entry), 2014's four
        // March Fridays, and 2011's #silas.
        let marchMondays = (2012...2026).reduce(0) { total, year in
            total + (1...31).filter { day in
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(identifier: "UTC")!
                return calendar.component(.weekday, from: calendar.date(from: DateComponents(year: year, month: 3, day: day))!) == 2
            }.count
        }
        #expect(answer.text == "You've written \(marchMondays + 4 + 1) entries with #Silas since June 2011.")
        #expect(marchMondays + 4 + 1 == 71)
        #expect(Self.ledger.answer(.init(measure: .hashtag, hashtag: "nobody")).text == "You haven't used #nobody in an entry.")
        #expect(Self.ledger.answer(.init(measure: .topHashtags)).rows.first?.label == "#Silas")
    }

    @Test func filtersByYear() {
        #expect(Self.ledger.answer(.init(measure: .entries, fromYear: 2014, toYear: 2014)).text == "You've written 104 entries in 2014.")
        #expect(Self.ledger.answer(.init(measure: .words, math: .average)).text == "You write about 100 words an entry.")
    }

    @Test func sayWhatItCantCount() {
        #expect(Self.ledger.answer(.init(measure: .unsupported)) == StatsLedger.unsupported)
    }

    @Test func aNewJournalHasNoFullYear() {
        let ledger = StatsLedger(StatsHistory(today: "2026-12-02", days: [.init(date: "2026-11-01", words: 10), .init(date: "2026-11-20", words: 30)]))!
        #expect(ledger.answer(.init(measure: .entries, math: .least, per: .year)).text == "You haven't written for a full year yet, so there isn't a quietest one.")
        #expect(ledger.answer(.init(measure: .entries, math: .average, per: .year)).detail == "2 entries over 32 days, at that pace.")
    }

    @Test func streaks() {
        let ledger = StatsLedger(StatsHistory(today: "2026-12-02", days: ["2026-11-01", "2026-11-02", "2026-11-03", "2026-12-01"].map { .init(date: $0, words: 1) }))!
        #expect(ledger.answer(.init(measure: .longestStreak)).text == "Your longest streak was 3 days in a row, ending November 3, 2026.")
        #expect(ledger.answer(.init(measure: .currentStreak)).text == "You're on a 1-day streak.")
    }

    @Test func anEntryDatedAheadOfTodayDoesntCrash() {
        let ledger = StatsLedger(StatsHistory(today: "2026-12-31", days: [.init(date: "2025-03-01", words: 1), .init(date: "2027-01-01", words: 1)]))!
        #expect(ledger.answer(.init(measure: .entries, math: .most, per: .year)).text == "Your busiest year was 2025, with 1 entry.")
    }

    @Test func aMonthsPaceCountsOnlyThatMonthsDays() {
        let ledger = StatsLedger(StatsHistory(today: "2026-12-02", days: ["2026-01-01", "2026-12-01", "2026-12-02"].map { .init(date: $0, words: 1) }))!
        let answer = ledger.answer(.init(measure: .entries, math: .average, per: .week, month: 12))
        #expect(answer.detail == "2 entries over 2 days, at that pace.")
    }

    @Test func followUpsKeepTheirSubject() {
        #expect(StatsQuestion(measure: .hashtag, hashtag: "Silas", fromYear: 2020, toYear: 2020).summary
            == "measure hashtag, math total, per none, hashtag Silas, fromYear 2020, toYear 2020")
    }

    @Test func aWeekdayPaceIsPerCalendarWeek() {
        // Four Sundays in January 2026, each written: one a week, not seven.
        let ledger = StatsLedger(StatsHistory(today: "2026-02-01", days: ["2026-01-04", "2026-01-11", "2026-01-18", "2026-01-25"].map { .init(date: $0, words: 1) }))!
        let answer = ledger.answer(.init(measure: .entries, math: .average, per: .week, weekday: 1))
        #expect(answer.text == "You write about 1 entry a week on Sundays.")
        #expect(answer.detail == "4 entries over 29 days, at that pace.")
    }

    @Test func weeksAskedAboutInAMonthStayInIt() {
        // An entry in every March 2025 week: no empty week elsewhere in the year wins.
        let days = ["2025-03-03", "2025-03-10", "2025-03-17", "2025-03-24", "2025-03-31"].map { StatsHistory.Day(date: $0, words: 1) }
        let ledger = StatsLedger(StatsHistory(today: "2026-02-01", days: days))!
        let answer = ledger.answer(.init(measure: .entries, math: .least, per: .week, fromYear: 2025, toYear: 2025, month: 3))
        #expect(answer.text == "4 weeks tie for the fewest, with 1 entry each. The latest was the week of Mar 24, 2025.")
        #expect(!answer.text.contains("no entries"))
    }

    @Test func wordsPerEntryByYear() {
        let ledger = StatsLedger(StatsHistory(today: "2026-02-01", days: [.init(date: "2024-05-01", words: 100), .init(date: "2025-05-01", words: 900)]))!
        let most = ledger.answer(.init(measure: .wordsPerEntry, math: .most, per: .year))
        #expect(most.text == "Your entries were longest in 2025, at about 900 words each.")
        #expect(most.detail == "About 500 words an entry overall (1,000 words over 2 entries).")
        let each = ledger.answer(.init(measure: .wordsPerEntry, math: .breakdown, per: .year))
        #expect(each.rows.map(\.count) == [900, 100])
        let average = ledger.answer(.init(measure: .wordsPerEntry, math: .average))
        #expect(average.text.hasPrefix("You write about 500 words an entry"))
        #expect(average.rows.isEmpty)
    }

    @Test func weeksBefore1970StartOnMonday() {
        let ledger = StatsLedger(StatsHistory(today: "1970-01-04", days: ["1969-12-22", "1969-12-23", "1969-12-29"].map { .init(date: $0, words: 1) }))!
        let answer = ledger.answer(.init(measure: .entries, math: .breakdown, per: .week))
        #expect(answer.rows.map(\.count) == [1, 2])
        #expect(answer.rows.map(\.label) == ["Week of Dec 29, 1969", "Week of Dec 22, 1969"])
    }

    @Test func aYearOfOneMonthIsThatMonthsDays() {
        let march = (1...31).map { StatsHistory.Day(date: String(format: "2026-03-%02d", $0), words: 1) }
        let ledger = StatsLedger(StatsHistory(today: "2026-12-02", days: [.init(date: "2026-01-01", words: 1)] + march))!
        let answer = ledger.answer(.init(measure: .entries, math: .average, per: .year, fromYear: 2026, toYear: 2026, month: 3))
        #expect(answer.text == "You write about 31 entries a year in March 2026.")
    }

    /// The reader is told the journal's month, so "this month" and "last month" resolve, with
    /// January's last month in the year before.
    @Test func instructionsCarryTheJournalMonth() {
        let january = StatsQuestionReader.instructions(hashtags: [], today: JournalDay("2026-01-14")!)
        #expect(january.contains("Today is January 2026."))
        #expect(january.contains("\"last month\" is month 12 of 2025"))
        let december = StatsQuestionReader.instructions(hashtags: [], today: JournalDay("2026-12-02")!)
        #expect(december.contains("\"This month\" is month 12 of 2026"))
        #expect(december.contains("\"last month\" is month 11 of 2026"))
    }
}
