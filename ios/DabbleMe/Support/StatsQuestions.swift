import Foundation

/// GET /api/v1/stats/entries: every day with an entry (its words, whether it has a photo, its
/// hashtags; never its text), for answering questions about Stats by counting.
struct StatsHistory: Decodable, Sendable {
    /// The journal's today (YYYY-MM-DD), in its time zone.
    let today: String
    /// Oldest first, one per day.
    let days: [Day]

    struct Day: Decodable, Sendable {
        let date: String
        let words: Int
        var photo: Bool? = nil
        var tags: [String]? = nil
    }
}

/// A question about Stats, as something to count: Apple Intelligence turns the writer's words
/// into one of these (or a sample question is one already), and `StatsLedger` works out the
/// answer from the real numbers. The model never does the math or writes the number.
struct StatsQuestion: Equatable, Sendable {
    enum Measure: String, CaseIterable, Sendable {
        /// Entries (days written; two on one day count once, as the Entries tile counts them).
        case entries
        case words
        /// Entries with a photo.
        case photos
        /// Entries with one hashtag (`hashtag`).
        case hashtag
        /// Which hashtags, most used first.
        case topHashtags
        case wordsPerEntry
        case longestStreak
        case currentStreak
        /// The first entry (with `hashtag`: the first with that hashtag).
        case firstEntry
        /// Not something the stats can count.
        case unsupported
    }

    enum Math: String, CaseIterable, Sendable { case total, average, most, least, breakdown }
    enum Period: String, CaseIterable, Sendable { case none, year, month, week, weekday }

    var measure: Measure
    var math: Math = .total
    var per: Period = .none
    var hashtag: String? = nil
    /// Calendar years, both included.
    var fromYear: Int? = nil
    var toYear: Int? = nil
    /// 1–12: only that month (of every year in range).
    var month: Int? = nil
    /// 1 (Sunday) – 7 (Saturday): only that day of the week.
    var weekday: Int? = nil
}

extension StatsQuestion {
    /// The query in words, for reading a follow-up ("and in 2020?") against it.
    var summary: String {
        var parts = ["measure \(measure.rawValue)", "math \(math.rawValue)", "per \(per.rawValue)"]
        if let hashtag { parts.append("hashtag \(hashtag)") }
        if let fromYear { parts.append("fromYear \(fromYear)") }
        if let toYear { parts.append("toYear \(toYear)") }
        if let month { parts.append("month \(month)") }
        if let weekday { parts.append("weekday \(weekday)") }
        return parts.joined(separator: ", ")
    }
}

/// What's shown for a question: a sentence with the number, a line on how it was counted, and
/// (for a breakdown, or the busiest/quietest) the counts behind it.
struct StatsAnswer: Equatable, Sendable {
    var text: String
    var detail: String? = nil
    var rows: [Row] = []

    struct Row: Equatable, Sendable, Identifiable {
        let label: String
        let count: Int
        var highlighted = false
        var id: String { label }
    }
}

/// The journal's days, counted. Everything is worked out here, in plain code, from the server's
/// rows: totals, averages, busiest and quietest periods, hashtags, streaks.
struct StatsLedger: Sendable {
    struct Day: Sendable {
        let year: Int, month: Int, day: Int
        /// 1 (Sunday) – 7 (Saturday).
        let weekday: Int
        /// Days since 1970-01-01, for spans and streaks.
        let ordinal: Int
        let words: Int
        let photo: Bool
        /// As written; matched without regard to case.
        let tags: [String]
    }

    let days: [Day]
    let today: Day

    init?(_ history: StatsHistory) {
        guard let today = Self.day(history.today, words: 0, photo: false, tags: []) else { return nil }
        self.today = today
        days = history.days.compactMap { Self.day($0.date, words: $0.words, photo: $0.photo ?? false, tags: $0.tags ?? []) }
            .sorted { $0.ordinal < $1.ordinal }
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static func day(_ iso: String, words: Int, photo: Bool, tags: [String]) -> Day? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        return Day(year: parts[0], month: parts[1], day: parts[2], weekday: calendar.component(.weekday, from: date),
                   ordinal: Int((date.timeIntervalSince1970 / 86_400).rounded(.down)), words: words, photo: photo, tags: tags)
    }

    // MARK: - Answering

    func answer(_ question: StatsQuestion) -> StatsAnswer {
        var question = question
        if let tag = question.hashtag?.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), !tag.isEmpty {
            question.hashtag = tag
        } else {
            question.hashtag = nil
        }
        // A year range given backwards, or one wholly in the future.
        if let from = question.fromYear, let to = question.toYear, from > to { (question.fromYear, question.toYear) = (to, from) }
        if question.measure == .hashtag, question.hashtag == nil { question.measure = .topHashtags }
        if question.measure == .entries, question.hashtag != nil { question.measure = .hashtag }
        // "On average" with nothing to average over: words per entry, or entries a year. Words per
        // entry is already an average per entry, so it stays ungrouped.
        if question.math == .average, question.per == .none {
            if question.measure == .words { question.measure = .wordsPerEntry } else if question.measure != .wordsPerEntry { question.per = .year }
        }
        // Most/least/each with nothing to group by: by year.
        if [.most, .least, .breakdown].contains(question.math), question.per == .none,
           [.entries, .words, .photos, .hashtag, .wordsPerEntry].contains(question.measure) {
            question.per = .year
        }

        guard let first = days.first else { return StatsAnswer(text: "There aren't any entries to count yet.") }
        let canonicalTag = question.hashtag.flatMap(spelling(of:))
        if question.measure == .hashtag || (question.measure == .firstEntry && question.hashtag != nil), canonicalTag == nil {
            return StatsAnswer(text: "You haven't used #\(question.hashtag ?? "") in an entry.",
                               detail: "Hashtags are matched exactly (any capitalization). Names written without a # aren't counted.")
        }
        if let tag = canonicalTag { question.hashtag = tag }

        let inRange = days.filter { matches($0, question) }
        switch question.measure {
        case .unsupported:
            return Self.unsupported
        case .topHashtags:
            return topHashtags(in: inRange, question: question)
        case .wordsPerEntry where question.per != .none:
            return wordsPerEntry(inRange, question: question, first: first)
        case .wordsPerEntry:
            guard !inRange.isEmpty else { return nothingIn(question) }
            let words = inRange.reduce(0) { $0 + $1.words }
            let average = Int((Double(words) / Double(inRange.count)).rounded())
            return StatsAnswer(text: "You write about \(average.formatted()) words an entry\(scope(question, first: first, since: false)).",
                               detail: "\(words.formatted()) words over \(plural(inRange.count, "entry", "entries")).")
        case .longestStreak:
            return longestStreak(in: inRange, question: question, first: first)
        case .currentStreak:
            return currentStreak()
        case .firstEntry:
            let from = question.hashtag == nil ? inRange : inRange.filter { has($0, question.hashtag) }
            guard let earliest = from.first else { return nothingIn(question) }
            let thing = question.hashtag.map { "first entry with #\($0)" } ?? "first entry"
            return StatsAnswer(text: "Your \(thing)\(scope(question, first: first, since: false)) was on \(long(earliest)).",
                               detail: "\(ago(earliest)) ago.")
        case .entries, .words, .photos, .hashtag:
            return count(inRange, question: question, first: first)
        }
    }

    static let unsupported = StatsAnswer(
        text: "That's not something I can count. I can answer questions about how many entries, words, photos and hashtags you've written, by year, month or day of the week, and your streaks.",
        detail: "Your entries' words aren't read for these answers, only their counts."
    )

    // MARK: - Counting

    private func matches(_ day: Day, _ question: StatsQuestion) -> Bool {
        if let from = question.fromYear, day.year < from { return false }
        if let to = question.toYear, day.year > to { return false }
        if let month = question.month, day.month != month { return false }
        if let weekday = question.weekday, day.weekday != weekday { return false }
        return true
    }

    private func value(_ day: Day, _ question: StatsQuestion) -> Int {
        switch question.measure {
        case .words: day.words
        case .photos: day.photo ? 1 : 0
        case .hashtag: has(day, question.hashtag) ? 1 : 0
        default: 1
        }
    }

    private func has(_ day: Day, _ tag: String?) -> Bool {
        guard let tag else { return false }
        return day.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
    }

    /// The tag as it's most often written, if it's been used at all.
    private func spelling(of tag: String) -> String? {
        var spellings: [String: Int] = [:]
        for day in days {
            for written in day.tags where written.caseInsensitiveCompare(tag) == .orderedSame { spellings[written, default: 0] += 1 }
        }
        return spellings.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key
    }

    /// A period in the span the question covers, with its total.
    private struct Bucket {
        let key: Int
        let label: String
        var total = 0
        /// Not all of it has been lived yet (this year so far), or it began before the first
        /// entry (the first year): its total isn't a fair one to average or call the quietest.
        var partial = false
    }

    /// Totals for each year, month or week from the first entry (or the range's start) to today
    /// (or the range's end), empty ones too; or for each day of the week.
    private func buckets(_ inRange: [Day], question: StatsQuestion, first: Day) -> [Bucket] {
        let startYear = max(question.fromYear ?? first.year, first.year)
        let endYear = min(question.toYear ?? today.year, today.year)
        guard startYear <= endYear else { return [] }
        var buckets: [Bucket] = []
        switch question.per {
        case .none:
            return []
        case .year:
            for year in startYear...endYear {
                buckets.append(Bucket(key: year, label: String(year),
                                      partial: year == today.year || (year == first.year && !(first.month == 1 && first.day == 1))))
            }
            // (An entry dated ahead of today, say January 1 written on December 31, has no bucket.)
            for day in inRange where buckets.indices.contains(day.year - startYear) {
                buckets[day.year - startYear].total += value(day, question)
            }
        case .month:
            let start = startYear == first.year ? first.month : 1
            let end = endYear == today.year ? today.month : 12
            var key = startYear * 12 + start - 1
            while key <= endYear * 12 + end - 1 {
                let (year, month) = (key / 12, key % 12 + 1)
                if question.month == nil || question.month == month {
                    let isFirst = year == first.year && month == first.month && first.day != 1
                    buckets.append(Bucket(key: key, label: "\(Self.monthName(month)) \(year)",
                                          partial: (year == today.year && month == today.month) || isFirst))
                }
                key += 1
            }
            var index: [Int: Int] = [:]
            for (offset, bucket) in buckets.enumerated() { index[bucket.key] = offset }
            for day in inRange {
                if let offset = index[day.year * 12 + day.month - 1] { buckets[offset].total += value(day, question) }
            }
        case .week:
            // Monday-to-Sunday weeks, labeled by their Monday.
            // 1970-01-01 was a Thursday; days before it have negative ordinals, so the remainder is
            // kept in 0...6.
            func monday(_ ordinal: Int) -> Int { ordinal - (((ordinal + 3) % 7) + 7) % 7 }
            let startDay = startYear == first.year ? first.ordinal : (Self.day(String(format: "%04d-01-01", startYear), words: 0, photo: false, tags: [])?.ordinal ?? first.ordinal)
            let endDay = endYear == today.year ? today.ordinal : (Self.day(String(format: "%04d-12-31", endYear), words: 0, photo: false, tags: [])?.ordinal ?? today.ordinal)
            var week = monday(startDay)
            while week <= endDay {
                // Asked about one month: only the weeks with a day in it, and those that run
                // into another month count as partial (not fair to call the quietest).
                let inMonth = (week...week + 6).filter { coveredDay($0, question, weekdays: false) }.count
                if inMonth > 0 {
                    let date = Date(timeIntervalSince1970: Double(week) * 86_400)
                    let label = "Week of " + Self.calendar.dateComponents([.year, .month, .day], from: date).shortLabel
                    buckets.append(Bucket(key: week, label: label, partial: week + 6 > endDay || week < startDay || inMonth < 7))
                }
                week += 7
            }
            var index: [Int: Int] = [:]
            for (offset, bucket) in buckets.enumerated() { index[bucket.key] = offset }
            for day in inRange {
                if let offset = index[monday(day.ordinal)] { buckets[offset].total += value(day, question) }
            }
        case .weekday:
            // Monday first.
            buckets = [2, 3, 4, 5, 6, 7, 1].map { Bucket(key: $0, label: Self.weekdayName($0) + "s") }
            for day in inRange {
                if let offset = buckets.firstIndex(where: { $0.key == day.weekday }) { buckets[offset].total += value(day, question) }
            }
        }
        return buckets
    }

    private func count(_ inRange: [Day], question: StatsQuestion, first: Day) -> StatsAnswer {
        let total = inRange.reduce(0) { $0 + value($1, question) }
        let noun = { (count: Int) in self.noun(question, count) }
        switch question.math {
        case .total:
            if question.per != .none, question.per != .weekday {
                // "How many entries a year?" asked as a total: the average is what's meant.
                var average = question
                average.math = .average
                return count(inRange, question: average, first: first)
            }
            var answer = StatsAnswer(text: "You've written \(noun(total))\(scope(question, first: first)).")
            if question.per == .weekday { answer.rows = buckets(inRange, question: question, first: first).map { .init(label: $0.label, count: $0.total) } }
            return answer
        case .average:
            return average(inRange, total: total, question: question, first: first)
        case .most, .least:
            let all = buckets(inRange, question: question, first: first)
            // The quietest leaves out a period still going (or begun before the first entry).
            let candidates = question.math == .least && question.per != .weekday ? all.filter { !$0.partial } : all
            guard let pick = question.math == .most ? candidates.max(by: { $0.total < $1.total }) : candidates.min(by: { $0.total < $1.total }) else {
                if !all.isEmpty { return StatsAnswer(text: "You haven't written for a full \(Self.unitName(question.per)) yet, so there isn't a quietest one.") }
                return nothingIn(question)
            }
            let ties = candidates.filter { $0.total == pick.total }
            let unit = Self.unitName(question.per)
            let label = { (bucket: Bucket) in question.per == .week ? bucket.label.replacingOccurrences(of: "Week of", with: "the week of") : bucket.label }
            let latest = ties.max { $0.key < $1.key }!
            var text: String
            if question.per == .weekday {
                let names = Self.list(ties.map(\.label))
                text = question.math == .most
                    ? "You write most on \(names), with \(noun(pick.total))\(ties.count > 1 ? " each" : "")."
                    : "You write least on \(names), with \(noun(pick.total))\(ties.count > 1 ? " each" : "")."
            } else if question.math == .least, pick.total == 0, ties.count > 1 {
                text = "You had \(ties.count.formatted()) \(unit)s with no \(self.noun(question, 2, number: false)), most recently \(label(latest))."
            } else if ties.count > 3 {
                let kind = question.math == .most ? "the most" : "the fewest"
                text = "\(ties.count.formatted()) \(unit)s tie for \(kind), with \(noun(pick.total)) each. The latest was \(label(latest))."
            } else {
                let word = question.math == .most ? (question.measure == .entries ? "busiest" : "biggest") : "quietest"
                text = ties.count > 1
                    ? "Your \(word) \(unit)s were \(Self.list(ties.map(label))), with \(noun(pick.total)) each."
                    : "Your \(word) \(unit) was \(label(pick)), with \(noun(pick.total))."
            }
            var answer = StatsAnswer(text: text, detail: scopeDetail(question, first: first, total: total))
            if question.math == .least, all.contains(where: \.partial), question.per != .weekday {
                answer.detail = [answer.detail, "Not counting \(partialNote(all.filter(\.partial), question: question))."].compactMap { $0 }.joined(separator: " ")
            }
            answer.rows = rows(all, highlighting: Set(ties.map(\.key)), per: question.per)
            return answer
        case .breakdown:
            let all = buckets(inRange, question: question, first: first)
            guard !all.isEmpty else { return nothingIn(question) }
            var answer = StatsAnswer(text: "Here are your \(noun(2).split(separator: " ").dropFirst().joined(separator: " ")) by \(Self.unitName(question.per))\(scope(question, first: first)).",
                                     detail: "\(noun(total)) in all.")
            answer.rows = rows(all, highlighting: [], per: question.per)
            return answer
        }
    }

    /// Words an entry for each year, month, week or day of the week: the longest, the shortest,
    /// or each. Periods without an entry have no average, so they're left out.
    private func wordsPerEntry(_ inRange: [Day], question: StatsQuestion, first: Day) -> StatsAnswer {
        var words = question, entries = question
        words.measure = .words
        entries.measure = .entries
        let wordBuckets = buckets(inRange, question: words, first: first)
        let entryBuckets = buckets(inRange, question: entries, first: first)
        let averages: [(bucket: Bucket, average: Int)] = zip(wordBuckets, entryBuckets).compactMap { word, entry in
            entry.total > 0 ? (word, Int((Double(word.total) / Double(entry.total)).rounded())) : nil
        }
        guard !averages.isEmpty else { return nothingIn(question) }
        let unit = Self.unitName(question.per)
        let label = { (bucket: Bucket) in question.per == .week ? bucket.label.replacingOccurrences(of: "Week of", with: "the week of") : bucket.label }
        let total = inRange.reduce(0) { $0 + $1.words }
        let overall = Int((Double(total) / Double(max(inRange.count, 1))).rounded())
        var answer: StatsAnswer
        var highlighted: Set<Int> = []
        switch question.math {
        case .most, .least:
            let pick = question.math == .most ? averages.max { $0.average < $1.average }! : averages.min { $0.average < $1.average }!
            highlighted = [pick.bucket.key]
            let kind = question.math == .most ? "longest" : "shortest"
            let when = question.per == .weekday ? "on \(pick.bucket.label)" : "in \(label(pick.bucket))"
            answer = StatsAnswer(text: "Your entries were \(kind) \(when), at about \(pick.average.formatted()) words each.")
        default:
            answer = StatsAnswer(text: "Here are your words an entry by \(unit)\(scope(question, first: first)).")
        }
        answer.detail = "About \(overall.formatted()) words an entry overall (\(total.formatted()) words over \(plural(inRange.count, "entry", "entries")))."
        var rows = averages.map { StatsAnswer.Row(label: $0.bucket.label, count: $0.average, highlighted: highlighted.contains($0.bucket.key)) }
        if question.per != .weekday { rows.reverse() }
        if question.per == .month || question.per == .week {
            let shown = Array(rows.prefix(question.per == .month ? 24 : 12))
            rows = shown + rows.dropFirst(shown.count).filter(\.highlighted)
        }
        answer.rows = rows
        return answer
    }

    private func average(_ inRange: [Day], total: Int, question: StatsQuestion, first: Day) -> StatsAnswer {
        let unit = Self.unitName(question.per)
        if question.per == .weekday {
            // "On an average Monday" isn't something people ask; the split by day is.
            var breakdown = question
            breakdown.math = .most
            return count(inRange, question: breakdown, first: first)
        }
        let all = buckets(inRange, question: question, first: first)
        let whole = all.filter { !$0.partial }
        // Weeks, and journals without a whole year (or month) yet: the pace so far.
        if question.per == .week || whole.isEmpty {
            let start = max(first.ordinal, Self.day(String(format: "%04d-01-01", question.fromYear ?? first.year), words: 0, photo: false, tags: [])?.ordinal ?? first.ordinal)
            let end = question.toYear.flatMap { $0 < today.year ? Self.day(String(format: "%04d-12-31", $0), words: 0, photo: false, tags: [])?.ordinal : nil } ?? today.ordinal
            // Only the days the question covers: its month or day of the week, if it names one.
            // Calendar days in the month asked about (not only its Sundays: "a week on Sundays"
            // is per calendar week, so the day-of-week filter belongs in the count alone).
            let span = max(start <= end ? (start...end).filter { coveredDay($0, question, weekdays: false) }.count : 0, 1)
            // A year (or month) of one month asked about holds only that month's days.
            let monthDays = [31, 28.25, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
            let length = question.per == .week ? 7.0
                : question.month.map { monthDays[$0 - 1] } ?? (question.per == .month ? 365.25 / 12 : 365.25)
            let rate = Double(total) / Double(span) * length
            return StatsAnswer(text: "You write about \(Self.decimal(rate)) \(noun(question, Self.decimal(rate) == "1" ? 1 : 2, number: false)) a \(unit)\(scope(question, first: first)).",
                               detail: "\(noun(question, total)) over \(plural(span, "day", "days")), at that pace.")
        }
        let sum = whole.reduce(0) { $0 + $1.total }
        let average = Double(sum) / Double(whole.count)
        var detail = "\(noun(question, sum)) over \(plural(whole.count, "full \(unit)", "full \(unit)s"))"
        if let firstWhole = whole.first, let lastWhole = whole.last, whole.count > 1 {
            detail += ", \(firstWhole.label) to \(lastWhole.label)"
        } else if let only = whole.first {
            detail += " (\(only.label))"
        }
        detail += "."
        let partial = all.filter(\.partial)
        if !partial.isEmpty { detail += " Not counting \(partialNote(partial, question: question))." }
        return StatsAnswer(text: "You write about \(Self.decimal(average)) \(noun(question, Self.decimal(average) == "1" ? 1 : 2, number: false)) a \(unit)\(scope(question, first: first, since: false)).",
                           detail: detail)
    }

    /// Whether a day (by ordinal) is one the question's month (and, with `weekdays`, day of the
    /// week) filters cover.
    private func coveredDay(_ ordinal: Int, _ question: StatsQuestion, weekdays: Bool = true) -> Bool {
        guard question.month != nil || (weekdays && question.weekday != nil) else { return true }
        let date = Date(timeIntervalSince1970: Double(ordinal) * 86_400)
        let parts = Self.calendar.dateComponents([.month, .weekday], from: date)
        if let month = question.month, parts.month != month { return false }
        if weekdays, let weekday = question.weekday, parts.weekday != weekday { return false }
        return true
    }

    /// "2011 (your first year) and 2026 so far".
    private func partialNote(_ partial: [Bucket], question: StatsQuestion) -> String {
        let current = question.per == .year ? today.year : today.year * 12 + today.month - 1
        return Self.list(partial.map { bucket in
            if question.per == .week { return bucket.label.replacingOccurrences(of: "Week of", with: "the week of") }
            return bucket.key == current ? "\(bucket.label) so far" : "\(bucket.label) (your first \(Self.unitName(question.per)))"
        })
    }

    /// The counts behind an answer: newest first for years, the last two years of months or weeks,
    /// the days of the week in order.
    private func rows(_ buckets: [Bucket], highlighting: Set<Int>, per: StatsQuestion.Period) -> [StatsAnswer.Row] {
        var shown = buckets
        if per == .year || per == .month || per == .week { shown.reverse() }
        if per == .month { shown = Array(shown.prefix(24)) }
        if per == .week { shown = Array(shown.prefix(12)) }
        // Make sure the highlighted ones show even when they're older.
        for bucket in buckets where highlighting.contains(bucket.key) && !shown.contains(where: { $0.key == bucket.key }) {
            shown.append(bucket)
        }
        return shown.map { StatsAnswer.Row(label: $0.label, count: $0.total, highlighted: highlighting.contains($0.key)) }
    }

    private func topHashtags(in inRange: [Day], question: StatsQuestion) -> StatsAnswer {
        var counts: [String: (spelling: String, count: Int)] = [:]
        for day in inRange {
            for tag in Set(day.tags.map { $0.lowercased() }) { counts[tag, default: (tag, 0)].count += 1 }
        }
        for key in counts.keys { counts[key]?.spelling = spelling(of: key) ?? key }
        let top = counts.values.sorted { $0.count == $1.count ? $0.spelling.lowercased() < $1.spelling.lowercased() : $0.count > $1.count }
        guard let best = top.first else { return StatsAnswer(text: "You haven't used any hashtags\(scope(question, first: days[0])).") }
        var answer = StatsAnswer(text: "#\(best.spelling) is your most used hashtag\(scope(question, first: days[0])), in \(plural(best.count, "entry", "entries")).",
                                 detail: "\(plural(top.count, "hashtag", "hashtags")) used in all.")
        answer.rows = top.prefix(10).map { StatsAnswer.Row(label: "#" + $0.spelling, count: $0.count, highlighted: $0.spelling == best.spelling) }
        return answer
    }

    private func longestStreak(in inRange: [Day], question: StatsQuestion, first: Day) -> StatsAnswer {
        var best = (length: 0, end: inRange.first)
        var run = 0
        for (index, day) in inRange.enumerated() {
            run = index > 0 && inRange[index - 1].ordinal == day.ordinal - 1 ? run + 1 : 1
            if run > best.length { best = (run, day) }
        }
        guard let end = best.end, best.length > 0 else { return nothingIn(question) }
        let length = plural(best.length, "day", "days")
        return StatsAnswer(text: "Your longest streak\(scope(question, first: first, since: false)) was \(length) in a row, ending \(long(end)).",
                           detail: best.length > 1 ? "Writing every day from \(long(inRange.first { $0.ordinal == end.ordinal - best.length + 1 } ?? end))." : nil)
    }

    private func currentStreak() -> StatsAnswer {
        let written = Set(days.map(\.ordinal))
        var day = written.contains(today.ordinal) ? today.ordinal : today.ordinal - 1
        var streak = 0
        while written.contains(day) { streak += 1; day -= 1 }
        if streak == 0 { return StatsAnswer(text: "You're not on a streak right now. Write today to start one.") }
        let note = written.contains(today.ordinal) ? nil : "Today isn't written yet. It keeps going if you write today."
        return StatsAnswer(text: "You're on a \(streak)-day streak.", detail: note)
    }

    private func nothingIn(_ question: StatsQuestion) -> StatsAnswer {
        StatsAnswer(text: "There aren't any \(noun(question, 2, number: false))\(scope(question, first: days[0], since: false)) to count.")
    }

    // MARK: - Words

    /// "412 entries", "1 entry with #Silas", "12,400 words", "30 entries with a photo".
    private func noun(_ question: StatsQuestion, _ count: Int, number: Bool = true) -> String {
        let base: String
        switch question.measure {
        case .words: base = count == 1 ? "word" : "words"
        case .photos: base = count == 1 ? "entry with a photo" : "entries with a photo"
        case .hashtag: base = (count == 1 ? "entry" : "entries") + " with #\(question.hashtag ?? "")"
        default: base = count == 1 ? "entry" : "entries"
        }
        return number ? "\(count.formatted()) \(base)" : base
    }

    /// " in 2020", " in March 2020", " on Sundays", " since June 2011", " from 2015 to 2018".
    private func scope(_ question: StatsQuestion, first: Day, since: Bool = true) -> String {
        var parts: [String] = []
        if let weekday = question.weekday { parts.append("on \(Self.weekdayName(weekday))s") }
        let from = question.fromYear, to = question.toYear
        let month = question.month.map(Self.monthName)
        switch (from, to) {
        case let (from?, to?) where from == to:
            parts.append("in " + [month, String(from)].compactMap { $0 }.joined(separator: " "))
        case let (from?, to?):
            if let month { parts.append("in \(month)") }
            parts.append("from \(from) to \(to)")
        case let (from?, nil):
            if let month { parts.append("in \(month)") }
            parts.append("since \(from)")
        case let (nil, to?):
            if let month { parts.append("in \(month)") }
            parts.append("up to \(to)")
        case (nil, nil):
            if let month { parts.append("in \(month)") }
            if since, parts.isEmpty { parts.append("since \(Self.monthName(first.month)) \(first.year)") }
        }
        return parts.isEmpty ? "" : " " + parts.joined(separator: " ")
    }

    private func scopeDetail(_ question: StatsQuestion, first: Day, total: Int) -> String {
        "\(noun(question, total))\(scope(question, first: first)) in all."
    }

    private func long(_ day: Day) -> String { "\(Self.monthName(day.month)) \(day.day), \(day.year)" }

    private func ago(_ day: Day) -> String {
        let days = today.ordinal - day.ordinal
        if days >= 730 { return "About \(days * 100 / 36_525) years" }
        if days >= 60 { return "About \(days * 12 / 365) months" }
        return plural(days, "day", "days")
    }

    private func plural(_ count: Int, _ one: String, _ many: String) -> String {
        "\(count.formatted()) \(count == 1 ? one : many)"
    }

    static func unitName(_ period: StatsQuestion.Period) -> String {
        switch period {
        case .none, .year: "year"
        case .month: "month"
        case .week: "week"
        case .weekday: "weekday"
        }
    }

    /// One decimal under 10 ("2.5"), whole numbers from there ("87"); "1", not "1.0".
    static func decimal(_ value: Double) -> String {
        let tenths = (value * 10).rounded() / 10
        return value < 9.95 && tenths.rounded() != tenths
            ? tenths.formatted(.number.precision(.fractionLength(1)))
            : Int(value.rounded()).formatted()
    }

    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        case 2: "\(items[0]) and \(items[1])"
        default: items.dropLast().joined(separator: ", ") + ", and " + items.last!
        }
    }

    static func monthName(_ month: Int) -> String {
        ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"][max(1, min(12, month)) - 1]
    }

    static func weekdayName(_ weekday: Int) -> String {
        ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][max(1, min(7, weekday)) - 1]
    }
}

private extension DateComponents {
    /// "Mar 3, 2025".
    var shortLabel: String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return "\(months[max(1, min(12, month ?? 1)) - 1]) \(day ?? 1), \(year ?? 1970)"
    }
}

/// The sample questions under the overview: each is a question already worked out, so it's
/// answered from the counts at once, with no model involved.
struct StatsSample: Identifiable, Sendable {
    let text: String
    let question: StatsQuestion
    var id: String { text }

    static func all(topHashtag: String?) -> [StatsSample] {
        var samples = [
            StatsSample(text: "How many entries do I write per year on average?", question: .init(measure: .entries, math: .average, per: .year)),
            StatsSample(text: "Which year did I write the most?", question: .init(measure: .entries, math: .most, per: .year)),
            StatsSample(text: "What day of the week do I write most?", question: .init(measure: .entries, math: .most, per: .weekday)),
        ]
        if let tag = topHashtag {
            samples.append(StatsSample(text: "How many times have I used #\(tag)?", question: .init(measure: .hashtag, hashtag: tag)))
        }
        samples.append(StatsSample(text: "How many words do I write per entry?", question: .init(measure: .wordsPerEntry)))
        return samples
    }
}
