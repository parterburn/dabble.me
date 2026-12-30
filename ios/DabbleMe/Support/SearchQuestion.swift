import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A span of days to search, inclusive. Either end can be open.
struct SearchDateRange: Hashable, Sendable {
    var from: JournalDay?
    var to: JournalDay?
    /// What the chip says: "Spring 2026", "2024", "Mar 3 – Apr 9, 2025".
    var label: String

    enum Season: String, CaseIterable, Sendable {
        case spring, summer, fall, winter

        var name: String { rawValue.capitalized }
        /// The month it starts in. Winter starts in December and runs into the next year.
        var firstMonth: Int {
            switch self {
            case .spring: 3
            case .summer: 6
            case .fall: 9
            case .winter: 12
            }
        }
    }

    static func year(_ year: Int) -> SearchDateRange {
        SearchDateRange(from: day(year, 1, 1), to: day(year, 12, 31), label: String(year))
    }

    static func years(_ first: Int, _ last: Int) -> SearchDateRange {
        guard first != last else { return year(first) }
        let (low, high) = (min(first, last), max(first, last))
        return SearchDateRange(from: day(low, 1, 1), to: day(high, 12, 31), label: "\(low)–\(high)")
    }

    static func month(_ month: Int, of year: Int) -> SearchDateRange {
        let start = day(year, month, 1)
        let end = start.flatMap { lastDay(ofMonth: month, year: year, from: $0) }
        return SearchDateRange(from: start, to: end, label: "\(monthNames[month - 1]) \(year)")
    }

    /// `year`: the year the season starts in (winter 2025 is December 2025 to February 2026).
    static func season(_ season: Season, of year: Int) -> SearchDateRange {
        let start = day(year, season.firstMonth, 1)
        let endYear = season == .winter ? year + 1 : year
        let endMonth = season == .winter ? 2 : season.firstMonth + 2
        let end = day(endYear, endMonth, 1).flatMap { lastDay(ofMonth: endMonth, year: endYear, from: $0) }
        let label = season == .winter ? "Winter \(year)–\(String(year + 1).suffix(2))" : "\(season.name) \(year)"
        return SearchDateRange(from: start, to: end, label: label)
    }

    /// The last `days` days, today included.
    static func last(_ days: Int, today: JournalDay) -> SearchDateRange {
        let label = switch days {
        case 7: "Past Week"
        case 30, 31: "Past Month"
        case 365, 366: "Past Year"
        default: "Past \(days) Days"
        }
        return SearchDateRange(from: today.adding(days: -(days - 1)), to: today, label: label)
    }

    static func custom(from: JournalDay, to: JournalDay) -> SearchDateRange {
        let (low, high) = from <= to ? (from, to) : (to, from)
        let sameYear = low.iso.prefix(4) == high.iso.prefix(4)
        let short = Date.FormatStyle(timeZone: TimeZone(identifier: "UTC")!).month(.abbreviated).day()
        let long = short.year()
        let label = low == high ? low.date.formatted(long)
            : sameYear ? "\(low.date.formatted(short)) – \(high.date.formatted(long))"
            : "\(low.date.formatted(long)) – \(high.date.formatted(long))"
        return SearchDateRange(from: low, to: high, label: label)
    }

    /// The most recent season that has started by `today` (the one we're in counts).
    static func latest(_ season: Season, today: JournalDay) -> SearchDateRange {
        let (year, month) = parts(today)
        // Winter that started last December, if it's January or February.
        if season == .winter { return self.season(.winter, of: month == 12 ? year : year - 1) }
        return self.season(season, of: month >= season.firstMonth ? year : year - 1)
    }

    /// The year (that it starts in) of the season we're in now.
    static func current(today: JournalDay) -> (season: Season, year: Int) {
        let (year, month) = parts(today)
        switch month {
        case 3...5: return (.spring, year)
        case 6...8: return (.summer, year)
        case 9...11: return (.fall, year)
        case 12: return (.winter, year)
        default: return (.winter, year - 1)
        }
    }

    /// Never ends after today: "this year" means up to now.
    func clamped(to today: JournalDay) -> SearchDateRange {
        var copy = self
        if let to, to > today { copy.to = today }
        return copy
    }

    static let monthNames = ["January", "February", "March", "April", "May", "June", "July",
                             "August", "September", "October", "November", "December"]

    static func parts(_ day: JournalDay) -> (year: Int, month: Int) {
        (Int(day.iso.prefix(4)) ?? 2026, Int(day.iso.dropFirst(5).prefix(2)) ?? 1)
    }

    private static func day(_ year: Int, _ month: Int, _ day: Int) -> JournalDay? {
        guard (1...9999).contains(year), (1...12).contains(month) else { return nil }
        return JournalDay(String(format: "%04d-%02d-%02d", year, month, day))
    }

    private static func lastDay(ofMonth month: Int, year: Int, from first: JournalDay) -> JournalDay? {
        let next = month == 12 ? day(year + 1, 1, 1) : day(year, month + 1, 1)
        return next?.adding(days: -1)
    }
}

/// One thing every result must mention: a word from the search, and any other words that count
/// as the same thing ("hard": tough, rough). Sent as one `all[]` term: "hard OR tough OR rough".
struct SearchTerm: Hashable, Sendable, Identifiable {
    var word: String
    var alternatives: [String] = []
    /// One of the writer's hashtags, shown as #Sophie.
    var isHashtag = false

    var id: String { word.lowercased() }
    var label: String { isHashtag ? "#\(word)" : word }
    var query: String { ([word] + alternatives).joined(separator: " OR ") }
}

/// What a search looks for: plain text typed into the field (the usual syntax), and/or terms
/// that must all match, within an optional date range.
struct SearchFilters: Hashable, Sendable {
    var text = ""
    var terms: [SearchTerm] = []
    var dates: SearchDateRange?
    /// Apple Intelligence read these out of a question.
    var readFromQuestion = false

    var isEmpty: Bool { text.isEmpty && terms.isEmpty && dates == nil }

    var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if !text.isEmpty { items.append(URLQueryItem(name: "q", value: text)) }
        items += terms.map { URLQueryItem(name: "all[]", value: $0.query) }
        if let from = dates?.from { items.append(URLQueryItem(name: "from", value: from.iso)) }
        if let to = dates?.to { items.append(URLQueryItem(name: "to", value: to.iso)) }
        return items
    }

    /// For "No results for …".
    var summary: String {
        ([text].filter { !$0.isEmpty } + terms.map(\.label) + [dates?.label].compactMap { $0 }).joined(separator: " · ")
    }
}

/// Reads a search written as a question ("When did Sophie and I go to Hawaii?") into
/// `SearchFilters` with Apple Intelligence, on the device. The model only picks the words to look
/// for and the dates; the server does the search, and the chips show what it picked.
enum SearchQuestion {
    /// Straight, and as the keyboard types them: curly by default, others by language.
    static let quoteMarks: Set<Character> = ["\"", "“", "”", "„", "‟", "«", "»"]

    /// Worth reading as a question: not the search syntax (quotes, OR, a lone #tag), and either a
    /// question mark, three or more words, or a word about when.
    static func looksLikeQuestion(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: quoteMarks.contains), !text.contains(" OR ") else { return false }
        let words = text.split(whereSeparator: \.isWhitespace)
        if words.count == 1 { return false }
        if text.contains("?") || words.count >= 3 { return true }
        return words.contains { word in
            let word = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
            return timeWords.contains(word) || (word.count == 4 && Int(word).map { (1900...2200).contains($0) } == true)
        }
    }

    /// Turns what the model read into filters, dropping anything it made up: every word must be
    /// in the question (alternatives needn't be), and words about when or filler are left out.
    static func filters(question: String, words: [(word: String, alternatives: [String])], dates: SearchDateRange?,
                        hashtags: [String], today: JournalDay) -> SearchFilters {
        let asked = question.lowercased()
        let tagsByName = Dictionary(hashtags.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        var terms: [SearchTerm] = []
        for (raw, given) in words.prefix(4) {
            let example = given.map { $0.lowercased() }.sorted()
            // Stand-ins only for a feeling (hard: tough, rough), never a thing: "snow" came back with
            // cold, still and quiet, which match nearly everything.
            let feeling = feelingWords.contains(raw.lowercased().trimmingCharacters(in: .punctuationCharacters))
            let alternatives = !feeling || (example == exampleAlternatives && raw.lowercased() != "lonely") ? [] : given
            let word = raw.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines).union(.punctuationCharacters))
            let lowered = word.lowercased()
            // "hike" read out of "hiking": the word less its final e is in the question.
            let stem = lowered.count > 3 && lowered.hasSuffix("e") && !lowered.hasSuffix("ee") ? String(lowered.dropLast()) : lowered
            guard word.count >= 2, asked.contains(stem), !skipWords.contains(lowered), !timeWords.contains(lowered),
                  Int(word) == nil, !terms.contains(where: { $0.id == lowered }) else { continue }
            let extras = alternatives
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).filter { !quoteMarks.contains($0) } }
                .filter { $0.count >= 2 && $0.count <= 30 && $0.lowercased() != lowered && !$0.contains(" OR ") }
            var seen: Set<String> = [lowered]
            // A search for "hike" finds hikes and hiked, but not hiking. (Not for a name: Jane.)
            let ing = stem != lowered && word.first?.isLowercase == true ? [stem + "ing"] : []
            let unique = (ing + extras).filter { seen.insert($0.lowercased()).inserted }
            if let tag = tagsByName[lowered] {
                // A hashtag is a name: no stand-ins for it.
                terms.append(SearchTerm(word: tag, isHashtag: true))
            } else {
                terms.append(SearchTerm(word: word, alternatives: Array(unique.prefix(ing.count + 3))))
            }
        }
        return SearchFilters(terms: terms, dates: dates?.clamped(to: today), readFromQuestion: true)
    }

    /// The instructions' alsoMatch example, which the model copies onto unrelated words.
    static let exampleAlternatives = ["alone", "isolated"]

    /// Feelings and moods: the only words that get stand-ins.
    static let feelingWords: Set<String> = [
        "happy", "happiness", "joy", "joyful", "glad", "sad", "sadness", "unhappy", "down", "blue", "depressed", "low",
        "hard", "tough", "rough", "difficult", "bad", "awful", "terrible", "good", "great", "wonderful", "amazing",
        "lonely", "alone", "isolated", "anxious", "anxiety", "worried", "worry", "nervous", "scared", "afraid", "fear",
        "stressed", "stress", "stressful", "overwhelmed", "angry", "anger", "mad", "upset", "frustrated", "annoyed",
        "grateful", "gratitude", "thankful", "blessed", "tired", "exhausted", "drained", "burnout", "burned", "burnt",
        "excited", "proud", "hopeful", "hope", "calm", "peaceful", "relaxed", "content", "grief", "grieving", "loss",
        "hurt", "heartbroken", "guilty", "guilt", "ashamed", "shame", "jealous", "bored", "confused", "lost", "stuck",
        "motivated", "inspired", "productive", "fun", "funny", "love", "loved", "loving", "sick", "ill", "struggle",
        "struggling", "cry", "crying", "tears", "laugh", "laughing",
    ]

    /// Words about when, handled as dates and never searched for.
    static let timeWords: Set<String> = Set(SearchDateRange.monthNames.map { $0.lowercased() } + [
        "today", "yesterday", "week", "weeks", "month", "months", "year", "years", "last", "this", "ago",
        "spring", "summer", "fall", "autumn", "winter", "weekend", "weekends", "recently", "lately",
        "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
    ])

    /// Filler a search would match nearly everywhere.
    static let skipWords: Set<String> = [
        "i", "me", "my", "we", "us", "our", "and", "or", "the", "a", "an", "to", "of", "in", "on", "at", "for",
        "with", "about", "did", "do", "does", "was", "were", "is", "am", "are", "be", "been", "go", "went",
        "when", "what", "where", "who", "why", "how", "time", "times", "day", "days", "entry", "entries",
        "write", "wrote", "written", "journal", "mention", "mentioned", "talk", "talked", "any", "all",
    ]

    /// The instructions' examples, worked out for today so the model copies real years.
    static func instructions(hashtags: [String], today: JournalDay) -> String {
        let (year, month) = SearchDateRange.parts(today)
        let lastMonth = month == 1 ? 12 : month - 1
        let lastMonthYear = month == 1 ? year - 1 : year
        let lastSummer = month >= 9 ? year : year - 1
        return """
        You turn a search of someone's journal into filters. You never answer it: code runs the \
        search with the filters you pick.
        Today is \(SearchDateRange.monthNames[month - 1]) \(year). "This year" is \(year), "last year" is \(year - 1). \
        "Last month" is month \(lastMonth) of \(lastMonthYear).
        words: every name, place, thing and activity in the search, as an entry about it would \
        say them, copied from the search. Use a word's simplest form ("hike", not "hiking"). Leave out filler (I, \
        did, go, time, days) and anything about when. alsoMatch: up to 3 other words that would be \
        written instead for a feeling or idea (for "lonely": alone, isolated); none for a name, place, \
        thing or activity.
        Dates: only when the search says when. Seasons are spring (Mar-May), summer (Jun-Aug), fall \
        (Sep-Nov), winter (Dec-Feb, with the year it starts in).
        Their hashtags include: \(hashtags.prefix(40).map { "#" + $0 }.joined(separator: ", ")).
        Examples:
        - "When did Sophie and I go to Hawaii?" → words Sophie, Hawaii
        - "lonely days last spring" → words lonely (alsoMatch alone, isolated), season spring, fromYear \(year - (month >= 6 ? 0 : 1))
        - "camping trips in 2019" → words camp, fromYear 2019, toYear 2019
        - "worried about money at work" → words worried (alsoMatch anxious, stressed), money, work
        - "Leo's soccer games with Dad" → words Leo, soccer, game, Dad
        - "dinners with Mom last month" → words dinner, Mom, month \(lastMonth), fromYear \(lastMonthYear), toYear \(lastMonthYear)
        - "what did I write last summer" → no words, season summer, fromYear \(lastSummer)
        - "beach days 2015 to 2018" → words beach, fromYear 2015, toYear 2018
        - "anything about work this week" → words work, withinLastDays 7
        """
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    @Generable
    struct ReadSearch {
        @Guide(description: "Words an entry about it would contain, copied from the search", .maximumCount(4))
        var words: [Word]
        @Guide(description: "First calendar year the search is about, or 0 if it doesn't say")
        var fromYear: Int
        @Guide(description: "Last calendar year (the same as fromYear for one year), or 0")
        var toYear: Int
        @Guide(description: "1-12 for one month (March = 3), or 0")
        var month: Int
        @Guide(description: "A season it names, or none")
        var season: Season
        @Guide(description: "For \"this week\", \"recently\", \"the past few days\": how many days back (7, 30), or 0")
        var withinLastDays: Int

        @Generable
        struct Word {
            @Guide(description: "The word, as written in the search")
            var word: String
            @Guide(description: "Up to 3 other words written for the same feeling or idea; empty for a name, place, thing or activity", .maximumCount(3))
            var alsoMatch: [String]
        }

        @Generable
        enum Season: String { case none, spring, summer, fall, winter }
    }
    #endif

    /// The model's dates as a range, each part kept only if the question says it: the model
    /// fills these in for questions that never mention when ("When did Sophie and I go to
    /// Hawaii?" came back as November 2026), so a year needs its digits (or "this/last year"), a
    /// month its name (or "this/last month"), a season its name, and a span "this week",
    /// "recently" and the like. Nothing said about when: no dates. A year in the future or before
    /// 1900 is dropped. The narrowest part wins: span, then month, then season, then years.
    static func dates(question: String, fromYear: Int, toYear: Int, month: Int, season: String, withinLastDays: Int,
                      today: JournalDay) -> SearchDateRange? {
        let asked = " " + question.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }.reduce(into: "") { $0.append($1) } + " "
        func says(_ words: String...) -> Bool { words.contains { asked.contains(" \($0) ") } }
        let (thisYear, nowMonth) = SearchDateRange.parts(today)
        let valid = 1900...thisYear
        func grounded(_ year: Int) -> Int? {
            guard valid.contains(year) else { return nil }
            if says(String(year)) { return year }
            if year == thisYear, says("this year") { return year }
            if year == thisYear - 1, says("last year") { return year }
            return nil
        }
        let first = grounded(fromYear)
        let last = grounded(toYear)
        let oneYear: Int? = first == last || last == nil || first == nil ? first ?? last : nil

        if says("yesterday"), let day = today.adding(days: -1) {
            return SearchDateRange(from: day, to: day, label: "Yesterday")
        }
        if says("today") { return SearchDateRange(from: today, to: today, label: "Today") }
        // "The past 30 days", "last 2 weeks": the number is in the question, so it's counted here.
        if let match = asked.firstMatch(of: #/(?:past|last) (\d{1,3}) (day|week|month)s? /#),
           let count = Int(match.1), count > 0 {
            let days = count * (match.2 == "week" ? 7 : match.2 == "month" ? 30 : 1)
            return .last(min(days, 3660), today: today)
        }
        if says("past year") { return .last(365, today: today) }
        if says("this week", "last week", "past week", "recently", "lately", "past few", "few days", "past month") {
            // The model sometimes leaves the number at 0 for "recently".
            if (1...366).contains(withinLastDays) { return .last(withinLastDays, today: today) }
            return .last(says("this week", "last week", "past week", "few days") ? 7 : 30, today: today)
        }
        if (1...12).contains(month) {
            let name = SearchDateRange.monthNames[month - 1].lowercased()
            let thisOrLast = month == nowMonth ? says("this month") : month == (nowMonth == 1 ? 12 : nowMonth - 1) && says("last month")
            let short = String(name.prefix(3))
            if says(name, short) || (month == 9 && says("sept")) || thisOrLast {
                if let year = oneYear { return .month(month, of: year) }
                if says("last month"), month != nowMonth { return .month(month, of: nowMonth == 1 ? thisYear - 1 : thisYear) }
                // The most recent one that has started.
                return .month(month, of: month <= nowMonth ? thisYear : thisYear - 1)
            }
        }
        if let named = SearchDateRange.Season(rawValue: season), says(season) || (named == .fall && says("autumn")) {
            if let year = oneYear { return .season(named, of: year) }
            // A season on its own ("first snow of winter") means any winter, so no dates.
            if first == nil, last == nil, says("this \(season)", "last \(season)") || (named == .fall && says("this autumn", "last autumn")) {
                // "Last winter" said in December is the winter before this one.
                let now = SearchDateRange.current(today: today)
                if now.season == named, says("last \(season)") || (named == .fall && says("last autumn")) {
                    return .season(named, of: now.year - 1)
                }
                return .latest(named, today: today)
            }
        }
        switch (first, last) {
        case let (first?, last?): return .years(first, last)
        case let (first?, nil): return .year(first)
        case let (nil, last?): return .year(last)
        default: return nil
        }
    }

    /// Reads `text`, or throws `JournalIntelligence.Failure.unavailable` without the model.
    @MainActor
    static func read(_ text: String, hashtags: [String], today: JournalDay) async throws -> SearchFilters {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), SystemLanguageModel.default.isAvailable {
            let session = LanguageModelSession(instructions: instructions(hashtags: hashtags, today: today))
            do {
                let read = try await session.respond(to: "Search: \(text)", generating: ReadSearch.self,
                                                     options: GenerationOptions(samplingMode: .greedy)).content
                let range = dates(question: text, fromYear: read.fromYear, toYear: read.toYear, month: read.month,
                                  season: read.season.rawValue, withinLastDays: read.withinLastDays, today: today)
                return filters(question: text, words: read.words.map { ($0.word, $0.alsoMatch) }, dates: range,
                               hashtags: hashtags, today: today)
            } catch let error as LanguageModelSession.GenerationError {
                switch error {
                case .guardrailViolation, .refusal: throw JournalIntelligence.Failure.declined
                default: throw error
                }
            }
        }
        #endif
        throw JournalIntelligence.Failure.unavailable
    }
}
