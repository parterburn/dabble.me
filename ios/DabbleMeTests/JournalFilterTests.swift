import Foundation
import Testing
@testable import DabbleMe

/// The Journal's list narrowed to a year or a month.
@MainActor
struct JournalFilterTests {
    private let months = [
        MonthCount(year: 2026, month: 12, count: 9), MonthCount(year: 2026, month: 3, count: 1),
        MonthCount(year: 2024, month: 11, count: 20), MonthCount(year: 2024, month: 3, count: 4),
        MonthCount(year: 2019, month: 7, count: 2),
    ]

    @Test func includesAYearOrOneOfItsMonths() {
        let year = JournalFilter(year: 2024), march = JournalFilter(year: 2024, month: 3)
        #expect(months.filter(year.includes).map(\.key) == ["2024-11", "2024-03"])
        #expect(months.filter(march.includes).map(\.key) == ["2024-03"], "Not March of another year")
        #expect(march.includes(monthKey: "2024-03"))
        #expect(!march.includes(monthKey: "2024-11"))
        #expect(!year.includes(monthKey: "what"))
    }

    @Test func namesItself() {
        #expect(JournalFilter(year: 2024).shortTitle == "2024")
        #expect(JournalFilter(year: 2024, month: 3).shortTitle == "Mar 2024")
        #expect(JournalFilter(year: 2024, month: 3).title == "March 2024")
    }

    @Test func listsTheYearsWithThisOnesMonths() {
        let choices = JournalFilter.choices(months: months, chosen: nil, thisYear: 2026)
        #expect(choices.map(\.name) == ["All Entries", "2026", "December", "March", "2024", "2019"])
        #expect(choices.map(\.count) == [36, 10, 9, 1, 24, 2])
        #expect(choices.map(\.isMonth) == [false, false, true, true, false, false])
        #expect(choices[0].filter == nil)
        #expect(choices[2].filter == JournalFilter(year: 2026, month: 12))
    }

    @Test func listsTheChosenYearsMonths() {
        let names = ["All Entries", "2026", "2024", "November", "March", "2019"]
        #expect(JournalFilter.choices(months: months, chosen: JournalFilter(year: 2024), thisYear: 2026).map(\.name) == names)
        #expect(JournalFilter.choices(months: months, chosen: JournalFilter(year: 2024, month: 3), thisYear: 2026).map(\.name) == names)
        // Nothing yet this year: the newest there is.
        #expect(JournalFilter.choices(months: months, chosen: nil, thisYear: 2027).map(\.name)[1...2] == ["2026", "December"])
        #expect(JournalFilter.choices(months: [], chosen: nil, thisYear: 2026).map(\.name) == ["All Entries"])
    }

    @Test func narrowsAndComesOff() {
        let model = AppModel()
        model.setMonthsForTesting(months)
        #expect(model.shownMonths == months)
        model.filterJournal(JournalFilter(year: 2020))
        #expect(model.journalFilter == nil, "A year with nothing in it")

        let march = JournalFilter(year: 2024, month: 3)
        model.filterJournal(march)
        #expect(model.shownMonths.map(\.key) == ["2024-03"])
        model.journalMonthRequest = "2026-12"
        #expect(model.journalFilter == nil, "A month opened from Stats")

        model.filterJournal(march)
        model.journalMonthRequest = nil
        #expect(model.journalFilter == march)
        model.journalTopRequest += 1
        #expect(model.journalFilter == nil, "The Journal tab tapped again")

        model.filterJournal(march)
        model.setMonthsForTesting(months.filter { $0.key != "2019-07" })
        #expect(model.journalFilter == march, "Its entries are still there")
        model.setMonthsForTesting(months.filter { $0.key != "2024-03" })
        #expect(model.journalFilter == nil, "Its last entry went")

        model.filterJournal(JournalFilter(year: 2024))
        model.setMonthsForTesting([])
        #expect(model.journalFilter == nil, "Signed out")
    }

    @Test func anEntryWrittenOutsideItTakesItOff() {
        let model = AppModel()
        model.setMonthsForTesting(months)
        model.filterJournal(JournalFilter(year: 2024))
        model.showWritten(monthKey: "2024-05")
        #expect(model.journalFilter == JournalFilter(year: 2024))
        model.showWritten(monthKey: "2026-12")
        #expect(model.journalFilter == nil)
    }

    @Test func aMonthComesBackOnlyInItsOwnList() {
        let model = AppModel()
        model.setMonthsForTesting(months)
        model.monthAppeared("2024-03", in: nil)
        let march = JournalFilter(year: 2024, month: 3)
        model.filterJournal(march)
        // The new list's months come before the old one's go.
        model.monthAppeared("2024-03", in: march)
        model.monthDisappeared("2024-03", in: nil)
        #expect(model.isMonthVisible("2024-03"))
    }
}
