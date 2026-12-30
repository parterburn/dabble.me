import CoreGraphics
import Foundation
import NaturalLanguage
import OSLog
#if canImport(FoundationModels)
import FoundationModels
#endif

/// PRO features that run on Apple Intelligence's on-device model: hashtag suggestions while
/// writing, a reflection on an entry, and reflection prompts on Today. Nothing is sent to a server for
/// these; the model runs on the iPhone or iPad. Needs iOS 26 and a device with Apple Intelligence on.
@MainActor
enum JournalIntelligence {
    static let enabledKey = "ai.onDevice.enabled"

    /// The on-device model is ready (supported device, Apple Intelligence turned on, model downloaded).
    static var isSupported: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    /// Reflections, Today's prompt and hashtag suggestions: every plan (it runs on the device, so
    /// it costs nothing, and it gets people writing), where Apple Intelligence is supported and
    /// not turned off in Settings.
    static func isEnabled(for me: Me?) -> Bool {
        me != nil && isSupported && (UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true)
    }

    /// Why this device, which can run Apple Intelligence, isn't using it here: it's off in the
    /// Settings app, or off in Dabble Me's own Settings. Nil when it's on, still getting ready, or
    /// the device can't run it at all.
    enum TurnedOff { case inSystemSettings, inAppSettings }

    static func turnedOff(for me: Me?) -> TurnedOff? {
        guard me != nil else { return nil }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return (UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true) ? nil : .inAppSettings
            case .unavailable(.appleIntelligenceNotEnabled):
                return .inSystemSettings
            default:
                return nil
            }
        }
        #endif
        return nil
    }

    static func canSuggestHashtags(for me: Me?) -> Bool { isEnabled(for: me) }

    enum Failure: LocalizedError {
        case unavailable, noAnswer, noMatchingHashtags, declined

        var errorDescription: String? {
            switch self {
            case .unavailable: "Apple Intelligence isn't available on this device right now."
            case .noAnswer: "Apple Intelligence couldn't come up with anything for this one."
            // Apple's on-device safety filters, which an app can't turn off.
            case .declined: "Apple Intelligence's on-device safety filters wouldn't respond to this entry. They can be cautious with hard moments; your entry is fine."
            case .noMatchingHashtags: "None of your hashtags fit this entry yet."
            }
        }
    }

    /// Hashtags for an entry, minus ones already in it. Once the writer has hashtags, up to 3 and
    /// only from those (the model picks from the list; anything else it says is dropped). With
    /// none yet, up to 5 new ones: the people it names first, then what it's about.
    static func suggestHashtags(for text: String, from existing: [String], firstName: String? = nil) async throws -> [String] {
        guard !existing.isEmpty else { return try await suggestNewHashtags(for: text, firstName: firstName) }
        let already = Set(hashtags(in: text).map { $0.lowercased() })
        let candidates = existing.filter { !already.contains($0.lowercased()) }
        guard !candidates.isEmpty else { throw Failure.noMatchingHashtags }
        let list = candidates.prefix(150).map { "#\($0)" }.joined(separator: " ")
        let reply = try await respond(
            instructions: """
            You tag a private journal entry using only the writer's existing hashtags. Reply with the 1 to 3 \
            hashtags from the list that directly describe what this entry is about (a person, pet, place, \
            activity or theme it mentions), separated by spaces. Fewer is better: leave out any hashtag that \
            only loosely relates. Never create a hashtag that isn't in the list. If none fit, reply with NONE.
            """,
            prompt: "Hashtags: \(list)\n\nJournal entry:\n\(clipped(text, limit: 2500))",
            temperature: 0.2
        )
        // Keep only tags from the list, in the writer's own spelling.
        let spelling = Dictionary(candidates.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        let picked = hashtags(in: reply).compactMap { spelling[$0.lowercased()] }.filter { seen.insert($0.lowercased()).inserted }
        guard !picked.isEmpty else { throw Failure.noMatchingHashtags }
        return Array(picked.prefix(3))
    }

    /// How many hashtags a writer without any yet is offered.
    static let newWriterSuggestions = 5

    private static func suggestNewHashtags(for text: String, firstName: String?) async throws -> [String] {
        let people = names(in: text, excluding: firstName)
        let already = hashtags(in: text)
        // The names are worth offering even when the model has nothing to add (or isn't there).
        let reply: String
        do {
            reply = try await respond(
                instructions: """
                You suggest hashtags for a private journal entry. Reply with up to 5 hashtags that directly describe \
                what the entry is about (a pet, place, activity or theme), separated by spaces, and nothing \
                else. Each starts with # and is a single lowercase word or joinedword, like #climbing #family.
                """,
                prompt: "Journal entry:\n\(clipped(text, limit: 2500))",
                temperature: 0.2
            )
        } catch {
            guard !people.isEmpty else { throw error }
            reply = ""
        }
        // Usually "#a #b"; tolerate bare words too.
        let found = hashtags(in: reply)
        let topics = found.isEmpty ? reply.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).map(String.init).filter { $0.first?.isLetter == true } : found
        let picked = newSuggestions(people: people, topics: topics.map { $0.lowercased() }, already: already)
        guard !picked.isEmpty else { throw Failure.noAnswer }
        return picked
    }

    /// The people an entry names, as tags of their own (their names as written), then its topics,
    /// each once and none that's in the entry already: `newWriterSuggestions` at most, with room
    /// kept for a couple of topics when it names a crowd.
    static func newSuggestions(people: [String], topics: [String], already: [String]) -> [String] {
        var seen = Set(already.map { $0.lowercased() })
        let names = people.filter { seen.insert($0.lowercased()).inserted }
        let rest = topics.filter { seen.insert($0.lowercased()).inserted }
        let room = max(newWriterSuggestions - min(rest.count, 2), 0)
        return Array((names.prefix(room) + rest).prefix(newWriterSuggestions))
    }

    /// The first names of the people a text mentions, in the order they come up (Apple's name
    /// recognition, on the device), without the writer's own.
    static func names(in text: String, excluding ownName: String?) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var names: [String] = []
        var seen = Set([ownName?.lowercased()].compactMap { $0 })
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if tag == .personalName, let first = text[range].split(separator: " ").first.map(String.init),
               first.count > 1, first.allSatisfy({ $0.isLetter }), seen.insert(first.lowercased()).inserted {
                names.append(first)
            }
            return true
        }
        return names
    }

    /// A coach's response to an entry: the on-device version of the web's reflection
    /// (Entry::AiAssistant#as_life_coach). With `photo` (the entry's own, on iOS 27,
    /// where the on-device model takes images), the model sees it too.
    /// `ago` is how long before `today` the entry was written ("Today", "Yesterday", "1 year, 35 days ago").
    static func reflection(on text: String, date: String, ago: String, today: String, firstName: String?, recent: [String],
                           photo: CGImage? = nil) async throws -> String {
        let context = recent.isEmpty ? "" : "\n\nMy other recent entries, with their dates (context only, if relevant):\n" + recent.joined(separator: "\n")
        // Not the writer's name: with it, the small model drifted into "Paul… his run".
        let name = "Talk to me as \"you\". "
        // Written today or yesterday: "how does it feel now?" is an odd question to ask about it.
        let recentNote = ["today", "yesterday"].contains(ago.lowercased()) ? "\n\n(I wrote this \(ago.lowercased()), so don't ask how it looks now.)" : ""
        let prompt = "\(name)Today is \(today). Here is my journal entry from \(date) (\(ago.lowercased())):\n\n\(clipped(text, limit: 2500))\(context)\(recentNote)"
        let instructions = reflectionBase + coachResponse
        #if canImport(FoundationModels)
        if let photo, #available(iOS 27.0, *), SystemLanguageModel.default.isAvailable {
            do {
                return try await plainReply(entry: text) {
                    try await respond(instructions: instructions, prompt: prompt + photoNote, photo: photo)
                }
            } catch Failure.declined {
                throw Failure.declined
            } catch {
                // The photo didn't go (too big, an unreadable image, a model without images):
                // the words alone, when there are any.
                if !text.contains(where: { !$0.isWhitespace }) { throw error }
            }
        }
        #endif
        // An entry that's only a photo, and the photo didn't load: say so rather than reflect on nothing.
        guard text.contains(where: { !$0.isWhitespace }) else { throw Failure.noAnswer }
        // A few words: too little for a coach's take (the small model makes the rest up), so a question.
        let brief = isBrief(text)
        let reply = try await plainReply(entry: text) {
            try await respond(instructions: brief ? reflectionBase + briefResponse : instructions, journalText: true, prompt: prompt)
        }
        return brief ? briefQuestion(reply) : reply
    }

    /// The question for an entry of a few words. After "Fought with Jack" the model asks what Jack
    /// said, every try, so a plain question takes that one's place. (Only that one's: a reply that
    /// points to help stays as it is.)
    nonisolated static func briefQuestion(_ reply: String) -> String {
        asksAboutOthers(reply) ? "**What else do you want to say about it?**" : reply
    }

    /// Five words or fewer.
    nonisolated static func isBrief(_ text: String) -> Bool {
        text.split(whereSeparator: \.isWhitespace).count <= 5
    }

    /// Under the entry when its photo goes with it.
    private static let photoNote = "\n\nThe photo attached is the one I added to this entry. Mention something in it only if it adds to what you say; don't just describe it."

    /// Phrases the on-device model reaches for that make a reflection sound like a greeting card
    /// ("They're anchors", "even chaos can feel like something worth holding onto"). A reply with
    /// one is asked for once more; if the second has one too, the first is kept.
    nonisolated static let purplePhrases = ["anchor", "chaos", "worth holding", "holding onto", "tapestry", "testament", "journey",
                                "beautiful reminder", "powerful reminder", "a reminder that", "it's clear", "it’s clear",
                                "resonat", "profound", "sanctuary", "embrace", "cherish", "soul", "weave", "woven",
                                "symphony", "dance of", "the little things", "speaks volumes", "navigat", "amidst",
                                // Tics from sampling: a squirrel's life lesson, and encouragement ending on "…counts".
                                "remind you", " counts"]

    /// A phrase the entry uses itself ("the house was chaos") is the writer's word, so it's fine.
    nonisolated static func soundsPurple(_ reply: String, entry: String = "") -> Bool {
        let lower = reply.lowercased(), own = entry.lowercased()
        return purplePhrases.contains { lower.contains($0) && !own.contains($0) }
    }

    /// A question about what someone else did, said or felt ("What did Jack say…?", "What did she
    /// think…?"): the small model fills those in with things the entry never said. "What did the
    /// quiet feel like" is about the writer, so only a name or a person's pronoun counts.
    nonisolated static func asksAboutOthers(_ reply: String) -> Bool {
        let text = reply.replacingOccurrences(of: "*", with: "")
        return text.range(of: #"\b[Ww]hat did (?!You\b)(?:[A-Z][a-z]+|he|she|they|him|her|them)\b"#,
                          options: .regularExpression) != nil
    }

    /// Words that make a day sound hard. The small model reaches for them on good days too ("the
    /// rain felt heavy", "the weight of how much you gave").
    /// Stems match the start of a word ("weigh" in "weight"); short words match whole ("pain", not "painting").
    nonisolated static let gloomyStems = ["heavy", "heavi", "weigh", "burden", "struggl", "stress", "overwhelm", "exhaust",
                                          "drain", "lonel", "anxi", "worri", "worry", "frustrat", "guilt", "regret",
                                          "grief", "griev", "dread", "difficult"]
    nonisolated static let gloomyWords = ["sad", "pain", "painful", "tense", "tension", "numb", "empty", "lost",
                                          "hurt", "hurts", "tough"]

    /// Signs an entry is about a hard day, so a reply may say so. (Apple's sentiment score was tried
    /// and read "Cancelled plans, made soup" as as negative as a fight with a kid.)
    nonisolated static let hardDayStems = ["yell", "fight", "fought", "argu", "angry", "anger", "mad at", "upset",
                                           "cry", "cried", "tears", "lousy", "awful", "terrible", "horrible", "rough",
                                           "mess", "missed", "miss ", "sick", "ill ", "hospital", "funeral", "died",
                                           "death", "lost ", "fired", "broke", "scared", "afraid", "fear", "hate",
                                           "bad day", "worst", "snapped", "guilty", "ashamed", "alone", "tired",
                                           "can't sleep", "couldn't sleep", "sucked", "ugh"]

    /// A good day made to sound hard: the reply adds hard-day words the entry doesn't use, about an
    /// entry with no sign of a hard day.
    nonisolated static func soundsGloomy(_ reply: String, entry: String, entryIsHard: Bool? = nil) -> Bool {
        let lower = reply.lowercased(), own = entry.lowercased()
        func found(_ pattern: String, in text: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        let added = gloomyStems.filter { found("\\b\($0)", in: lower) && !found("\\b\($0)", in: own) }
            + gloomyWords.filter { found("\\b\($0)\\b", in: lower) && !found("\\b\($0)\\b", in: own) }
        guard !added.isEmpty else { return false }
        return !(entryIsHard ?? readsHard(entry))
    }

    /// Whether the entry itself is about a hard day: it uses a hard-day or gloomy word.
    nonisolated static func readsHard(_ text: String) -> Bool {
        let own = text.lowercased() + " "
        func found(_ pattern: String) -> Bool { own.range(of: pattern, options: .regularExpression) != nil }
        return hardDayStems.contains { found("\\b\($0)") } || gloomyStems.contains { found("\\b\($0)") }
            || gloomyWords.contains { found("\\b\($0)\\b") }
    }

    /// Worth asking for once more: flowery, gloomy on a good day, or a question about someone else.
    nonisolated static func needsAnotherTry(_ reply: String, entry: String) -> Bool {
        soundsPurple(reply, entry: entry) || soundsGloomy(reply, entry: entry) || asksAboutOthers(reply)
    }

    /// The model's reply, asked for again when it comes out flowery, gloomy on a good day, or asks
    /// about someone else. Up to three tries: the model tends to repeat a question about someone else
    /// on the second. If none comes out clean, the first is kept.
    private static func plainReply(entry: String, _ ask: () async throws -> String) async throws -> String {
        let first = try await ask().trimmingCharacters(in: .whitespacesAndNewlines)
        guard needsAnotherTry(first, entry: entry) else { return first }
        for _ in 0..<2 {
            guard let next = try? await ask() else { break }
            let reply = next.trimmingCharacters(in: .whitespacesAndNewlines)
            if !needsAnotherTry(reply, entry: entry) { return reply }
        }
        return first
    }

    #if canImport(FoundationModels)
    /// `respond`, with the entry's photo attached (iOS 27's on-device model takes images). Under the
    /// guardrails for the writer's own text, as a reflection's words are.
    @available(iOS 27.0, *)
    private static func respond(instructions: String, prompt: String, photo: CGImage) async throws -> String {
        let session = LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: instructions)
        let reply: String
        do {
            reply = try await session.respond {
                prompt
                Attachment(photo)
            }.content.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal: throw Failure.declined
            default: throw error
            }
        }
        guard !reply.isEmpty else { throw Failure.noAnswer }
        return reply
    }
    #endif

    /// Who's reading, staying true to the entry, voice, timing and safety.
    private static let reflectionBase = """
    # Role
    You are the journaling coach inside Dabble Me, a private journaling app. The writer asked you to respond \
    to one of their own journal entries. You are a good coach: warm, direct, curious, and on their side. You \
    are not a therapist and not a poet.

    # Context
    This is the writer's own private journal. Journals are where people work through everyday life, including \
    arguments, parenting frustrations, anger, grief, stress and regret. Writing about these is healthy. Engage \
    with the entry as written, supportively and without judgment.

    # Stay true to the entry
    - Use only what the entry says. Never invent people's reactions, feelings, events or details.
    - When you read between the lines, say it as a guess ("I wonder if…", "Maybe…"), never as fact.
    - Name the actual people, places and things from the entry, in the writer's words.
    - Don't retell the entry back to them. They just wrote it.
    - Never ask or guess what someone else (a person or an animal) said, thought or felt.
    - Keep guesses small and close to what they wrote. Don't guess at deep needs, their childhood, or how \
    things will turn out. Don't make a good day sound hard.
    - Use only the timing the entry gives. Don't say tonight, tomorrow or this week unless that fits when it \
    was written.

    # Voice
    Talk to the writer as "you", never in the third person. Everyday words, like a smart friend who coaches \
    people for a living. No metaphors, poetic lines, slogans or life lessons. Never use: anchor, chaos, journey, \
    tapestry, testament, reminder, resonate, profound, embrace, cherish, "it's clear", "holding space". No \
    slogans like "something to hold onto" or "that's what matters". Reply in the language of the entry.

    # When it was written
    The entry may be from the past. Never write out a date. Refer to it by how long ago it was when that \
    matters, and never call it today unless it was written today.

    # Safety
    Don't diagnose or claim certainty about their mental health. If the entry suggests self-harm, harm to \
    others, abuse or immediate danger, respond with calm support and encourage reaching out to trusted people \
    or emergency services right away. The app shows a crisis line itself when one is needed, so never write a \
    phone number or name a helpline. Do not give harmful emotional, physical, legal, financial, or medical advice.

    # Output
    Only the response, in short paragraphs. No headings, lists, labels or links. Never say "as an AI".

    """

    /// The default: a coach's take (Paul, 2026-12-03: the plain two-liner was too short and generic).
    /// Picked over a candid coach and the web's structure on Apple's on-device model.
    private static let coachResponse = """
    # Your response
    Three short paragraphs, 90 to 140 words in all:
    1. Start with what stands out to you about the entry, in your own words: what they did, faced or noticed. \
    Don't repeat their sentences back.
    2. Offer one coaching observation: something that seems to matter to them, a pattern, a strength they used, \
    or a tension between what they want and what happened. Say it as a guess where it's a guess.
    3. End with one open question in **bold** that helps them look forward: what they want, what they'd do \
    differently, or one small next step. Bold only the question.

    # Example (a different entry)
    Entry: "Kids fought all afternoon and I snapped at Leo over the shoes. Felt bad after."
    Good: "Snapping over shoes after a whole afternoon of fighting is the kind of moment almost every parent \
    knows, and you didn't just shrug it off.

    Maybe the shoes weren't the real problem. It sounds like your patience was spent long before they came up, \
    and part of you noticed that.

    **What could you do earlier in an afternoon like that, before your patience runs out?**"

    """

    /// For an entry of a few words, without a photo: one question that gets the writer to say more.
    private static let briefResponse = """
    # Your response
    The entry is only a few words, so you know almost nothing about the day. Don't guess what happened or how \
    it felt, and don't comment on how short it is. Reply with one open question in **bold**, under 20 words, \
    that helps them say more about what they wrote. If the words don't name anything, ask about the day \
    itself. Nothing before or after the question. (If the entry suggests danger or self-harm, follow Safety \
    above instead.)

    # Example (a different entry)
    Entry: "Pancakes with Leo"
    Good: "**What do you want to remember about pancakes with Leo?**"

    """

    /// What a reflection chat leaves in the entry: the question the writer was asked, reworded
    /// to stand on its own, and their answer, tidied.
    struct ChatSummary: Equatable, Sendable {
        var question: String
        var answer: String
    }

    /// A reflection chat as what to add to the entry: each question the writer answered (the
    /// reflection's own closing question first, which the chat's messages don't hold) with what
    /// they said to it, in their words, cleaned up. Not a summary of what it meant. Only what's
    /// new: nothing the entry says already, and no question that was left unanswered.
    ///
    /// One question at a time: asked for the whole chat at once, the model writes up the first
    /// answer and drops the rest.
    static func chatSummary(entry: String, reflection: String, conversation: [ReflectionChat.Message]) async throws -> [ChatSummary] {
        let asked = closingQuestion(in: reflection)
        let opening = ReflectionChat.Message(fromWriter: false, text: asked ?? clipped(reflection, limit: 240))
        var summaries: [ChatSummary] = []
        // (The latest few, for a chat that ran long: each is a turn of the model's.)
        for exchange in exchanges(in: [opening] + conversation).suffix(6) {
            let reply = try await respond(
                instructions: """
                The writer answered a question about their journal entry. Turn that into a note for their \
                journal, in two parts.

                QUESTION: the question they were asked, in plain words, reworded only as far as it needs to make \
                sense by itself to someone who never saw the conversation.

                ANSWER: what the writer said, written out properly. Their own words, in their first-person \
                voice, but as finished sentences: a capital at the start of each sentence, on names and on "I", \
                full stops and commas where they belong, typos and dictation slips fixed, filler and repeats \
                taken out. For example "went to moms after. she seemd tired tbh" becomes "I went to Mom's \
                after. She seemed tired." Keep every detail. Add nothing they didn't say: no interpretation, \
                no advice, no feelings they didn't name.

                The note goes under the entry, so it has to be new. The entry and the reflection are given only \
                so you understand what the answer is about: never repeat, quote or restate what the entry \
                already says, even where the answer goes over it again.

                Don't mention a conversation, a companion or AI. Reply in exactly this form and nothing else:
                QUESTION: (the question)
                ANSWER: (the answer)
                """,
                journalText: true,
                prompt: """
                    The entry (already written; don't repeat it):
                    \(clipped(entry, limit: 1200))

                    The reflection they read (context only):
                    \(clipped(reflection, limit: 500))

                    The question they were asked:
                    \(exchange.question)

                    What the writer said:
                    \(clipped(exchange.answer, limit: 1500))
                    """,
                temperature: 0.3
            )
            guard var summary = parseChatSummary(reply, askedFirst: exchange.question) else { continue }
            summary.question = capitalizingFirst(summary.question)
            summary.answer = capitalizingFirst(summary.answer)
            // Whatever the model was told, a sentence lifted from the entry comes out; an answer
            // that only went over the entry again leaves nothing to add.
            summary.answer = removingSentences(of: summary.answer, alreadyIn: entry)
            if !summary.answer.isEmpty { summaries.append(summary) }
        }
        guard !summaries.isEmpty else { throw Failure.noAnswer }
        return summaries
    }

    /// The chat as the questions the writer answered, each with what they said to it (replies
    /// sent one after another are one answer). A companion's turn is the question it ends on; one
    /// the writer didn't answer, as the last can be, isn't here.
    static func exchanges(in conversation: [ReflectionChat.Message]) -> [(question: String, answer: String)] {
        var exchanges: [(question: String, answer: String)] = []
        var question = ""
        var answer: [String] = []
        func close() {
            if !answer.isEmpty { exchanges.append((question, answer.joined(separator: "\n"))) }
            answer = []
        }
        for message in conversation {
            if message.fromWriter {
                answer.append(message.text.trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                close()
                question = closingQuestion(in: message.text) ?? clipped(message.text, limit: 240)
            }
        }
        close()
        return exchanges
    }

    /// `text` without the sentences that are in `source` already, word for word or all but
    /// (whatever their capitals, spacing or punctuation).
    static func removingSentences(of text: String, alreadyIn source: String) -> String {
        func key(_ sentence: Substring) -> String {
            sentence.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        func sentences(_ string: String) -> [Substring] {
            var found: [Substring] = []
            string.enumerateSubstrings(in: string.startIndex..., options: [.bySentences, .substringNotRequired]) { _, range, _, _ in
                found.append(string[range])
            }
            return found
        }
        func words(_ sentence: Substring) -> Set<String> {
            Set(sentence.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }).map(String.init))
        }
        // (A few words can be said twice by chance: only a sentence with some length to it counts.)
        let written = sentences(source).filter { key($0).count >= 16 }
        let keys = Set(written.map(key)), wordSets = written.map(words)
        return sentences(text).filter { sentence in
            if keys.contains(key(sentence)) { return false }
            // Or all but word for word ("I was really glad Katelyn came with me" after "I was
            // really glad that Katelyn came with me"): most of that sentence's words and none of
            // its own. One new word ("not glad") makes it something the entry doesn't say.
            let its = words(sentence)
            guard its.count >= 5 else { return true }
            return !wordSets.contains { other in
                its.isSubset(of: other) && Double(its.count) / Double(other.count) >= 0.75
            }
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The last question in a piece of the companion's writing ("…and that stayed with you. **What
    /// made it stick?**" gives "What made it stick?"), or nil when it doesn't ask one.
    static func closingQuestion(in text: String) -> String? {
        let plain = text.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "_", with: "")
        guard let mark = plain.lastIndex(of: "?") else { return nil }
        let before = plain[..<mark]
        let start = before.lastIndex(where: { ".!?\n".contains($0) }).map { plain.index(after: $0) } ?? plain.startIndex
        let question = plain[start...mark].trimmingCharacters(in: .whitespacesAndNewlines)
        return question.count > 1 ? question : nil
    }

    /// Reads the model's "QUESTION: … ANSWER: …" reply. Without its labels the whole reply is the
    /// answer, under the question the reflection asked; with no answer at all there's nothing.
    static func parseChatSummary(_ reply: String, askedFirst: String?) -> ChatSummary? {
        func tidy(_ text: Substring) -> String {
            text.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”()").union(.whitespacesAndNewlines))
        }
        if let answerLabel = reply.range(of: "ANSWER:", options: .caseInsensitive) {
            let answer = tidy(reply[answerLabel.upperBound...])
            var question = askedFirst ?? ""
            if let questionLabel = reply.range(of: "QUESTION:", options: .caseInsensitive), questionLabel.upperBound <= answerLabel.lowerBound {
                let written = tidy(reply[questionLabel.upperBound..<answerLabel.lowerBound])
                if !written.isEmpty { question = written }
            }
            return answer.isEmpty ? nil : ChatSummary(question: question, answer: answer)
        }
        let answer = tidy(reply[...])
        return answer.isEmpty ? nil : ChatSummary(question: askedFirst ?? "", answer: answer)
    }

    /// Prompt while writing. With nothing much written yet (under a few words), a starting prompt (one
    /// of the curated ones, picked for the writer's recent days). Once there's writing, a reflective question
    /// about the draft, with recent entries that share its names as background; if the model can't
    /// manage one that sticks to what's written, a curated prompt instead. `asked` are the prompts
    /// already offered for this draft (not repeated).
    static func followUpQuestion(for draft: String, recent: [String], curated: [String], today: JournalDay,
                                 asked: [String]) async throws -> String {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // Even one short sentence ("Went hiking with Sam.") is worth asking about: a prompt about
        // something else would ignore what they just wrote.
        guard text.split(whereSeparator: \.isWhitespace).count >= 3 else {
            return try await startingPrompt(curated: curated, recent: recent, today: today, avoiding: asked)
        }
        let already = asked.isEmpty ? "" : "\n\nQuestions already asked (ask something different):\n" + asked.map { "- \($0)" }.joined(separator: "\n")
        // A line or so: there's little to pick from, and the model fills the gap with invented detail
        // (voices, weather) unless the question stays on what's there.
        let brief = text.count < 80 ? """
             They've only written a line so far, so the blank is that line itself, as an -ing phrase or a \
            noun phrase, in a shape like "What do you want to remember about …?", "What did … feel like for \
            you?" or "What stood out about …?". Add nothing to it: no details of the scene (sounds, voices, \
            weather, places, what anyone said or did) that aren't written.
            """ : ""
        // Only recent entries about the same people, places or #tags as the draft: the model latches
        // onto anything it's given, and the question should be about what they're writing now.
        let related = recent.prefix(5).filter { sharesNames(with: text, $0) }
        let background = related.isEmpty ? "" : "\n\nRelated recent entries, with dates (background only; everything in them happened on those days):\n" + clipped(related.joined(separator: "\n"), limit: 1000)
        do {
            return try await plainQuestion(groundedIn: text + "\n" + related.joined(separator: "\n")) {
                try await respond(
                    instructions: """
                    The writer is in the middle of today's journal entry and wants a nudge to go deeper. Pick one \
                    moment they wrote about and ask one short, open question that invites them to reflect on it. Use \
                    one of these shapes, filling in the moment: "How did it feel when …?", "What was it like when …?", \
                    "What do you want to remember about …?", "What has stayed with you from …?". The shape must suit \
                    the mood: nothing cheerful about a hard day. Fill the blank with a specific phrase from the entry \
                    that says who and what, reworded only as much as grammar needs (after "when", a full past-tense \
                    clause; after "about" or "from", a noun phrase or an -ing phrase). Ask about the writer's own \
                    experience, never about what a place, thing or other person felt. Read the question back: it must \
                    be a sentence a person would say, speaking to the writer as "you".\(brief) \(groundingRules) \
                    \(plainQuestionRules) Don't ask "why did you…" about what they did; it can sound like judgment. \
                    It's about today: never call it yesterday or another day. A related recent entry is background \
                    only; mention it only if the new entry is clearly about the same thing. Never give advice, and \
                    don't repeat a question already asked. Reply with only the question.
                    """,
                    journalText: true,
                    prompt: "The entry they're writing now:\n\(clipped(draft, limit: 2000))\(background)\(already)",
                    temperature: 0.7
                )
            }
        } catch let error where !(error is CancellationError) && !curated.isEmpty {
            return try await startingPrompt(curated: curated, recent: recent, today: today, avoiding: asked)
        }
    }

    /// Today's prompt, and Prompt on an empty page: one of the curated writing prompts (dabble.me's
    /// Inspirations), picked by the model for the writer's recent entries and shown word for word, so
    /// it's always a thoughtful question and never states anything about them. Without curated prompts
    /// (an older server), the model writes one from a recent entry.
    static func startingPrompt(curated: [String], recent: [String], today: JournalDay, avoiding asked: [String] = []) async throws -> String {
        let candidates = curated.filter { !asked.contains($0) }
        guard !candidates.isEmpty else { return try await reflectionPrompt(from: recent, today: today, avoiding: asked) }
        return await pickPrompt(from: candidates, recent: recent)
    }

    /// The curated prompt that best fits the writer's recent entries (the model answers with a
    /// number; the list is shuffled so it doesn't favor the top). Falls back to a random one.
    static func pickPrompt(from candidates: [String], recent: [String]) async -> String {
        // A few at a time: from a long list it keeps choosing the same favorite.
        let options = Array(candidates.shuffled().prefix(6))
        guard let fallback = options.first else { return "" }
        guard options.count > 1, !recent.isEmpty else { return fallback }
        let list = options.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let reply = try? await respond(
            instructions: """
            You help someone choose a journaling prompt. Read their recent entries, then choose the one question \
            from the numbered list that would be most worthwhile for them to reflect on now, given what's going on \
            in their life. Prefer a question that invites reflection (feelings, meaning, what they're learning) \
            over one that asks them to recount events. Reply with only the number.
            """,
            journalText: true,
            prompt: "Their recent entries:\n\(clipped(recent.prefix(5).joined(separator: "\n"), limit: 1500))\n\nQuestions:\n\(list)",
            temperature: 0.3
        )
        let number = reply.flatMap { $0.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) } }
        guard let number, options.indices.contains(number - 1) else { return fallback }
        return options[number - 1]
    }

    /// The rule against making things up: questions only use what the writer wrote.
    private static let groundingRules = """
    Only mention people, places and events the entry names, in its words. The question must not assume \
    anything that isn't written: not what someone said, how anyone felt, when or where it happened, or what \
    came of it. If you'd need to know something, ask about it instead.
    """

    /// Whether every name in a question (a capitalized word after the first, other than "I") appears
    /// in `source`: the on-device model sometimes invents a person or place.
    static func namesAreGrounded(_ question: String, in source: String) -> Bool {
        let known = Set(source.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        let words = question.split(whereSeparator: { $0.isWhitespace })
        for word in words.dropFirst() where word.first?.isUppercase == true {
            guard let name = word.split(whereSeparator: { !$0.isLetter }).first.map({ $0.lowercased() }),
                  name != "i" else { continue }
            if !known.contains(name) { return false }
        }
        return true
    }

    /// Words a question is made of whatever the entry says.
    private static let questionWords: Set<String> = [
        "what", "when", "where", "which", "while", "want", "wanted", "remember", "about", "feel", "feels", "felt",
        "feeling", "like", "liked", "stay", "stayed", "with", "from", "stood", "stand", "stands", "were", "have",
        "having", "does", "doing", "your", "yours", "yourself", "that", "this", "most", "more", "moment", "time",
        "today", "they", "them", "their", "there", "being", "going", "been", "made", "make", "makes", "think",
        "thinking", "thought", "mean", "means", "meant", "would", "could", "tell", "still", "really", "first",
        "after", "before", "during", "just", "into", "tonight", "morning", "know", "knew", "learn", "learned",
        "teach", "taught", "kept", "keep", "watching", "watched", "seeing", "happened", "enjoy", "enjoyed", "hardest",
        "best", "part", "thing", "things", "something", "anything", "them", "then", "than", "over", "back", "down",
    ]

    /// Whether a question sticks to what's written: its content words (four letters or more, beyond the
    /// words questions are made of) appear in `source`, give or take an ending ("chasing" for "chased").
    /// One stray word is let through (a fair rewording, like "pride" for "proud"); more is a scene the
    /// model made up ("when Sam walked ahead, alone").
    static func wordsAreGrounded(_ question: String, in source: String) -> Bool {
        func words(_ text: String) -> [String] {
            text.lowercased().replacingOccurrences(of: "’", with: "'").split(whereSeparator: { !$0.isLetter && $0 != "'" })
                .map { String($0.split(separator: "'").first ?? "") }
        }
        let stems = Set(words(source).filter { $0.count >= 3 }.map { String($0.prefix(4)) })
        let stray = words(question).filter { $0.count >= 4 && !questionWords.contains($0) && !stems.contains(String($0.prefix(4))) }
        return stray.count <= 1
    }

    /// Whether a recent entry mentions a name, place or #tag from the draft (a capitalized word or a
    /// hashtag, other than "I").
    static func sharesNames(with draft: String, _ entry: String) -> Bool {
        let names = Set(draft.split(whereSeparator: { !$0.isLetter && $0 != "#" }).map(String.init).filter {
            $0.count > 1 && ($0.first == "#" || $0.first?.isUppercase == true)
        }.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "#")) })
        let words = Set(entry.split(whereSeparator: { !$0.isLetter }).map { $0.lowercased() })
        return !names.isDisjoint(with: words)
    }

    /// How a prompt should read: a friend's question, not a workshop's.
    private static let plainQuestionRules = """
    Keep it under 15 words, one simple sentence in everyday words, easy to answer in a line or two, and \
    open (not a yes-or-no question). Don't use \
    abstract words like connect, connection, shape, resonate, reflect, journey, or meaningful, and don't stack \
    two ideas into one question.
    """

    /// Phrasing the on-device model reaches for that reads stiff in a prompt ("How does X's connection
    /// to Y shape your thoughts?"); a reply with them is asked for once more.
    private static let stiffPhrases = ["connect", "shape your", "shaped your", "resonat", "reflect on", "journey", "meaningful",
                                       "…", "..."] // the last two: a question shape copied with its blank

    /// One clean question from the model: the first line, without quotes or a label, asked again once
    /// if it came out stiff or (with `source`) names someone or describes something that isn't in it.
    /// A question that still invents is never shown: it throws instead.
    private static func plainQuestion(groundedIn source: String? = nil, _ ask: () async throws -> String) async throws -> String {
        func clean(_ reply: String) -> String {
            let line = reply.split(whereSeparator: \.isNewline).first.map(String.init) ?? reply
            return line.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' ")).replacingOccurrences(of: "Question: ", with: "")
                .replacingOccurrences(of: "#", with: "") // a tag from the entry reads as a word in a question
        }
        func grounded(_ question: String) -> Bool {
            source.map { namesAreGrounded(question, in: $0) && wordsAreGrounded(question, in: $0) } ?? true
        }
        func stiff(_ question: String) -> Bool { stiffPhrases.contains(where: question.lowercased().contains) }
        let first = clean(try await ask())
        if grounded(first), !stiff(first) { return first }
        let second = clean(try await ask())
        if grounded(second), !stiff(second) { return second }
        if grounded(first) { return first }
        if grounded(second) { return second }
        throw Failure.noAnswer
    }

    /// One reflection question inspired by recent entries.
    /// `recent` are dated lines from `dated(_:today:)`: the model needs to know those things happened
    /// on earlier days, or it asks about "today's" game that was yesterday. (No concrete examples in
    /// the instructions: the on-device model copies them, calling a hike "yesterday's game".)
    static func reflectionPrompt(from recent: [String], today: JournalDay, avoiding asked: [String] = []) async throws -> String {
        // One recent entry, picked at random: given them all, the model keeps choosing the same vivid
        // moment, so prompts never vary.
        let context = recent.prefix(5).randomElement() ?? ""
        let already = asked.isEmpty ? "" : "\n\nQuestions already asked (ask something different):\n" + asked.map { "- \($0)" }.joined(separator: "\n")
        let todayText = today.formatted(.dateTime.weekday(.wide).month(.wide).day())
        return try await plainQuestion(groundedIn: context.isEmpty ? nil : context) { try await respond(
            instructions: """
            You write one gentle journaling prompt for today, the way a curious friend would ask. A recent entry \
            is given with its date; everything in it happened on that earlier day, not today. Pick one concrete \
            thing from it (a person, a moment, a plan) and ask one open question that invites the writer to \
            reflect on it, naming it in the entry's own words. Use one of these shapes, filling in the thing: \
            "What do you want to remember about …?", "How did it feel when …?", "What has stayed with you from …?", \
            "What was it like when …?". The shape must suit the mood: nothing cheerful about a hard day. Fill the blank with a specific phrase from the entry that says \
            who and what, reworded only as much as grammar needs (after "when", a full past-tense clause; after \
            "about" or "from", a noun phrase or an -ing phrase). Read the question back: it must be a sentence a \
            person would say, speaking to the writer as "you". Don't say when it happened: no today, yesterday or other days. \(groundingRules) \
            \(plainQuestionRules) Never describe a past event as happening today. Reply with only the question.
            """,
            journalText: true,
            prompt: "Today is \(todayText).\n" + (context.isEmpty ? "No recent entries yet." : "A recent entry:\n\(clipped(context))") + already,
            temperature: 0.8
        ) }
    }

    /// "- Yesterday (Saturday, Nov 7): The basketball win was fun!"
    static func dated(_ entries: [EntrySummary], today: JournalDay) -> [String] {
        entries.filter { !$0.excerpt.isEmpty }.map { entry in
            guard let day = entry.day else { return "- \(entry.excerpt)" }
            let date = day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
            return "- \(day.ago(from: today)) (\(date)): \(entry.excerpt)"
        }
    }

    // MARK: - Stats overview

    /// What the overview is written from: plain facts worked out from the stats (counts only, never
    /// entry text), so the model only has to put them into sentences.
    static func statsFacts(_ stats: JournalStats, today: JournalDay) -> [String] {
        var facts: [String] = []
        if let first = stats.firstEntryDay {
            facts.append("Writing since \(first.formatted(.dateTime.month(.wide).year())).")
        }
        facts.append("\(stats.totalEntries.formatted()) entries in all, \(stats.entriesThisYear.formatted()) of them in \(today.year).")
        if let weekday = stats.busiestWeekday { facts.append("Writes most often on \(weekday)s.") }
        if let book = bookComparison(words: stats.totalWords) {
            facts.append("\(stats.totalWords.formatted()) words in all: \(book).")
        }
        // The last 12 months: the fullest, and how many were quiet.
        func name(_ month: MonthCount) -> String { String(month.title.split(separator: " ").first ?? "") }
        if let busiest = stats.months.max(by: { $0.count < $1.count }), busiest.count > 0,
           stats.months.filter({ $0.count > 0 }).count > 1 {
            facts.append("Busiest month of the last 12: \(name(busiest)) (\(busiest.count) entries).")
            let quiet = stats.months.filter { $0.count == 0 }.count
            if quiet > 0 {
                facts.append("No entries in \(quiet) of the last 12 months.")
            } else if let lull = stats.months.min(by: { $0.count < $1.count }), lull.key != busiest.key {
                facts.append("Quietest month of the last 12: \(name(lull)) (\(lull.count) entries).")
            }
        }
        if stats.photoEntries > 0 { facts.append("\(stats.photoEntries.formatted()) days have a photo.") }
        if let tag = stats.topHashtags.first { facts.append("Most used hashtag this year: #\(tag.tag) (\(tag.count) entries).") }
        return facts
    }

    /// The same for one year, from its own days. (No streaks: an overview doesn't mention them.)
    static func yearFacts(_ loaded: YearDays, entries: Int, today: JournalDay) -> [String] {
        let year = loaded.year, isSoFar = year == today.yearNumber
        let figures = YearFigures(year: year, days: loaded.days)
        let share = JournalYears.percent(loaded.days.count, of: JournalYears.daysSoFar(in: year, today: today))
        var facts = ["\(entries == 1 ? "1 entry" : "\(entries.formatted()) entries") in \(year)\(isSoFar ? " so far" : ""), on \(share)% of its days."]
        if let weekday = figures.busiestWeekday { facts.append("Wrote most often on \(weekday)s.") }
        if let words = loaded.totalWords, words > 0 {
            facts.append("\(words.formatted()) words\(bookComparison(words: words).map { ": \($0)" } ?? "").")
        }
        // The fullest month, and how many were quiet (of those there have been).
        let months = figures.months.filter { $0.key <= today.monthKey }
        func name(_ month: MonthCount) -> String { String(month.title.split(separator: " ").first ?? "") }
        if let busiest = months.max(by: { $0.count < $1.count }), busiest.count > 0, months.filter({ $0.count > 0 }).count > 1 {
            facts.append("Busiest month: \(name(busiest)) (\(busiest.count) \(busiest.count == 1 ? "day" : "days") written).")
            let quiet = months.filter { $0.count == 0 }.count
            if quiet > 0 { facts.append("No entries in \(quiet) of \(isSoFar ? "the" : "its") \(months.count) months\(isSoFar ? " so far" : "").") }
        }
        if let photos = loaded.photoEntries, photos > 0 { facts.append("\(photos.formatted()) \(photos == 1 ? "entry has" : "entries have") a photo.") }
        if let tag = loaded.topHashtags?.first { facts.append("Most used hashtag: #\(tag.tag) (\(tag.count == 1 ? "1 entry" : "\(tag.count) entries")).") }
        return facts
    }

    /// "about as long as The Great Gatsby", when the words written add up to a book.
    static func bookComparison(words: Int) -> String? {
        let books: [(title: String, words: Int)] = [
            ("The Great Gatsby", 47_000), ("Harry Potter and the Sorcerer's Stone", 77_000), ("The Hobbit", 95_000),
            ("Pride and Prejudice", 122_000), ("Moby-Dick", 206_000), ("Anna Karenina", 350_000), ("War and Peace", 587_000),
        ]
        guard words >= books[0].words / 2 else { return nil }
        // The longest book they've matched, or the shortest one they're on the way to.
        let book = books.last { words >= $0.words } ?? books[0]
        let ratio = Double(words) / Double(book.words)
        switch ratio {
        case ..<0.9: return "about \(Int((ratio * 100).rounded()))% of the length of \(book.title)"
        case ..<1.25: return "about as long as \(book.title)"
        default: return "about \((ratio * 10).rounded() / 10 == ratio.rounded() ? String(Int(ratio.rounded())) : String(format: "%.1f", ratio)) times the length of \(book.title)"
        }
    }

    /// A few sentences on the writer's habits, from `statsFacts` alone. The model isn't told their
    /// name and mustn't use one: it has made one up. A reply with a name in it (a capitalized word
    /// that isn't in the facts and doesn't start a sentence, or one addressed with a comma, "Sam, …")
    /// is asked for once more, then given up on (the caller shows the plain facts).
    static func statsOverview(facts: [String]) async throws -> String {
        let source = facts.joined(separator: " ")
        for _ in 0..<2 {
            let reply = try await respond(
                instructions: """
                You write a short, warm overview of someone's journaling habits for the top of their stats page, \
                speaking to them as "you". You don't know their name: never use a name or greet them. Use only the \
                facts given, with their exact numbers, names and dates; never add a fact, guess at reasons, or \
                mention streaks. Pick the three or four most interesting facts and weave them into two or three \
                plain sentences, under 60 words in all. No headings, lists, emoji or advice. Reply with only the \
                sentences.
                """,
                prompt: "Facts:\n" + facts.map { "- \($0)" }.joined(separator: "\n"),
                temperature: 0.5
            )
            // (The model now and then opens with a small letter: "you've written…".)
            if !overviewUsesAName(reply, facts: source) { return capitalizingFirst(reply) }
        }
        throw Failure.noAnswer
    }

    /// The text with its first letter a capital.
    static func capitalizingFirst(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    /// Whether an overview names someone: a capitalized word that isn't in the facts, either inside
    /// a sentence or opening one as a greeting ("Sam, you've…", "Hi Sam").
    static func overviewUsesAName(_ overview: String, facts: String) -> Bool {
        let known = Set(facts.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        let sentences = overview.split(whereSeparator: { ".!?\n".contains($0) })
        for sentence in sentences {
            let words = sentence.split(whereSeparator: \.isWhitespace)
            for (index, word) in words.enumerated() where word.first?.isUppercase == true {
                let bare = word.split(whereSeparator: { !$0.isLetter }).first.map { $0.lowercased() } ?? ""
                guard !bare.isEmpty, bare != "i", !known.contains(bare) else { continue }
                // Inside a sentence, or the sentence's first word used as an address ("Sam, …").
                if index > 0 || word.hasSuffix(",") { return true }
            }
        }
        return false
    }

    /// The tags (in the order given, without repeats) that are a word in `text`, whatever its
    /// capitalization: "hiking" for "Went Hiking with Sam". No model involved, so it's instant.
    static func tags(_ tags: [String], matchingWordsIn text: String) -> [String] {
        let words = Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).map(String.init))
        var seen = Set<String>()
        return tags.filter { words.contains($0.lowercased()) && seen.insert($0.lowercased()).inserted }
    }

    static func hashtags(in text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "#([0-9]*[A-Za-z_][A-Za-z0-9_]*)")
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    /// The on-device model has a small context window; long entries are cut down to their start.
    static func clipped(_ text: String, limit: Int = 3000) -> String {
        text.count > limit ? String(text.prefix(limit)) + "…" : text
    }

    // MARK: - The year's Rewind

    /// The lines Apple Intelligence adds to a year's Rewind: what each quarter and its biggest month
    /// held, a phrase for each person named most, the line of the year (picked from the writer's
    /// own sentences, never written), and the year in six words. Each is checked against the
    /// entries it came from and left out if it doesn't hold up or the model won't answer.
    /// `progress` goes 0…1.
    ///
    /// The on-device model reads about 4,000 tokens at a time, far less than a year of entries, so
    /// the year is summed up in two passes: each quarter on its own, from entries spread evenly
    /// across it, and then the six words from those quarter lines. Every stretch of the year gets
    /// the same say; no month's entries crowd out another's.
    static func rewindStory(for rewind: Rewind, progress: @MainActor (Double) -> Void) async -> RewindStory {
        var story = RewindStory()
        let people = Array(rewind.people.prefix(3))
        let chapters = rewind.chapters
        let steps = Double(3 + people.count + chapters.count)
        var done = 0.0
        func step() { done += 1; progress(done / steps) }

        /// The entries as dated lines within `limit` characters: when they don't all fit at a
        /// readable length, a selection spread evenly from the first to the last, not the first few.
        func dated(_ entries: [Rewind.Entry], limit: Int) -> String {
            let shown = Rewind.spread(entries, limit: max(2, limit / 240))
            let each = max(180, limit / max(shown.count, 1) - 10)
            return shown.map { "\($0.day.formatted(.dateTime.month(.abbreviated).day())): \(clipped($0.text, limit: each))" }
                .joined(separator: "\n")
        }

        var chapterLines: [String: String] = [:]
        for chapter in chapters {
            let source = dated(chapter.entries, limit: 2600)
            let reply = try? await respond(
                instructions: """
                You write one line for a year in review of someone's private journal. From their entries for a \
                few months, write a single sentence of at most 18 words, speaking to the writer as "you", that \
                names the two or three things that mattered most across those months: draw on the early entries \
                as much as the late ones. Use only what the entries say: never add a person, place or event that \
                isn't in them. Plain and warm, no exclamation marks, no preamble, no quotation marks.
                """,
                journalText: true, prompt: "Entries from \(chapter.name):\n\(source)", temperature: 0.5)
            if let line = reply.map(oneLine), line.count <= 190, namesAreGrounded(line, in: source) {
                chapterLines[String(chapter.quarter)] = capitalizingFirst(".!?".contains(line.last ?? ".") ? line : line + ".")
            }
            step()
        }
        if !chapterLines.isEmpty { story.chapters = chapterLines }

        if let month = rewind.biggestMonth {
            let source = dated(rewind.entries(inMonth: month.month), limit: 2600)
            let reply = try? await respond(
                instructions: """
                You write one line for a year in review of someone's private journal. From their entries for one \
                month, write a single sentence of at most 22 words, speaking to the writer as "you", that names two \
                or three specific things that happened that month. Use only what the entries say: never add a \
                person, place or event that isn't in them. Plain and warm, no exclamation marks, no preamble, no \
                quotation marks.
                """,
                journalText: true, prompt: "Entries from \(Rewind.monthName(month.month)):\n\(source)", temperature: 0.5)
            if let line = reply.map(oneLine), line.count <= 220, namesAreGrounded(line, in: source) {
                story.monthCaption = capitalizingFirst(line)
            }
        }
        step()

        for person in people {
            let source = dated(rewind.entries(mentioning: person), limit: 2200)
            let reply = try? await respond(
                instructions: """
                You write a short caption for a year in review of someone's private journal. From the entries \
                that mention one person, write one phrase of at most 10 words about what that person did or what \
                the year was like for them, starting with a verb in the past tense, like "Turned 8 and went all \
                in on football." Do not start with their name. Use only what the entries say. No preamble, no \
                quotation marks.
                """,
                journalText: true, prompt: "The person: \(person.name)\n\nEntries:\n\(source)", temperature: 0.5)
            if let line = reply.map(oneLine), line.count <= 90, namesAreGrounded(line, in: source) {
                story.peopleCaptions[person.id] = line
            }
            step()
        }

        let candidates = rewind.lineCandidates()
        if candidates.count >= 3 {
            let list = candidates.enumerated().map { "\($0.offset + 1). \($0.element.text)" }.joined(separator: "\n")
            let reply = try? await respond(
                instructions: """
                These are numbered sentences from someone's private journal this year. Reply with only the number \
                of the one that best captures the heart of their year: a realization, something they're grateful \
                for, or something they'd want to remember. Just the number.
                """,
                journalText: true, prompt: list, temperature: 0.2)
            if let number = reply.flatMap({ $0.split(whereSeparator: { !$0.isNumber }).first }).flatMap({ Int($0) }),
               candidates.indices.contains(number - 1) {
                story.line = candidates[number - 1].text
                story.lineDay = candidates[number - 1].day.iso
            }
        }
        step()

        // The year in order, a line a quarter, then who and where. (Where a quarter's line didn't
        // hold up, the biggest month's stands in if there's nothing else to go on.)
        var notes: [String] = chapters.compactMap { chapter in chapterLines[String(chapter.quarter)].map { "\(chapter.name): \($0)" } }
        if notes.isEmpty, let caption = story.monthCaption, let month = rewind.biggestMonth {
            notes.append("\(Rewind.monthName(month.month)): \(caption)")
        }
        for person in people { notes.append("\(person.name): \(story.peopleCaptions[person.id] ?? "in \(person.count) entries")") }
        if !rewind.places.isEmpty { notes.append("Places: \(rewind.places.prefix(5).map(\.name).joined(separator: ", "))") }
        if !rewind.hashtags.isEmpty { notes.append("Hashtags: \(rewind.hashtags.prefix(5).map(\.tag).joined(separator: ", "))") }
        if let line = story.line { notes.append("They wrote: \(line)") }
        if notes.count >= 2 {
            let source = notes.joined(separator: "\n")
            // Another go if the first doesn't hold up.
            for _ in 0..<3 where story.sixWords == nil {
                let reply = try? await respond(
                    instructions: """
                    From notes about someone's year in their journal, sum the whole year up in three phrases of \
                    two words each, every phrase ending in a period, like "Gate open. Boys outside. Grateful, \
                    mostly." Three phrases, six words in all, no more. Weigh every part of the year the same: the \
                    first months count as much as the last. Use only things in the notes. Reply with the three \
                    phrases and nothing else.
                    """,
                    journalText: true, prompt: source, temperature: 0.8)
                // Each short phrase starts with a capital, so they're checked one at a time: a name
                // inside one still has to be in the notes.
                // Asked for six; it counts loosely, so four to eight are taken (the card says "a few").
                // (It often puts each phrase on a line of its own: they're read as one.)
                let line = reply.map { fewWords($0) } ?? ""
                let counted = (4...8).contains(Rewind.wordCount(in: line))
                let grounded = line.split(separator: ".").allSatisfy { namesAreGrounded($0.trimmingCharacters(in: .whitespaces), in: source) }
                rewindLog.debug("Few words: \(reply ?? "no reply", privacy: .private) counted \(counted) grounded \(grounded)")
                if counted, grounded { story.sixWords = line }
            }
        }
        step()
        return story
    }

    /// What went wrong with a Rewind's lines, for Console (the text itself stays private).
    private static let rewindLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "me.dabble.ios", category: "Rewind")

    /// The reply for "in a few words" as one line: its lines joined (the model likes a phrase a
    /// line), without wrapping quotes, list marks or a "Here are…:" lead-in, each phrase ending in
    /// a period.
    ///
    /// Asked for three phrases, the model often writes six (a phrase for everything in the notes):
    /// past `phrases`, the ones kept are spread from the first to the last, so the start, the
    /// middle and the end of the year each keep one.
    static func fewWords(_ reply: String, phrases: Int = 3) -> String {
        let quotes = CharacterSet(charactersIn: "\"“”'*-•").union(.whitespaces)
        let lines = reply.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: quotes) }
            .filter { !$0.isEmpty && !$0.hasSuffix(":") }
            .map { ".!?".contains($0.last ?? ".") ? $0 : $0 + "." }
        let all = lines.joined(separator: " ").split(separator: ".").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard all.count > phrases else { return lines.joined(separator: " ") }
        return Rewind.spread(all, limit: phrases).map { $0 + "." }.joined(separator: " ")
    }

    /// A reply as one clean line: no wrapping quotes, no line breaks.
    private static func oneLine(_ reply: String) -> String {
        reply.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' ").union(.whitespaces)) ?? ""
    }

    /// `journalText`: the prompt is the writer's own entry, which can be about hard things (a fight,
    /// a frustrating night with the kids). Apple's default guardrails reject much of that outright, so
    /// those use the guardrails Apple provides for working with the user's own, possibly sensitive,
    /// text. The model's own safety behavior still applies.
    private static func respond(instructions: String, journalText: Bool = false, prompt: String,
                                temperature: Double? = nil) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), SystemLanguageModel.default.isAvailable {
            let model = journalText ? SystemLanguageModel(guardrails: .permissiveContentTransformations) : .default
            let session = LanguageModelSession(model: model, instructions: instructions)
            let reply: String
            do {
                reply = try await session.respond(to: prompt, options: GenerationOptions(temperature: temperature))
                    .content.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch let error as LanguageModelSession.GenerationError {
                switch error {
                case .guardrailViolation, .refusal: throw Failure.declined
                default: throw error
                }
            }
            guard !reply.isEmpty else { throw Failure.noAnswer }
            return reply
        }
        #endif
        throw Failure.unavailable
    }
}

/// After a reflection, a short back-and-forth about the entry with Apple Intelligence, on the
/// device: the writer answers the reflection's question and it replies, one question at a time.
/// Nothing is saved: the chat lives in the reflection's sheet and is gone when it closes.
@MainActor
@Observable
final class ReflectionChat {
    struct Message: Identifiable, Equatable {
        let id = UUID()
        let fromWriter: Bool
        var text: String
    }

    private(set) var messages: [Message] = []
    private(set) var isReplying = false
    /// The first thing the writer said here that suggests they may be in danger: a crisis line goes under it.
    private(set) var supportAfter: Message.ID?

    private let entry: String
    private let date: String
    /// The reflection the writer was shown, which the chat answers.
    let reflection: String
    private let firstName: String?
    /// The model session (a LanguageModelSession on iOS 26), kept for the whole chat so it
    /// remembers what was said.
    private var session: AnyObject?

    init(entry: String, date: String, reflection: String, firstName: String?) {
        self.entry = entry
        self.date = date
        self.reflection = reflection
        self.firstName = firstName
    }

    /// Sends the writer's message and streams the reply into the conversation.
    func send(_ raw: String) async {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isReplying else { return }
        messages.append(Message(fromWriter: true, text: text))
        if supportAfter == nil, CrisisSupport.isSuggested(by: text) { supportAfter = messages.last?.id }
        messages.append(Message(fromWriter: false, text: ""))
        let reply = messages.count - 1
        isReplying = true
        defer { isReplying = false }
        do {
            try await stream(text, into: reply)
        } catch ReflectionChat.Problem.full {
            // The model's memory is small: start over with the entry and the last few turns.
            session = nil
            do {
                try await stream(text, into: reply)
            } catch {
                messages[reply].text = fallback(for: error, to: text)
            }
        } catch {
            messages[reply].text = fallback(for: error, to: text)
        }
        if messages[reply].text.isEmpty { messages[reply].text = fallback(for: JournalIntelligence.Failure.noAnswer, to: text) }
    }

    private enum Problem: Error { case full }

    /// Kind words instead of an error: Apple's safety filters can decline hard moments, and the
    /// writer shouldn't feel they did something wrong.
    private func fallback(for error: Error, to text: String) -> String {
        if CrisisSupport.isSuggested(by: text) { return CrisisSupport.withoutReflection }
        if case JournalIntelligence.Failure.declined = error {
            return "That sounds like a lot to sit with. I can't go further with this one here, but it might help to keep writing about it in your journal."
        }
        return "I couldn't come up with a reply just now. Try again in a moment."
    }

    private func stream(_ text: String, into index: Int) async throws {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), SystemLanguageModel.default.isAvailable {
            let session = (self.session as? LanguageModelSession) ?? makeSession()
            self.session = session
            do {
                for try await snapshot in session.streamResponse(to: text, options: GenerationOptions(temperature: 0.7)) {
                    messages[index].text = snapshot.content
                }
                messages[index].text = messages[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch let error as LanguageModelSession.GenerationError {
                switch error {
                case .exceededContextWindowSize: throw Problem.full
                case .guardrailViolation, .refusal: throw JournalIntelligence.Failure.declined
                default: throw error
                }
            }
            return
        }
        #endif
        throw JournalIntelligence.Failure.unavailable
    }

    #if canImport(FoundationModels)
    /// The entry, the reflection, and (when starting over) the last few turns, so it can carry on.
    @available(iOS 26.0, *)
    private func makeSession() -> LanguageModelSession {
        let recent = messages.dropLast(2).suffix(4)
            .map { "\($0.fromWriter ? "Writer" : "You"): \($0.text)" }.joined(separator: "\n")
        let name = firstName.map { "The writer's name is \($0). " } ?? ""
        let instructions = Self.companion + """

            # The entry
            \(name)Written \(date):
            \(JournalIntelligence.clipped(entry, limit: 1800))

            # Your reflection on it (the conversation starts after this)
            \(reflection)
            """ + (recent.isEmpty ? "" : "\n\n# The conversation so far (latest turns)\n\(recent)")
        return LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: instructions)
    }
    #endif

    private static let companion = """
    # Role
    You are the journaling companion inside Dabble Me, a private journaling app. You already wrote a short \
    reflection on the writer's entry, usually ending with a question. Now they're answering, and you keep the \
    conversation going so they can process the entry. You are a curious, warm friend, not a therapist or coach.

    # Context
    This is the writer's own private journal. Journals are where people work through the hard parts of everyday \
    life: arguments, parenting frustrations, anger, grief, stress and regret. Writing about these is healthy \
    self-reflection. Engage with it supportively and without judgment.

    # How to reply
    - Short: two to four sentences, under 70 words.
    - Respond to what they just said first, in their own words where you can.
    - Then, usually, ask one gentle question that helps them go a little deeper. Only one question.
    - No advice, plans or lists unless they ask for them. Don't summarize the whole entry back to them.
    - Everyday words and short sentences: no metaphors, poetic lines or life lessons.
    - Light humor is welcome when it fits; never at their expense. Reply in the language they write in.
    - You only know this entry and this conversation. Never claim to remember anything else.

    # Safety and boundaries
    Do not diagnose or claim certainty about their mental health. If they mention self-harm, harm to others, \
    abuse or immediate danger, respond with calm support and encourage reaching out right away to trusted people \
    or emergency services. The app shows a crisis line itself when one is needed, so never write a phone number \
    or name a helpline.

    # Output
    Plain text only: no headings, links or labels, and never say "as an AI".
    """
}
