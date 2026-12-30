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
        // As the iPhone's keyboard types them, in English and other languages.
        #expect(!SearchQuestion.looksLikeQuestion("“went to the beach”"))
        #expect(!SearchQuestion.looksLikeQuestion("„went to the beach‟"))
        #expect(!SearchQuestion.looksLikeQuestion("«went to the beach»"))
    }

    @Test func dropsQuoteMarksFromAlternatives() {
        let filters = SearchQuestion.filters(question: "hard days last spring",
                                             words: [("hard", ["“brutal”", "\"awful\"", "«grim»"])],
                                             dates: nil, hashtags: [], today: Self.today)
        #expect(filters.terms.first?.alternatives == ["brutal", "awful", "grim"])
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
        func range(_ question: String, _ fromYear: Int = 0, _ toYear: Int = 0, month: Int = 0, season: String = "none",
                   days: Int = 0) -> SearchDateRange? {
            SearchQuestion.dates(question: question, fromYear: fromYear, toYear: toYear, month: month, season: season,
                                 withinLastDays: days, today: Self.today)
        }
        #expect(range("camping trips in 2019", 2019, 2019) == .year(2019))
        #expect(range("beach days 2015 to 2018", 2015, 2018)?.label == "2015–2018")
        #expect(range("beach days 2015 to 2018", 2015, 2018)?.to?.iso == "2018-12-31")
        #expect(range("hikes last year", 2025, 2025) == .year(2025))
        #expect(range("what did I write last summer", 2026, 2026, month: 11, season: "summer")?.label == "Summer 2026")
        #expect(range("hard days last spring", 2026, month: 3, season: "spring")?.label == "Spring 2026")
        #expect(range("first snow of winter", season: "winter") == nil)
        #expect(range("this winter", season: "winter")?.label == "Winter 2026–27")
        #expect(range("skiing in the winter of 2025", 2025, 2025, season: "winter")?.to?.iso == "2026-02-28")
        #expect(range("February 2024", 2024, 2024, month: 2)?.to?.iso == "2024-02-29")
        #expect(range("Thanksgiving in November", month: 11)?.label == "November 2026")
        // The narrowest part said wins.
        #expect(range("dinners with Mom last month", 2026, month: 11, season: "fall", days: 30)?.label == "November 2026")
        #expect(range("anything about work this week", 2026, days: 7)?.from?.iso == "2026-12-10")
        // Dates the question never mentions (the model fills them in anyway).
        #expect(range("When did Sophie and I go to Hawaii?", 2026, 2026, month: 11) == nil)
        #expect(range("times I felt anxious about money", 2026, month: 11, season: "winter", days: 30) == nil)
        #expect(range("camping trips in 2019", 2019, 2019, season: "fall") == .year(2019))
        #expect(range("beach days", days: 30) == nil)
        #expect(range("trips in 2031", 2031, 2031) == nil)
        // "Last winter" in December is the one before the winter we're in.
        #expect(range("lonely nights last winter", 2026, month: 11, season: "winter")?.label == "Winter 2025–26")
        #expect(range("hiking in the fall", 2026, season: "fall") == nil)
        #expect(range("work stress recently", season: "winter")?.label == "Past Month")
        #expect(range("hiking in the past 30 days")?.label == "Past Month")
        #expect(range("hiking yesterday", days: 1)?.from?.iso == "2026-12-15")
        #expect(range("hiking yesterday")?.to?.iso == "2026-12-15")
        #expect(range("what happened today")?.label == "Today")
        #expect(range("hiking in Jan 2024", 2024, 2024, month: 1)?.label == "January 2024")
        #expect(range("Sept 2019", 2019, 2019, month: 9)?.label == "September 2019")
        #expect(range("dinners the last 2 weeks", days: 7)?.from?.iso == "2026-12-03")
        #expect(range("trips in the past year", 2026)?.label == "Past Year")
    }

    @Test func standInsOnlyForFeelings() {
        let filters = SearchQuestion.filters(
            question: "first snow, anxious", words: [("snow", ["cold", "quiet"]), ("first", ["initial"]), ("anxious", ["worried", "tense"])],
            dates: nil, hashtags: [], today: Self.today)
        #expect(filters.terms.map(\.query) == ["snow", "first", "anxious OR worried OR tense"])
    }

    @Test func dropsTheExamplesStandIns() {
        let filters = SearchQuestion.filters(
            question: "sad, then a lonely hike", words: [("sad", ["alone", "isolated"]), ("lonely", ["alone", "isolated"]),
                                                          ("work", ["anxious", "stressed"])],
            dates: nil, hashtags: [], today: Self.today)
        #expect(filters.terms.map(\.query) == ["sad", "lonely OR alone OR isolated"])
        let stress = SearchQuestion.filters(question: "work stress", words: [("work", ["anxious", "stressed"]), ("stress", ["anxious", "stressed"])],
                                            dates: nil, hashtags: [], today: Self.today)
        #expect(stress.terms.map(\.query) == ["work", "stress OR anxious OR stressed"])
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
