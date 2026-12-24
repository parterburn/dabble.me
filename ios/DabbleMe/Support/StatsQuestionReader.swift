import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Turns a question about Stats into a `StatsQuestion` with Apple Intelligence, on the device.
/// The model only reads the question (never the counts) and fills in what to count, with guided
/// generation so it can only pick from what `StatsLedger` knows how to count; the ledger works
/// out the number. A question it can't place comes back `.unsupported`, and is said so plainly.
enum StatsQuestionReader {
    /// `previous`: the last question asked and the query it was read as, so a follow-up ("and in
    /// 2020?", then "and 2021?") keeps its subject however many follow it.
    /// `hashtags`: the writer's hashtags, so "Silas" can be read as #Silas.
    static func read(_ text: String, previous: (text: String, query: StatsQuestion)?, hashtags: [String], today: JournalDay) async throws -> StatsQuestion {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), SystemLanguageModel.default.isAvailable {
            let session = LanguageModelSession(instructions: instructions(hashtags: hashtags, today: today))
            var prompt = ""
            if let previous {
                prompt += "Previous question (only for context if this one follows up on it): \(previous.text)\n"
                prompt += "It was read as: \(previous.query.summary). A follow-up keeps everything from it that it doesn't change.\n"
            }
            prompt += "Question: \(text)"
            do {
                let read = try await session.respond(to: prompt, generating: ReadQuestion.self,
                                                     options: GenerationOptions(samplingMode: .greedy)).content
                return read.question
            } catch let error as LanguageModelSession.GenerationError {
                switch error {
                case .guardrailViolation, .refusal: return StatsQuestion(measure: .unsupported)
                default: throw error
                }
            }
        }
        #endif
        throw JournalIntelligence.Failure.unavailable
    }

    /// The journal's today, so "this month" and "last month" (January's being the previous
    /// December) resolve as well as "this year".
    static func instructions(hashtags: [String], today: JournalDay) -> String {
        let year = Int(today.iso.prefix(4)) ?? 2026
        let month = Int(today.iso.dropFirst(5).prefix(2)) ?? 1
        let lastMonth = month == 1 ? 12 : month - 1
        let lastMonthYear = month == 1 ? year - 1 : year
        return """
        You turn a question about someone's journaling stats into a query. You never answer it or \
        do any math: code counts the answer from the query.
        Today is \(monthNames[month - 1]) \(year). "This year" is \(year), "last year" is \(year - 1). \
        "This month" is month \(month) of \(year) (month \(month), fromYear \(year), toYear \(year)); \
        "last month" is month \(lastMonth) of \(lastMonthYear) (month \(lastMonth), fromYear \(lastMonthYear), toYear \(lastMonthYear)).
        Entries are journal entries (one per day). Words are the words written in them. Photos are \
        entries with a photo. A hashtag is a tag like #Silas in an entry.
        Their hashtags include: \(hashtags.prefix(40).map { "#" + $0 }.joined(separator: ", ")).
        If they ask about a person, place or topic that's one of their hashtags (with or without \
        the #), use measure "hashtag" with it. Questions about feelings, what they wrote about, \
        people who aren't hashtags, or anything that isn't a count are "unsupported".
        Examples:
        - "How many entries do I write per year on average?" → entries, average, per year
        - "Which month did I write the most?" → entries, most, per month
        - "What's my quietest year?" → entries, least, per year
        - "How many entries did I write in 2020?" → entries, total, fromYear 2020, toYear 2020
        - "How many entries did I write this month?" → entries, total, month \(month), fromYear \(year), toYear \(year)
        - "Entries by year" → entries, breakdown, per year
        - "How often do I write on Sundays?" → entries, total, weekday 1
        - "How many times have I mentioned Silas?" → hashtag Silas, total
        - "What are my top hashtags?" → topHashtags
        - "How long are my entries?" → wordsPerEntry
        - "What's my longest streak?" → longestStreak
        - "When did I start journaling?" → firstEntry
        - "Am I happier than last year?" → unsupported
        """
    }

    private static let monthNames = ["January", "February", "March", "April", "May", "June", "July",
                                     "August", "September", "October", "November", "December"]

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    @Generable
    struct ReadQuestion {
        @Guide(description: "What to count")
        var measure: Measure
        @Guide(description: "total: how many in all. average: on average per period. most/least: the busiest or quietest period. breakdown: each period's count.")
        var math: Math
        @Guide(description: "What to group by for an average, most, least or breakdown; none for a plain total")
        var per: Period
        @Guide(description: "The hashtag without #, for measure hashtag (or firstEntry with a hashtag); empty otherwise")
        var hashtag: String
        @Guide(description: "First calendar year asked about, or 0 for no limit")
        var fromYear: Int
        @Guide(description: "Last calendar year asked about (the same as fromYear for one year), or 0 for no limit")
        var toYear: Int
        @Guide(description: "1-12 to count only that month (e.g. March = 3), or 0")
        var month: Int
        @Guide(description: "1 (Sunday) to 7 (Saturday) to count only that day of the week, or 0")
        var weekday: Int

        @Generable
        enum Measure: String {
            case entries, words, photos, hashtag, topHashtags, wordsPerEntry, longestStreak, currentStreak, firstEntry, unsupported
        }

        @Generable
        enum Math: String { case total, average, most, least, breakdown }

        @Generable
        enum Period: String { case none, year, month, week, weekday }

        var question: StatsQuestion {
            StatsQuestion(
                measure: StatsQuestion.Measure(rawValue: measure.rawValue) ?? .unsupported,
                math: StatsQuestion.Math(rawValue: math.rawValue) ?? .total,
                per: StatsQuestion.Period(rawValue: per.rawValue) ?? .none,
                hashtag: hashtag.isEmpty ? nil : hashtag,
                fromYear: (1...9999).contains(fromYear) ? fromYear : nil,
                toYear: (1...9999).contains(toYear) ? toYear : nil,
                month: (1...12).contains(month) ? month : nil,
                weekday: (1...7).contains(weekday) ? weekday : nil
            )
        }
    }
    #endif
}
