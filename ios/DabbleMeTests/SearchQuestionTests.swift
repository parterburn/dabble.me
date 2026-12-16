import Foundation
import Testing
@testable import DabbleMe

/// Search questions: what's worth reading with the model, and the checks on what it reads.
struct SearchQuestionTests {
    static let today = JournalDay("2026-12-16")!

    @Test func readsSentencesButNotSearchSyntax() {
        #expect(SearchQuestion.looksLikeQuestion("When did Sophie and I go to Hawaii?"))
        #expect(SearchQuestion.looksLikeQuestion("hard days last spring"))
        #expect(SearchQuestion.looksLikeQuestion("hiking 2019"))
        #expect(SearchQuestion.looksLikeQuestion("beach summer"))
        #expect(!SearchQuestion.looksLikeQuestion("hiking"))
        #expect(!SearchQuestion.looksLikeQuestion("#Sophie"))
        #expect(!SearchQuestion.looksLikeQuestion("hiking camping"))
        #expect(!SearchQuestion.looksLikeQuestion("hiking OR camping trip"))
        #expect(!SearchQuestion.looksLikeQuestion("\"went to the beach\""))
    }

    @Test func keepsOnlyWordsFromTheQuestion() {
        let filters = SearchQuestion.filters(
            question: "When did Sophie and I go to Hawaii?",
            words: [("Sophie", ["Soph"]), ("Hawaii", []), ("vacation", []), ("I", []), ("go", [])],
            dates: nil, hashtags: ["sophie"], today: Self.today)
        #expect(filters.terms.map(\.label) == ["#sophie", "Hawaii"])
        // A hashtag is a name: no stand-ins.
        #expect(filters.terms.first?.query == "sophie")
        #expect(filters.readFromQuestion)
    }

    @Test func keepsAlternativesForFeelingsAndDropsTimeWords() {
        let filters = SearchQuestion.filters(
            question: "hard days last spring", words: [("hard", ["tough", "rough", "difficult", "awful"]), ("spring", []), ("days", [])],
            dates: .season(.spring, of: 2026), hashtags: [], today: Self.today)
        #expect(filters.terms.count == 1)
        #expect(filters.terms[0].query == "hard OR tough OR rough OR difficult")
        #expect(filters.dates?.label == "Spring 2026")
        let items = filters.queryItems
        #expect(items.contains(URLQueryItem(name: "all[]", value: "hard OR tough OR rough OR difficult")))
        #expect(items.contains(URLQueryItem(name: "from", value: "2026-03-01")))
        #expect(items.contains(URLQueryItem(name: "to", value: "2026-05-31")))
        #expect(!items.contains { $0.name == "q" })
    }

    @Test func findsHikingForHike() {
        let filters = SearchQuestion.filters(question: "hiking with Leo in 2019", words: [("hike", []), ("Leo", [])],
                                             dates: .year(2019), hashtags: [], today: Self.today)
        #expect(filters.terms.map(\.query) == ["hike OR hiking", "Leo"])
    }

    @Test func turnsTheModelsDatesIntoRanges() {
        func range(_ fromYear: Int = 0, _ toYear: Int = 0, month: Int = 0, season: String = "none", days: Int = 0) -> SearchDateRange? {
            SearchQuestion.dates(fromYear: fromYear, toYear: toYear, month: month, season: season, withinLastDays: days, today: Self.today)
        }
        #expect(range(2019, 2019) == .year(2019))
        #expect(range(2015, 2018)?.label == "2015–2018")
        #expect(range(2015, 2018)?.to?.iso == "2018-12-31")
        #expect(range(2026, 2026, season: "summer")?.label == "Summer 2026")
        #expect(range(season: "winter")?.label == "Winter 2026–27")
        #expect(range(2025, 2025, season: "winter")?.to?.iso == "2026-02-28")
        #expect(range(2024, 2024, month: 2)?.to?.iso == "2024-02-29")
        #expect(range(month: 11)?.label == "November 2026")
        #expect(range(days: 7)?.from?.iso == "2026-12-10")
        // Nothing said about when, or a year that can't be right.
        #expect(range() == nil)
        #expect(range(2031, 2031) == nil)
    }

    @Test func picksTheLatestSeasonThatHasStarted() {
        let march = JournalDay("2026-03-05")!
        #expect(SearchDateRange.latest(.spring, today: march).label == "Spring 2026")
        #expect(SearchDateRange.latest(.summer, today: march).label == "Summer 2025")
        #expect(SearchDateRange.latest(.winter, today: march).label == "Winter 2025–26")
        #expect(SearchDateRange.current(today: JournalDay("2027-01-10")!) == (.winter, 2026))
    }

    @Test func customRangesReadNaturally() {
        let range = SearchDateRange.custom(from: JournalDay("2025-04-09")!, to: JournalDay("2025-03-03")!)
        #expect(range.from?.iso == "2025-03-03")
        #expect(range.label == "Mar 3 – Apr 9, 2025")
        #expect(SearchDateRange.year(2026).clamped(to: Self.today).to == Self.today)
    }
}
