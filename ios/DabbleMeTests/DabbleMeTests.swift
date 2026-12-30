import Foundation
import ImageIO
import UIKit
import Testing
import UniformTypeIdentifiers
@testable import DabbleMe

struct NativeAuthTests {
    @Test func base64URLRoundTripsWithoutPadding() throws {
        let bytes = Data([0xfb, 0xff, 0xfe, 0x00, 0x01])
        let encoded = NativeAuth.base64URL(bytes)
        #expect(encoded == "-__-AAE")
        #expect(NativeAuth.data(base64URL: encoded) == bytes)
    }

    @Test func passkeyConfirmationKeepsWebAuthnKeys() throws {
        let assertion = PasskeyAssertion(credentialID: Data([1]), clientDataJSON: Data([2]), authenticatorData: Data([3]),
                                         signature: Data([4]), userID: Data("7".utf8))
        let challenge = try APIClient.decoder.decode(NativeAuth.PasskeyChallenge.self,
                                                     from: Data(#"{"challenge_token":"t","challenge":"c","rp_id":"dabble.me"}"#.utf8))
        let json = try JSONEncoder().encode(NativeAuth.PasskeyConfirmation(assertion: assertion, challenge: challenge))
        let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(object["challenge_token"] as? String == "t")
        let credential = try #require(object["credential"] as? [String: Any])
        #expect(credential["rawId"] as? String == "AQ")
        let response = try #require(credential["response"] as? [String: Any])
        #expect(Set(response.keys) == ["clientDataJSON", "authenticatorData", "signature", "userHandle"])
        #expect(response["userHandle"] as? String == "Nw")
    }

    @Test func newPasskeyKeepsWebAuthnKeys() throws {
        let registration = PasskeyRegistration(credentialID: Data([1]), clientDataJSON: Data([2]), attestationObject: Data([3]))
        let creation = try APIClient.decoder.decode(NativeAuth.PasskeyCreation.self, from: Data(
            #"{"challenge_token":"t","challenge":"c","rp_id":"dabble.me","user_id":"Nw","user_name":"a@b.c","exclude_credentials":[]}"#.utf8))
        #expect(NativeAuth.data(base64URL: creation.userId) == Data("7".utf8))
        let json = try JSONEncoder().encode(NativeAuth.NewPasskey(registration: registration, creation: creation,
                                                                   nickname: "n", setupToken: "s", password: nil))
        let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(object["challenge_token"] as? String == "t")
        #expect(object["setup_token"] as? String == "s")
        #expect(object["current_password"] == nil)
        let credential = try #require(object["credential"] as? [String: Any])
        let response = try #require(credential["response"] as? [String: Any])
        #expect(Set(response.keys) == ["clientDataJSON", "attestationObject"])
    }

    @Test func otpRequiredAsksForTheCode() {
        let body = Data(#"{"error":"otp_required","message":"Enter the code."}"#.utf8)
        #expect(NativeAuth.failure(status: 401, data: body) == .needsCode)
    }

    @Test func throttledSaysToWait() {
        #expect(NativeAuth.failure(status: 429, data: Data("Retry later".utf8)) == .message("Too many tries. Wait a few minutes, then try again."))
    }
}

struct JournalDayTests {
    @Test func formatsWithoutShiftingTheDay() throws {
        let day = try #require(JournalDay("2025-03-04"))
        #expect(day.dayNumber == "4")
        #expect(day.monthKey == "2025-03")
        #expect(day.year == "2025")
    }

    @Test func roundTripsThroughTheLocalCalendar() throws {
        for timeZone in ["Pacific/Kiritimati", "Pacific/Pago_Pago", "America/Denver"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: timeZone))
            let local = try #require(calendar.date(from: DateComponents(year: 2024, month: 12, day: 31, hour: 23)))
            #expect(JournalDay(localDate: local, calendar: calendar).iso == "2024-12-31")
        }
    }

    @Test func rejectsGarbage() {
        #expect(JournalDay("not-a-date") == nil)
    }

    /// An open entry's arrows step a calendar day at a time, across months, years and leap days.
    @Test func stepsByCalendarDay() throws {
        let day = try #require(JournalDay("2024-03-01"))
        #expect(day.adding(days: -1)?.iso == "2024-02-29")
        #expect(day.adding(days: 1)?.iso == "2024-03-02")
        #expect(JournalDay("2025-12-31")?.adding(days: 1)?.iso == "2026-01-01")
        #expect(JournalDay("2026-11-02")?.adding(days: -1)?.iso == "2026-11-01")
    }

    @Test func decodesADayWithoutAnEntry() throws {
        let json = #"{"date":"2024-06-21","entry":null,"previous_entry":{"id":1,"date":"2024-06-20"},"next_entry":null,"same_day":{"available":false,"count":2,"entries":[]}}"#
        let page = try APIClient.decoder.decode(DayPage.self, from: Data(json.utf8))
        #expect(page.entry == nil)
        #expect(page.previousEntry?.id == 1)
        #expect(page.nextEntry == nil)
        #expect(page.sameDay.count == 2)
        #expect(page.day?.iso == "2024-06-21")
    }
}

@MainActor
struct PromptGroundingTests {
    @Test func namesMustComeFromTheEntry() {
        let draft = "Boys had basketball practice. Leo hit three in a row and Coach Dana laughed."
        #expect(JournalIntelligence.namesAreGrounded("What did it feel like when Leo hit three in a row?", in: draft))
        #expect(JournalIntelligence.namesAreGrounded("Why did Coach Dana's laugh stay with you?", in: draft))
        #expect(!JournalIntelligence.namesAreGrounded("What did Sam think of the practice?", in: draft), "Sam isn't in the entry")
        #expect(!JournalIntelligence.namesAreGrounded("How did the game in Denver go?", in: draft), "Nor is Denver")
        #expect(JournalIntelligence.namesAreGrounded("What made I so happy?", in: draft), "\"I\" isn't a name")
    }

    /// A question may reword what's written, but not add a scene to it.
    @Test func questionsStickToWhatIsWritten() {
        let hike = "Went #hiking with Sam."
        #expect(JournalIntelligence.wordsAreGrounded("What do you want to remember about hiking with Sam?", in: hike))
        #expect(JournalIntelligence.wordsAreGrounded("What did going hiking with Sam feel like for you?", in: hike))
        #expect(!JournalIntelligence.wordsAreGrounded("What was it like when Sam walked ahead, alone?", in: hike))
        #expect(!JournalIntelligence.wordsAreGrounded("What did it feel like when Sam sang badly during the descent?", in: hike))
        #expect(!JournalIntelligence.wordsAreGrounded("What did Sam’s voice sound like when you were walking?", in: hike))
        let tooth = "Leo lost his first tooth tonight! He was so proud and a little scared of the blood."
        #expect(JournalIntelligence.wordsAreGrounded("What do you want to remember about Leo’s pride when he lost his first tooth?", in: tooth))
        #expect(JournalIntelligence.wordsAreGrounded("How did it feel when Leo was scared of the blood?", in: tooth))
    }
}

@MainActor
struct HashtagTypingTests {
    /// A "#" and a letter at the cursor is a hashtag being typed; a number first, or a "#" inside a word, isn't.
    @Test func findsTheHashtagBeingTyped() {
        func typed(_ text: String, at cursor: Int? = nil) -> String? {
            let string = text as NSString
            return RichTextEditorModel.hashtagBeingTyped(in: string, cursor: cursor ?? string.length)?.prefix
        }
        #expect(typed("Walked with #L") == "L")
        #expect(typed("Walked with #Leo_2") == "Leo_2")
        #expect(typed("#hik") == "hik")
        #expect(typed("#hiking is fun", at: 4) == "hik") // the cursor inside it: what's before the cursor
        #expect(typed("Walked with #") == nil)
        #expect(typed("Room #12") == nil)
        #expect(typed("#1st") == nil)
        #expect(typed("C#m") == nil)
        #expect(typed("##tag") == nil)
        #expect(typed("#Leo ") == nil)
        #expect(typed("no tag here") == nil)
        let found = RichTextEditorModel.hashtagBeingTyped(in: "Hi #Le" as NSString, cursor: 6)
        #expect(found?.range == NSRange(location: 3, length: 3))
        // Inside one: the whole hashtag is what a choice replaces, not just up to the cursor.
        let inside = RichTextEditorModel.hashtagBeingTyped(in: "#hiking is fun" as NSString, cursor: 4)
        #expect(inside?.prefix == "hik")
        #expect(inside?.range == NSRange(location: 0, length: 7))
    }

    /// Finishing a hashtag keeps what was typed as it was typed, and adds the rest.
    @Test func finishingKeepsTheWritersCapitals() {
        #expect(RichTextEditorModel.completion(of: "l", with: "Leo") == "leo")
        #expect(RichTextEditorModel.completion(of: "L", with: "leo") == "Leo")
        #expect(RichTextEditorModel.completion(of: "HI", with: "hiking") == "HIking")
        #expect(RichTextEditorModel.completion(of: "hik", with: "Hiking") == "hiking")
        #expect(RichTextEditorModel.completion(of: "x", with: "Leo") == "Leo") // not its beginning: the tag as it is
    }

    /// The writer's tags that start with it, the first of each spelling, without the one typed in full.
    @Test func offersTagsThatStartThatWay() {
        let tags = ["hiking", "Leo", "Hike", "leo", "home", "hi"]
        #expect(ComposeView.hashtagCompletions(for: "hi", from: tags) == ["hiking", "Hike"])
        #expect(ComposeView.hashtagCompletions(for: "L", from: tags) == ["Leo"])
        #expect(ComposeView.hashtagCompletions(for: "leo", from: tags).isEmpty)
        #expect(ComposeView.hashtagCompletions(for: "zz", from: tags).isEmpty)
    }
}

@MainActor
struct HashtagMatchingTests {
    /// The writer's tags that are words in the entry come first in the composer's row, without a model.
    @Test func tagsMatchWholeWordsWhateverTheCase() {
        let tags = ["travel", "Hiking", "sam", "work", "hiking", "hike"]
        #expect(JournalIntelligence.tags(tags, matchingWordsIn: "Went hiking with Sam. No workdays!") == ["Hiking", "sam"])
        #expect(JournalIntelligence.tags(tags, matchingWordsIn: "").isEmpty)
    }
}

@MainActor
struct StatsOverviewTests {
    @Test func wordsCompareToABookOnceThereAreEnough() {
        #expect(JournalIntelligence.bookComparison(words: 5_000) == nil)
        #expect(JournalIntelligence.bookComparison(words: 30_000) == "about 64% of the length of The Great Gatsby")
        #expect(JournalIntelligence.bookComparison(words: 50_000) == "about as long as The Great Gatsby")
        #expect(JournalIntelligence.bookComparison(words: 100_000) == "about as long as The Hobbit")
        #expect(JournalIntelligence.bookComparison(words: 1_200_000) == "about 2 times the length of War and Peace")
    }

    /// A picked year's overview is written from that year alone.
    @Test func aYearsFactsAreItsOwn() throws {
        let today = try #require(JournalDay("2026-12-28"))
        let past = YearDays(year: 2025, days: ["2025-01-06", "2025-01-13", "2025-03-03"], topHashtags: [HashtagCount(tag: "run", count: 2)],
                            totalWords: 5_000, photoEntries: 1)
        #expect(JournalIntelligence.yearFacts(past, entries: 4, today: today) == [
            "4 entries in 2025, on 1% of its days.",
            "Wrote most often on \(JournalDay("2025-01-06")!.formatted(.dateTime.weekday(.wide)))s.",
            "5,000 words.",
            "Busiest month: \(JournalDay("2025-01-01")!.formatted(.dateTime.month(.wide))) (2 days written).",
            "No entries in 10 of its 12 months.",
            "1 entry has a photo.",
            "Most used hashtag: #run (2 entries).",
        ])
        let current = YearDays(year: 2026, days: ["2026-12-01"])
        #expect(JournalIntelligence.yearFacts(current, entries: 1, today: today).first == "1 entry in 2026 so far, on 1% of its days.")
    }

    /// Each year's overview is kept beside the others, not over them.
    @Test func overviewsAreKeptByYear() {
        var data = StatsOverviewStore.adding(.init(key: "a", text: "All."), for: "all", to: Data())
        data = StatsOverviewStore.adding(.init(key: "b", text: "Then."), for: "2024", to: data)
        #expect(StatsOverviewStore.read(data) == ["all": .init(key: "a", text: "All."), "2024": .init(key: "b", text: "Then.")])
    }

    /// The overview isn't given a name, so one in its reply was made up.
    @Test func anOverviewWithANameIsCaught() {
        let facts = "Writing since November 2023. 18 entries in all, 15 of them in 2026. Writes most often on Mondays. Busiest month of the last 12: October (6 entries)."
        #expect(!JournalIntelligence.overviewUsesAName("You've written 18 entries since November 2023. Mondays are your day, and October was your busiest month.", facts: facts))
        #expect(JournalIntelligence.overviewUsesAName("Sam, you've written 18 entries since November 2023.", facts: facts))
        #expect(JournalIntelligence.overviewUsesAName("Great work, Alex! You write most often on Mondays.", facts: facts))
        #expect(JournalIntelligence.overviewUsesAName("Hi Jordan. You've written 18 entries.", facts: facts))
    }
}

@MainActor
struct WebLinksTests {
    /// dabble.me pages open in the app; other sites, and the link to subscribe, go to the browser.
    @Test func onlyOurPagesOpenInTheApp() {
        #expect(WebLinks.opensInApp(URL(string: "https://dabble.me/support")!))
        #expect(WebLinks.opensInApp(URL(string: "https://dabble.me/security")!))
        #expect(!WebLinks.opensInApp(URL(string: "https://dabble.me/subscribe")!))
        #expect(!WebLinks.opensInApp(URL(string: "https://dabble.me/billing/pay?token=x")!))
        #expect(!WebLinks.opensInApp(URL(string: "https://open.spotify.com/track/1")!))
        #expect(!WebLinks.opensInApp(URL(string: "mailto:hello@dabble.me")!))
    }
}

struct WidgetContentTests {
    @Test func twoChoicesAndASwitch() {
        #expect(WidgetContent(source: .prompt, showsPreviews: false) == .prompt)
        #expect(WidgetContent(source: .prompt, showsPreviews: true) == .promptEntry)
        #expect(WidgetContent(source: .rewind, showsPreviews: false) == .memoryCount)
        #expect(WidgetContent(source: .rewind, showsPreviews: true) == .memoryEntry)
        for content in WidgetContent.allCases {
            #expect(WidgetContent(source: content.source, showsPreviews: content.showsPreviews) == content)
        }
        // The values saved by earlier builds still read.
        #expect(WidgetContent(rawValue: "memoryCount") == .memoryCount && WidgetContent(rawValue: "memoryEntry") == .memoryEntry)
    }

    /// The medium widget's right side opens Today, scrolled to what it shows.
    @Test func rightSideLinksToWhatItShows() {
        func entry(memories: Int? = nil, note: String? = nil, title: String? = nil, text: String? = nil, id: Int? = nil) -> WidgetEntry {
            WidgetEntry(date: .now, signedIn: true, wroteToday: false, yearCount: 3, memories: memories, prompt: "Hi",
                        memoryNote: note, entryTitle: title, entryText: text, entryID: id)
        }
        // An entry looked back on: Today, at that entry (a photo alone, without words, too).
        #expect(entry(memories: 2, title: "1 year ago · 2025", text: "Snow.", id: 7).detailURL.absoluteString == "me.dabble.app:/today/entry/7")
        #expect(entry(title: "31 days ago", text: "", id: 9).detailURL.absoluteString == "me.dabble.app:/today/entry/9")
        // Today's own entry: Today, where it's at the top.
        #expect(entry(title: WidgetEntry.todayTitle, text: "Rain.", id: 8).detailURL == WidgetSnapshot.todayURL)
        // A count or a note, without the entry: the look back.
        #expect(entry(memories: 2).detailURL == WidgetSnapshot.todayLookBackURL)
        #expect(entry(note: "You have a memory from 36 days ago.").detailURL == WidgetSnapshot.todayLookBackURL)
        // A prompt: Today.
        #expect(entry().detailURL == WidgetSnapshot.todayURL)
    }

    /// And the app reads those links back (not an older widget's).
    @Test func readsTheWidgetsLinks() throws {
        #expect(TodayFocus(WidgetSnapshot.todayEntryURL(7)) == .entry(7))
        #expect(TodayFocus(WidgetSnapshot.todayLookBackURL) == .lookBack)
        #expect(TodayFocus(WidgetSnapshot.todayURL) == .top)
        for old in ["me.dabble.app:/entry/7", "me.dabble.app:/today/edit", "me.dabble.app:/write", "me.dabble.app:/today/entry/x"] {
            #expect(TodayFocus(try #require(URL(string: old))) == nil)
        }
    }
}

@MainActor
struct ReflectionChatSummaryTests {
    /// A companion's turn is kept as the question it ends on: that's what was answered next.
    @Test func companionTurnsComeDownToTheirQuestion() {
        #expect(JournalIntelligence.closingQuestion(in: "That walk sounds lovely. It stayed with you. **What made it stick?**") == "What made it stick?")
        #expect(JournalIntelligence.closingQuestion(in: "Was it the light? Or the quiet?\nWhich would you go back for?") == "Which would you go back for?")
        #expect(JournalIntelligence.closingQuestion(in: "That sounds like a good day.") == nil)
    }

    /// The model's reply is read as a question and an answer, whatever it gets wrong about the form.
    @Test func readsTheQuestionAndTheAnswer() {
        typealias Summary = JournalIntelligence.ChatSummary
        let asked = "What made it stick?"
        #expect(JournalIntelligence.parseChatSummary("QUESTION: What made the sunrise stay with me?\nANSWER: The light on the water, and that nobody else was up.", askedFirst: asked)
                == Summary(question: "What made the sunrise stay with me?", answer: "The light on the water, and that nobody else was up."))
        #expect(JournalIntelligence.parseChatSummary("**Question:** \"Why the sunrise?\"\n**Answer:** It was quiet.", askedFirst: asked)
                == Summary(question: "Why the sunrise?", answer: "It was quiet."))
        // No question written, or no labels at all: the reflection's own question stands in.
        #expect(JournalIntelligence.parseChatSummary("ANSWER: It was quiet.", askedFirst: asked) == Summary(question: asked, answer: "It was quiet."))
        #expect(JournalIntelligence.parseChatSummary("It was quiet.", askedFirst: asked) == Summary(question: asked, answer: "It was quiet."))
        #expect(JournalIntelligence.parseChatSummary("QUESTION: Why?\nANSWER:", askedFirst: asked) == nil)
    }

    /// The sum-up is the questions that were answered, each with its answer: one asked after the
    /// writer's last answer isn't in it, and replies sent one after another are one answer.
    @Test func onlyAnsweredQuestionsAreSummedUp() {
        let conversation = [ReflectionChat.Message(fromWriter: false, text: "A kind paragraph. **What made it stick?**"),
                            ReflectionChat.Message(fromWriter: true, text: "The sunrise."),
                            ReflectionChat.Message(fromWriter: true, text: "And the quiet."),
                            ReflectionChat.Message(fromWriter: false, text: "Lovely. **Who would you take back there?**"),
                            ReflectionChat.Message(fromWriter: true, text: "Sam."),
                            ReflectionChat.Message(fromWriter: false, text: "**What would you show Sam first?**")]
        let exchanges = JournalIntelligence.exchanges(in: conversation)
        #expect(exchanges.map(\.question) == ["What made it stick?", "Who would you take back there?"])
        #expect(exchanges.map(\.answer) == ["The sunrise.\nAnd the quiet.", "Sam."])
    }

    /// The sum-up goes under the entry: a sentence the entry already has doesn't go in again.
    @Test func whatTheEntryAlreadySaysIsNotRepeated() {
        let entry = "We hiked the Mist Trail before sunrise. Sam sang the whole way down."
        let answer = "We hiked the Mist Trail before sunrise. What stayed with me was how quiet it was at the top."
        #expect(JournalIntelligence.removingSentences(of: answer, alreadyIn: entry) == "What stayed with me was how quiet it was at the top.")
        // (Whatever its capitals or punctuation; a couple of shared words isn't a repeat.)
        #expect(JournalIntelligence.removingSentences(of: "we hiked the mist trail before sunrise! It was cold.", alreadyIn: entry) == "It was cold.")
        #expect(JournalIntelligence.removingSentences(of: "It was quiet.", alreadyIn: "It was quiet. And cold.") == "It was quiet.")
        // All but word for word is a repeat too.
        #expect(JournalIntelligence.removingSentences(of: "I was really glad Katelyn attended with me. Mostly I'm tired of it dragging on.",
                                                      alreadyIn: "I was really glad that Katelyn attended with me.") == "Mostly I'm tired of it dragging on.")
        // A word of its own changes what it says: it stays.
        #expect(JournalIntelligence.removingSentences(of: "I was not glad Katelyn came with me.", alreadyIn: "I was glad Katelyn came with me.") == "I was not glad Katelyn came with me.")
    }

}

struct NewEntryControlRequestTests {
    /// The control's word to the app is heard once, and only for a minute.
    @Test func isTakenOnceAndExpires() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        NewEntryControlRequest.record(at: now)
        #expect(NewEntryControlRequest.take(at: now.addingTimeInterval(2)))
        #expect(!NewEntryControlRequest.take(at: now.addingTimeInterval(3)))
        NewEntryControlRequest.record(at: now)
        #expect(!NewEntryControlRequest.take(at: now.addingTimeInterval(NewEntryControlRequest.lifetime + 1)))
        #expect(!NewEntryControlRequest.take(at: now.addingTimeInterval(4)), "An expired one is gone too")
    }
}

struct EntryAgoTests {
    /// An open entry's title: days up to 60, then years and months in full, without days.
    @Test func agoIsDaysThenYearsAndMonths() throws {
        let today = try #require(JournalDay("2026-11-15"))
        func ago(_ iso: String) throws -> String { try #require(JournalDay(iso)).ago(from: today) }
        #expect(try ago("2026-11-15") == "Today")
        #expect(try ago("2026-11-14") == "Yesterday")
        #expect(try ago("2026-10-31") == "15 days ago")
        #expect(try ago("2026-09-16") == "60 days ago")
        #expect(try ago("2026-09-15") == "2 months ago")
        #expect(try ago("2026-08-25") == "3 months ago") // 2 months and 21 days: nearer three
        #expect(try ago("2025-11-15") == "1 year ago")
        #expect(try ago("2025-11-03") == "1 year ago")
        #expect(try ago("2021-09-12") == "5 years, 2 months ago")
        #expect(try ago("2021-11-25") == "5 years ago") // 4 years, 11 months and 21 days
    }

    /// A long span keeps its months (a photo's band once read "14 years ago" for this).
    @Test func aLongSpanKeepsItsMonths() throws {
        let today = try #require(JournalDay("2026-11-15"))
        let day = try #require(JournalDay("2012-08-10"))
        #expect(day.ago(from: today) == "14 years, 3 months ago")
    }

    /// Counted in days back: days through 60, then months and years, never weeks.
    @Test func sixtyDaysIsTheLastCountedInDays() throws {
        let today = try #require(JournalDay("2026-11-09"))
        func ago(_ days: Int) throws -> String {
            let date = try #require(Calendar(identifier: .gregorian).date(byAdding: .day, value: -days, to: today.localDate))
            return JournalDay(localDate: date).ago(from: today)
        }
        #expect(try ago(36) == "36 days ago")
        #expect(try ago(60) == "60 days ago")
        #expect(try ago(61) == "2 months ago")
        #expect(try ago(97) == "3 months ago") // 3 months and 5 days
        #expect(try ago(365) == "1 year ago")
        #expect(try ago(430) == "1 year, 2 months ago")
        #expect(try ago(1096) == "3 years ago")
    }
}

struct DatedTagAgeTests {
    /// A dated tag's age, as its pill shows it: units abbreviated, two at most, from either wording the server has used.
    @MainActor @Test func agesAreAbbreviatedOnThePill() {
        #expect(HashtagPill.shortAge("7 years, 11 months") == "7\u{2009}yrs, 11\u{2009}mos")
        #expect(HashtagPill.shortAge("1 year and 5 months since entry") == "1\u{2009}yr, 5\u{2009}mos")
        #expect(HashtagPill.shortAge("9 years, 2 days") == "9\u{2009}yrs, 2\u{2009}days")
        #expect(HashtagPill.shortAge("3 weeks, 1 day") == "3\u{2009}wks, 1\u{2009}day")
        #expect(HashtagPill.shortAge("1 month") == "1\u{2009}mo")
        // A tag dated after the entry.
        #expect(HashtagPill.shortAge("3 months and 2 days from entry") == "in 3\u{2009}mos, 2\u{2009}days")
        #expect(HashtagPill.shortAge("today") == "Today")
        // The day before the entry (server sends "1 day since entry", never "Yesterday").
        #expect(HashtagPill.shortAge("1 day since entry") == "1\u{2009}day")
    }
}

struct MorningRuleTests {
    /// "New Entry" before 10 AM is yesterday's if unwritten: by the journal's clock, not the phone's.
    @MainActor @Test func morningIsJudgedInTheJournalsTimeZone() throws {
        let denver = try #require(TimeZone(identifier: "America/Denver"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        // 9:30 AM in Denver (16:30 UTC) is 1:30 AM the next day in Tokyo; 10:00 is still morning, 10:01 isn't.
        let nineThirty = try #require(ISO8601DateFormatter().date(from: "2026-11-14T16:30:00Z"))
        #expect(AppModel.isMorning(at: nineThirty, in: denver))
        #expect(AppModel.isMorning(at: nineThirty.addingTimeInterval(30 * 60), in: denver))
        #expect(!AppModel.isMorning(at: nineThirty.addingTimeInterval(31 * 60), in: denver))
        // The same moments in a journal kept on Tokyo time: 1:30 AM, then 3 PM.
        #expect(AppModel.isMorning(at: nineThirty, in: tokyo))
        #expect(!AppModel.isMorning(at: nineThirty.addingTimeInterval(-11 * 3600), in: tokyo))
    }
}

struct AppLinkTests {
    /// The dabble.me pages the app opens itself; anything else is left to the browser.
    @Test func readsTheLinksTheAppOpens() throws {
        func link(_ address: String) throws -> AppLink? { AppLink(try #require(URL(string: address))) }
        #expect(try link("https://dabble.me/entries/") == .journal)
        #expect(try link("https://dabble.me/entries") == .journal)
        #expect(try link("https://dabble.me/today") == .today)
        #expect(try link("https://dabble.me/entries/new") == .newEntry)
        #expect(try link("https://dabble.me/write") == .newEntry)
        #expect(try link("https://dabble.me/entries/2026/11/13") == .day(try #require(JournalDay("2026-11-13"))))
        #expect(try link("https://dabble.me/entries/2026/4/2?ref=email") == .day(try #require(JournalDay("2026-04-02"))))
        #expect(try link("https://dabble.me/search") == .search(nil))
        #expect(try link("https://dabble.me/search/") == .search(nil))
        #expect(try link("https://dabble.me/search?search%5Bterm%5D=hiking%20OR%20camping") == .search("hiking OR camping"))
        #expect(try link("https://dabble.me/search?search[term]=") == .search(nil))
        // As the web's search form writes it: "+" for a space, "%2B" for a plus.
        #expect(try link("https://dabble.me/search?search%5Bterm%5D=hiking+OR+camping") == .search("hiking OR camping"))
        #expect(try link("https://dabble.me/search?search%5Bterm%5D=C%2B%2B+notes") == .search("C++ notes"))
        #expect(try link("https://dabble.me/rewind") == .rewind(nil))
        #expect(try link("https://dabble.me/rewind/") == .rewind(nil))
        #expect(try link("https://dabble.me/rewind/2026") == .rewind(2026))
        #expect(try link("https://dabble.me/rewind/2019?ref=email") == .rewind(2019))
        #expect(try link("https://dabble.me/rewind/99999") == nil)
        #expect(try link("https://dabble.me/rewind/last") == nil)
        #expect(try link("https://dabble.me/rewind/2026/share") == nil)
        #expect(try link("https://dabble.me/entries/2026") == nil)
        #expect(try link("https://dabble.me/entries/export") == nil)
        #expect(try link("https://dabble.me/settings") == nil)
        #expect(try link("https://example.com/today") == nil)
        #expect(try link("https://dabble.me/entries/2026/13/40") == nil)
    }

    /// /rewind without a year opens the web's choice: this year in December, else the last full one.
    @Test func rewindLinkWithoutAYear() throws {
        #expect(RewindSeason.linkYear(on: try #require(JournalDay("2026-12-01"))) == 2026)
        #expect(RewindSeason.linkYear(on: try #require(JournalDay("2027-01-05"))) == 2026)
        #expect(RewindSeason.linkYear(on: try #require(JournalDay("2026-11-30"))) == 2025)
    }
}

struct NewHashtagSuggestionTests {
    /// A writer with no hashtags yet: the people named first, then topics, five at most, none
    /// twice and none that's in the entry already.
    @MainActor @Test func namesComeFirstThenTopics() {
        #expect(JournalIntelligence.newSuggestions(people: ["Maya", "Sam"], topics: ["climbing", "kids", "maya", "school", "gym"], already: ["kids"])
                == ["Maya", "Sam", "climbing", "school", "gym"])
        // A crowd leaves room for a couple of topics.
        #expect(JournalIntelligence.newSuggestions(people: ["Ann", "Bo", "Cy", "Di", "Ed", "Flo"], topics: ["party", "birthday", "cake"], already: [])
                == ["Ann", "Bo", "Cy", "party", "birthday"])
        #expect(JournalIntelligence.newSuggestions(people: [], topics: ["a", "b", "c", "d", "e", "f"], already: []) == ["a", "b", "c", "d", "e"])
    }
}

struct WritingQuestionTests {
    /// The composer's placeholder: today, yesterday, or the day by name (its year when not this one).
    @Test func asksAboutTheDayBeingWritten() throws {
        let today = try #require(JournalDay("2026-11-14"))
        func question(_ iso: String) throws -> String { try #require(JournalDay(iso)).writingQuestion(today: today) }
        #expect(try question("2026-11-14") == "How has today been?")
        #expect(try question("2026-11-13") == "How was yesterday?")
        #expect(try question("2026-11-03") == "How was Tuesday, November 3?")
        #expect(try question("2025-11-03") == "How was Monday, November 3, 2025?")
    }
}

struct ShareCardTests {
    @MainActor
    @Test func cardAddsABandAboveThePhotoAtItsWidth() {
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return format
        }()).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        }
        let card = ShareCard.render(photo, label: "3 years ago")
        if let dir = ProcessInfo.processInfo.environment["DABBLE_DEBUG_DIR"] {
            try? card.pngData()?.write(to: URL(fileURLWithPath: "\(dir)/share-card.png"))
        }
        #expect(abs(card.size.width * card.scale - 800) < 1)
        #expect(abs(card.size.height * card.scale - (600 + 88)) < 1) // an 11% band
    }
}

struct DecodingTests {
    @Test func decodesEntryDetail() throws {
        let json = """
        {"entry":{"id":7,"date":"2026-01-02","excerpt":"Hi","image_url":null,"image_processing":false,
        "hashtags":["coffee"],"updated_at":"2026-01-02T10:00:00Z","body_text":"Hi **there**",
        "document":[{"type":"paragraph","runs":[{"text":"Hi "},{"text":"there","bold":true}]},{"type":"rule"}],"songs":[{"title":"Song","artists":["A","B"],"spotify_url":"https://open.spotify.com/track/1"}],
        "web_url":"https://dabble.me/entries/2026/1/2"},"merged":true}
        """
        let envelope = try APIClient.decoder.decode(EntryEnvelope.self, from: Data(json.utf8))
        #expect(envelope.merged == true)
        #expect(envelope.entry.document == [.paragraph(DocumentRun("Hi "), DocumentRun("there", bold: true)), DocumentBlock(type: .rule)])
        #expect(envelope.entry.songs.first?.label == "A, B – Song")
        #expect(envelope.entry.summary.hashtags == ["coffee"])
    }

    /// An opened entry replaces its timeline row's data: songs and dated tags carry over, and the
    /// whole text means nothing's left to load (PR #208 review).
    @Test func summaryKeepsSongsAndDatedTags() throws {
        let json = """
        {"entry":{"id":8,"date":"2026-01-03","excerpt":"Hi","image_url":null,"image_processing":false,
        "hashtags":["Biscuit"],"updated_at":"2026-01-03T10:00:00Z","body_text":"Hi #Biscuit","document":null,
        "songs":[{"title":"Song","artists":["A"],"spotify_url":"https://open.spotify.com/track/1"}],
        "dated_hashtags":[{"tag":"Biscuit","date":"2023-06-08","age":"2 years and 6 months since entry"}],
        "preview_truncated":true,"web_url":"https://dabble.me/entries/2026/1/3"}}
        """
        let summary = try APIClient.decoder.decode(EntryEnvelope.self, from: Data(json.utf8)).entry.summary
        #expect(summary.songs?.first?.title == "Song")
        #expect(summary.datedHashtags?.first?.tag == "Biscuit")
        #expect(summary.previewTruncated == false)
    }

    @Test func decodesMe() throws {
        let json = """
        {"id":1,"email":"a@b.c","first_name":null,"plan":"free","is_pro":false,"timezone":"Mountain Time (US & Canada)",
        "today":"2026-11-07","entry_count":3,"can_write":true,"can_add_photos":false,"can_edit":false,"can_search":false,
        "settings_url":"https://dabble.me/settings","security_url":"https://dabble.me/security",
        "ai_connectors":{"claude_url":"https://claude.ai/x","chatgpt_url":"https://chatgpt.com/x","guide_url":"https://dabble.me/mcp-server",
        "requires_pro":true,"requires_security_setup":false}}
        """
        let me = try APIClient.decoder.decode(Me.self, from: Data(json.utf8))
        #expect(me.canWrite == true)
        #expect(me.canAddPhotos == false)
        #expect(me.today == "2026-11-07")
        #expect(me.aiConnectors?.requiresPro == true)
        // An older server: no in-app purchase, so nothing is offered.
        #expect(me.appleAccountToken == nil)
        #expect(me.isProThroughApple == false)
        #expect(me.failedPayment == nil)
    }

    @Test func decodesAFailedPayment() throws {
        let json = """
        {"id":1,"email":"a@b.c","first_name":null,"plan":"PRO Yearly PayHere","is_pro":true,"timezone":null,
        "today":"2026-12-23","entry_count":3,"can_write":true,"can_add_photos":true,"can_edit":true,"can_search":true,
        "settings_url":"https://dabble.me/settings","security_url":"https://dabble.me/security",
        "failed_payment":{"notice":"Your PRO payment didn't go through.","url":"https://dabble.me/billing/pay?token=x"}}
        """
        let me = try APIClient.decoder.decode(Me.self, from: Data(json.utf8))
        #expect(me.failedPayment?.notice == "Your PRO payment didn't go through.")
        #expect(me.failedPayment?.url.path == "/billing/pay")
    }

    /// App Review allows a link to pay on the web only on the US App Store.
    @Test @MainActor func linksToPayOnlyOnTheUSAppStore() {
        #expect(FailedPaymentBanner.showsLink(storefront: "USA"))
        #expect(!FailedPaymentBanner.showsLink(storefront: "GBR"))
        #expect(!FailedPaymentBanner.showsLink(storefront: nil))
    }

    /// Settings → Name sends only the names it changed (PATCH /api/v1/me), and an emptied one as "".
    @Test func encodesNameUpdate() throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let first = try JSONSerialization.jsonObject(with: encoder.encode(NameUpdate(firstName: "Sam"))) as? [String: String]
        #expect(first == ["first_name": "Sam"])
        let cleared = try JSONSerialization.jsonObject(with: encoder.encode(NameUpdate(lastName: ""))) as? [String: String]
        #expect(cleared == ["last_name": ""])

        let json = """
        {"id":1,"email":"a@b.c","first_name":"Sam","last_name":"Rivera","name":"Sam Rivera","plan":"free","is_pro":false,
        "timezone":null,"today":"2026-11-07","entry_count":3,"can_write":true,"can_add_photos":false,"can_edit":false,
        "can_search":false,"settings_url":"https://dabble.me/settings","security_url":"https://dabble.me/security","ai_connectors":null}
        """
        #expect(try APIClient.decoder.decode(Me.self, from: Data(json.utf8)).lastName == "Rivera")
    }

    /// What build 116's server adds for in-app purchase (Api::V1::AppleSubscriptionsController.status_json).
    @Test func decodesMeWithAppleSubscription() throws {
        let json = """
        {"id":1,"email":"a@b.c","first_name":null,"plan":"pro","is_pro":true,"timezone":null,
        "today":"2026-11-07","entry_count":3,"can_write":true,"can_add_photos":true,"can_edit":true,"can_search":true,
        "settings_url":"https://dabble.me/settings","security_url":"https://dabble.me/security","ai_connectors":null,
        "apple_account_token":"6f1c0c5e-3d5b-4b7a-9a43-2f0d1c3e9b11","pro_source":"apple",
        "apple_subscription":{"product_id":"me.dabble.ios.pro.yearly","expires_at":"2027-11-07T20:00:00Z",
        "will_renew":true,"in_grace_period":false,"sandbox":true}}
        """
        let me = try APIClient.decoder.decode(Me.self, from: Data(json.utf8))
        #expect(UUID(uuidString: try #require(me.appleAccountToken)) != nil)
        #expect(me.isProThroughApple)
        #expect(!me.isProThroughWeb)
        #expect(me.appleSubscription?.productId == SubscriptionStore.yearlyID)
        #expect(me.appleSubscription?.willRenew == true)
        #expect(me.sellsInApp) // No can_buy_in_app (build 114's first servers): selling is on.

        let closing = json.replacingOccurrences(of: #""pro_source":"apple","#, with: #""pro_source":"apple","can_buy_in_app":false,"#)
        #expect(try !APIClient.decoder.decode(Me.self, from: Data(closing.utf8)).sellsInApp)
    }

    /// Settings → Plan for an account that pays on dabble.me (Api::V1::PlansController).
    @Test func decodesPlanWithWebRenewal() throws {
        let json = """
        {"plan":"pro","is_pro":true,"pro_source":"web","apple_subscription":null,
        "web_subscription":{"provider":"Stripe","expires_at":"2026-12-21T18:00:00Z","will_renew":false}}
        """
        let plan = try APIClient.decoder.decode(PlanDetails.self, from: Data(json.utf8))
        #expect(plan.webSubscription?.expiresAt == "2026-12-21T18:00:00Z")
        #expect(plan.webSubscription?.willRenew == false)
        let none = try APIClient.decoder.decode(PlanDetails.self, from: Data(#"{"plan":"free","web_subscription":null}"#.utf8))
        #expect(none.webSubscription == nil)
    }

    /// The server only accepts these (AppStore::PRODUCT_IDS); App Store Connect must use them too.
    @Test func sellsTheProductsTheServerAccepts() {
        #expect(SubscriptionStore.productIDs == ["me.dabble.ios.pro.monthly", "me.dabble.ios.pro.yearly", "me.dabble.ios.pro.lifetime"])
    }

    /// A Lifetime account that still has an App Store subscription renewing (status_json).
    @Test func decodesLifetimeWithSubscriptionToCancel() throws {
        let json = """
        {"id":1,"email":"a@b.c","first_name":null,"plan":"pro","is_pro":true,"timezone":null,
        "today":"2026-12-15","entry_count":3,"can_write":true,"can_add_photos":true,"can_edit":true,"can_search":true,
        "settings_url":"https://dabble.me/settings","security_url":"https://dabble.me/security","ai_connectors":null,
        "apple_account_token":"6f1c0c5e-3d5b-4b7a-9a43-2f0d1c3e9b11","lifetime":true,"pro_source":"apple",
        "apple_subscription":{"product_id":"me.dabble.ios.pro.lifetime","expires_at":null,
        "will_renew":false,"in_grace_period":false,"sandbox":true},
        "apple_subscription_to_cancel":{"product_id":"me.dabble.ios.pro.monthly","expires_at":"2027-01-07T20:00:00Z"}}
        """
        let me = try APIClient.decoder.decode(Me.self, from: Data(json.utf8))
        #expect(me.isLifetime)
        #expect(me.appleSubscription?.productId == SubscriptionStore.lifetimeID)
        #expect(me.appleSubscriptionToCancel?.productId == SubscriptionStore.monthlyID)
        #expect(SubscribeOptions.renewalTerms(hasFreeTrial: false, hasLifetime: true).contains("never renews"))
        #expect(!SubscribeOptions.renewalTerms(hasFreeTrial: false).contains("Lifetime"))
    }
}

struct PhotoPreparerTests {
    @Test func downscalesAndDropsLocation() throws {
        // A 3000x2000 JPEG with GPS metadata, as an iPhone photo would have.
        let context = try #require(CGContext(data: nil, width: 3000, height: 2000, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.4, green: 0.5, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
        let image = try #require(context.makeImage())
        let original = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(original, UTType.jpeg.identifier as CFString, 1, nil))
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 39.74, kCGImagePropertyGPSLatitudeRef: "N",
                                    kCGImagePropertyGPSLongitude: 104.99, kCGImagePropertyGPSLongitudeRef: "W"]
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        #expect(Self.properties(of: original as Data)[kCGImagePropertyGPSDictionary] != nil)

        let prepared = try PhotoPreparer.prepare(original as Data)
        let output = Self.properties(of: prepared.data)
        #expect(prepared.contentType == "image/jpeg")
        #expect(output[kCGImagePropertyGPSDictionary] == nil)
        #expect(output[kCGImagePropertyPixelWidth] as? Int == 2400)
    }

    @Test func rejectsNonImages() {
        #expect(throws: PhotoError.self) { try PhotoPreparer.prepare(Data("hello".utf8)) }
    }

    private static func properties(of data: Data) -> [CFString: Any] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return [:] }
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
    }
}

struct RichTextTests {
    @Test func aPreviewShowsADividerAsTheFullEntryDoesAndListLinesAsBullets() {
        let text = "Proud dad.\n\n* * *\n\nDoes email still work?\n- eggs\n* plates\n---\n*starred* words\n- -"
        #expect(RichText.previewLines(text)
            == "Proud dad.\n\n⸻\n\nDoes email still work?\n• eggs\n• plates\n⸻\n*starred* words\n• -")
    }

    #if canImport(UIKit)
    static var style: RichText.Style { RichText.Style(baseFont: .systemFont(ofSize: 17), textColor: .label) }
    #else
    static var style: RichText.Style { RichText.Style(baseFont: .systemFont(ofSize: 14), textColor: .labelColor) }
    #endif

    static let sample: [DocumentBlock] = [
        .paragraph(DocumentRun("Morning "), DocumentRun("run", bold: true), DocumentRun(", then "),
                   DocumentRun("coffee", italic: true, underline: true), DocumentRun("\nwith "),
                   DocumentRun("Sam", link: "https://example.com/sam")),
        DocumentBlock(type: .bullet, runs: [DocumentRun("eggs")]),
        DocumentBlock(type: .bullet, runs: [DocumentRun("toast", bold: true, italic: true)]),
        .paragraph(DocumentRun("Afterwards")),
        DocumentBlock(type: .rule),
        DocumentBlock(type: .number, runs: [DocumentRun("one")]),
        DocumentBlock(type: .number, runs: [DocumentRun("two")]),
    ]

    @Test func laysOutBlocksAsEditableText() {
        let text = RichText.attributedString(from: Self.sample, style: Self.style).string
        // One line per paragraph (Return starts the next; paragraph spacing makes the gap); a
        // line break inside a paragraph is a line separator.
        #expect(text == "Morning run, then coffee\u{2028}with Sam\n• eggs\n• toast\nAfterwards\n⸻\n1. one\n2. two")
    }

    @Test func roundTripsFormatting() {
        let text = RichText.attributedString(from: Self.sample, style: Self.style)
        #expect(RichText.blocks(from: text) == Self.sample)
    }

    @Test func readsTypedListsAndDividers() {
        let typed = NSAttributedString(string: "Shopping\n- milk\n2) bread\n---\n\n  Done  \n\n\n")
        #expect(RichText.blocks(from: typed) == [
            .paragraph(DocumentRun("Shopping")),
            DocumentBlock(type: .bullet, runs: [DocumentRun("milk")]),
            DocumentBlock(type: .number, runs: [DocumentRun("bread")]),
            DocumentBlock(type: .rule),
            .paragraph(DocumentRun("Done")),
        ])
    }

    /// Each Return is a new paragraph, spaced apart a little; blank lines don't add more.
    @Test func eachLineIsAParagraph() {
        let typed = NSMutableAttributedString(string: "First line\nSecond line\n\nThird", attributes: [.font: Self.style.baseFont])
        #expect(RichText.blocks(from: typed) == [.paragraph(DocumentRun("First line")), .paragraph(DocumentRun("Second line")),
                                                 .paragraph(DocumentRun("Third"))])
        RichText.applyListIndents(to: typed, font: Self.style.baseFont)
        let style = typed.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #expect((style?.paragraphSpacing ?? 0) > 0)
    }

    /// Items sit close together; what follows a list is a paragraph away from it, as what's before it is.
    @Test func aListEndsAParagraphAwayFromWhatFollows() {
        func spacings(_ string: String) -> [CGFloat] {
            let text = NSMutableAttributedString(string: string, attributes: [.font: Self.style.baseFont])
            RichText.applyListIndents(to: text, font: Self.style.baseFont)
            var found: [CGFloat] = []
            (string as NSString).enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byParagraphs, .substringNotRequired]) { _, _, enclosing, _ in
                found.append((text.attribute(.paragraphStyle, at: enclosing.location, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0)
            }
            return found
        }
        let size = Self.style.baseFont.pointSize
        let paragraph = RichText.paragraphSpacing(fontSize: size)
        let item = RichText.paragraphSpacing(fontSize: size, inList: true)
        #expect(item < paragraph)
        #expect(spacings("Before\n• one\n  • inside\n1. two\nAfter") == [paragraph, item, item, paragraph, paragraph])
        #expect(spacings("• one\n• two") == [item, item])
        // The new line under a list, before anything's typed on it.
        #expect(spacings("• one\n") == [paragraph])
    }

    @Test func dropsEmptyItemsAndAttachments() {
        let typed = NSAttributedString(string: "• \n\u{FFFC}\nHi\u{FFFC}")
        #expect(RichText.blocks(from: typed) == [.paragraph(DocumentRun("Hi"))])
    }

    @Test func detectsListPrefixes() {
        #expect(RichText.listPrefix(in: "• a") == RichText.ListPrefix(kind: .bullet, length: 2, number: 0))
        #expect(RichText.listPrefix(in: "12. a") == RichText.ListPrefix(kind: .number, length: 4, number: 12))
        #expect(RichText.listPrefix(in: "2026. a") == nil)
        #expect(RichText.listPrefix(in: "3.14 is pi") == nil)
    }

    @Test func encodesOnlySetFormatting() throws {
        let data = try JSONEncoder().encode(DocumentRun("hi", bold: true))
        #expect(String(decoding: data, as: UTF8.self) == #"{"bold":true,"text":"hi"}"# ||
                String(decoding: data, as: UTF8.self) == #"{"text":"hi","bold":true}"#)
    }
}

struct HashtagLinkTests {
    @Test func linksHashtagsButNotLookalikes() {
        let text = RichText.readingHashtags(in: AttributedString("Great #hike today. C# and https://x.test/#top stay plain. #2026goals too"), font: .body)
        let links = text.runs.compactMap { run in run.link.map { (String(text[run.range].characters), $0) } }
        #expect(links.map(\.0) == ["hike", "2026goals"])
        #expect(links.compactMap { RichText.hashtag(from: $0.1) } == ["hike", "2026goals"])
    }

    @Test func leavesExistingLinksAlone() {
        var text = AttributedString("#notatag")
        text.link = URL(string: "https://example.com")
        #expect(RichText.readingHashtags(in: text, font: .body).runs.first?.link == URL(string: "https://example.com"))
    }
}

/// The website's rule (spec/lib/tag_hashes_spec.rb), with the same examples.
struct ReadingHashtagTests {
    private func read(_ text: String) -> String {
        String(RichText.readingHashtags(in: AttributedString(text), font: .body).characters)
    }

    @Test func aTagInASentenceLosesItsHash() {
        #expect(read("#Silas got a typewriter. #Leo got all he wanted.") == "Silas got a typewriter. Leo got all he wanted.")
        #expect(read("Eggs with #Leo, then #Leo's nap (and #coffee).") == "Eggs with Leo, then Leo's nap (and coffee).")
        #expect(read("#Silas, #Max and #Leo ran!") == "Silas, Max and Leo ran!")
    }

    @Test(arguments: ["Long day. #work #familytrip", "Long day #work", "Long day. #work, #familytrip", "Long day. #work.",
                      "Long day. #family ❤️", "#work", "#work #family Long day."])
    func aTagTackedOnKeepsIt(line: String) {
        #expect(read(line) == line)
        #expect(read("\(line)\n\nMore words.") == "\(line)\n\nMore words.")
        #expect(read("\(line)\u{2028}More words.") == "\(line)\u{2028}More words.")
    }

    @Test func wordsThatNeedTheTagTakeItWithoutAPeriod() {
        #expect(read("Dinner with #Leo") == "Dinner with Leo")
        #expect(read("Saw #Silas and #Leo\n#family") == "Saw Silas and Leo\n#family")
        // And its pill doesn't take it from them.
        #expect(RichText.droppingTrailing(hashtags: ["Leo"], songLinks: false, from: "Dinner with #Leo") == "Dinner with #Leo")
    }

    @Test func webAddressesKeepTheirs() {
        let line = "Read https://en.wikipedia.org/wiki/Mercury_(planet)#Orbit and www.example.com/?#top before bed."
        #expect(read(line) == line)
    }

    @Test func anExcerptGuessesWhereLinesEnded() {
        #expect(RichText.readingExcerpt("Long day. #work Then #Leo ran home.") == "Long day. #work Then Leo ran home.")
        let song = "Long day. #work https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC"
        #expect(RichText.readingExcerpt(song) == song)
        #expect(RichText.readingExcerpt("#Leo built a fort. #family") == "Leo built a fort. #family")
    }
}

struct WidgetRotationTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Denver")!
        return calendar
    }

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: hour, minute: minute))!
    }

    /// Several entries share 6 AM to midnight equally; the first also has the small hours.
    @Test func entriesTakeTurnsThroughTheDay() {
        func turn(_ count: Int, _ hour: Int, _ minute: Int = 0) -> Int {
            WidgetSnapshot.rotationIndex(count: count, at: at(hour, minute), calendar: calendar)
        }
        // Four: 4.5 hours each, from 6:00, 10:30, 15:00 and 19:30.
        #expect(turn(4, 0) == 0)
        #expect(turn(4, 5, 59) == 0)
        #expect(turn(4, 10, 29) == 0)
        #expect(turn(4, 10, 30) == 1)
        #expect(turn(4, 15) == 2)
        #expect(turn(4, 19, 30) == 3)
        #expect(turn(4, 23, 59) == 3)
        // Two: nine hours each. One: always it.
        #expect(turn(2, 14, 59) == 0)
        #expect(turn(2, 15) == 1)
        #expect(turn(1, 20) == 0)
        #expect(WidgetSnapshot.rotationTimes(count: 4, on: at(8), calendar: calendar) == [at(10, 30), at(15), at(19, 30)])
        #expect(WidgetSnapshot.rotationTimes(count: 1, on: at(8), calendar: calendar).isEmpty)
    }

    /// A day shows the entry whose turn it is; with just the one, that one all day.
    @Test func aDayShowsTheEntryWhoseTurnItIs() {
        var day = WidgetSnapshot.Day(day: "2026-11-18", memories: 2, entryTitle: "1 year ago · 2025", entryText: "Snow.", entryID: 7)
        #expect(day.shown(at: at(20), calendar: calendar)?.id == 7)
        day.rotation = [.init(title: "1 year ago · 2025", text: "Snow.", id: 7), .init(title: "3 years ago · 2023", text: "Rain.", id: 9)]
        #expect(day.shown(at: at(9), calendar: calendar)?.id == 7)
        #expect(day.shown(at: at(20), calendar: calendar) == WidgetSnapshot.Shown(title: "3 years ago · 2023", text: "Rain.", id: 9))
        // No entry to show (a count alone): nothing.
        #expect(WidgetSnapshot.Day(day: "2026-11-18", memories: 2).shown(at: at(9), calendar: calendar) == nil)
    }
}

struct WidgetSnapshotTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Denver")!
        return calendar
    }

    private func date(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: 12))!
    }

    private func snapshot(day: String, wrote: Bool, count: Int?, memories: Int = 0) -> WidgetSnapshot {
        WidgetSnapshot(day: day, wroteToday: wrote, yearCount: count, memories: memories, memoriesFirstYear: nil, prompt: "Hi")
    }

    @Test func sameDayShowsTheSnapshot() {
        let state = snapshot(day: "2026-11-08", wrote: true, count: 36, memories: 2).state(on: date(8), calendar: calendar)
        #expect(state.wroteToday && state.yearCount == 36 && state.memories == 2)
    }

    @Test func aNewDayIsUnwrittenAndKeepsTheYearsCount() {
        let state = snapshot(day: "2026-11-05", wrote: true, count: 36, memories: 2).state(on: date(8), calendar: calendar)
        #expect(!state.wroteToday && state.yearCount == 36 && state.memories == nil)
    }

    @Test func aNewYearStartsTheCountAgain() {
        let newYear = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 9))!
        #expect(snapshot(day: "2026-12-31", wrote: true, count: 40).state(on: newYear, calendar: calendar).yearCount == 0)
    }

    /// The days after the snapshot's own have the look back the app left for each: the widget
    /// keeps showing Rewind without the app being opened that day. Its own day goes by its own
    /// fields until the days have been planned, and by the plan from then on.
    @Test func daysHaveTheirPlannedLookBack() {
        var saved = snapshot(day: "2026-11-08", wrote: true, count: 36, memories: 2)
        saved.upcoming = [.init(day: "2026-11-09", memories: 3), .init(day: "2026-11-10", memoryNote: "You have a memory from 36 days ago.")]
        #expect(saved.rewind(on: date(8), calendar: calendar).known == false) // its own day: the snapshot itself
        #expect(saved.rewind(on: date(9), calendar: calendar).day?.memories == 3)
        #expect(saved.rewind(on: date(10), calendar: calendar).day?.memoryNote == "You have a memory from 36 days ago.")
        #expect(saved.rewind(on: date(11), calendar: calendar).known == false)

        // Planned (the reminders' picks, today's included): the plan says, even when it's "none".
        saved.plannedThrough = "2026-11-21"
        saved.upcoming = [.init(day: "2026-11-08", memories: 1), .init(day: "2026-11-09", memories: 3)]
        #expect(saved.rewind(on: date(8), calendar: calendar).day?.memories == 1)
        #expect(saved.rewind(on: date(11), calendar: calendar).known && saved.rewind(on: date(11), calendar: calendar).day == nil)
        // Nothing to look back on: nothing planned on any day it reaches.
        saved.upcoming = nil
        #expect(saved.rewind(on: date(8), calendar: calendar).known && saved.rewind(on: date(8), calendar: calendar).day == nil)
        // Past where the plan reached (the app not opened in weeks): not known, so the widget
        // goes by what the snapshot itself says rather than by an empty plan.
        #expect(saved.rewind(on: date(22), calendar: calendar).known == false)
    }

    /// The widget's row of the last five days: each written or not, today's last, and moving on
    /// a day at midnight without the app being opened.
    @Test func theLastFiveDaysMoveOnWithTheDate() {
        var saved = snapshot(day: "2026-11-08", wrote: true, count: 36)
        #expect(saved.lastFiveDays(on: date(8), calendar: calendar) == nil) // an older build's snapshot
        saved.writtenDays = ["2026-11-03", "2026-11-05", "2026-11-06", "2026-11-08"]
        #expect(saved.lastFiveDays(on: date(8), calendar: calendar) == [false, true, true, false, true])
        // The next day, unopened: yesterday's still there, today's not written yet.
        #expect(saved.lastFiveDays(on: date(9), calendar: calendar) == [true, true, false, true, false])
        // Today's goes by what the snapshot says of today.
        saved.wroteToday = false
        #expect(saved.lastFiveDays(on: date(8), calendar: calendar)?.last == false)
    }

    /// A snapshot saved by a build that still tracked the streak has no count yet.
    @Test func olderSnapshotsStillLoad() throws {
        let old = #"{"day":"2026-11-08","wroteToday":true,"streak":4,"memories":0,"prompt":"Hi"}"#
        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(old.utf8))
        #expect(snapshot.state(on: date(8), calendar: calendar).yearCount == 0)
    }
}

@MainActor
struct JournalIntelligenceTests {
    @Test func readsHashtagsFromAReply() {
        #expect(JournalIntelligence.hashtags(in: "#hiking #Yosemite, #2026trip and C# code") == ["hiking", "Yosemite", "2026trip"])
    }
}

struct ListIndentTests {
    @Test func listItemsHangAndParagraphsDont() {
        let blocks = [DocumentBlock.paragraph(DocumentRun("Intro")), DocumentBlock(type: .bullet, runs: [DocumentRun("Item")])]
        let font = PlatformFont.systemFont(ofSize: 17)
        let text = RichText.attributedString(from: blocks, style: RichText.Style(baseFont: font, textColor: .black))
        let string = text.string as NSString
        let bullet = string.range(of: "Item").location
        let indent = (text.attribute(.paragraphStyle, at: bullet, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? 0
        let paragraph = (text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? 0
        #expect(indent > 5)
        #expect(paragraph == 0)
    }
}

struct ReflectionOfferTests {
    private func entry(_ text: String) -> EntryDetail {
        EntryDetail(id: 1, date: "2026-12-30", excerpt: text, imageUrl: nil, imageProcessing: false, hashtags: [],
                    updatedAt: "2026-12-30T10:00:00Z", bodyText: text, document: nil, songs: [],
                    webUrl: URL(string: "https://dabble.me/entries/2026/12/30")!, previousEntry: nil, nextEntry: nil)
    }

    /// Any words will do, however few, and a list's menu agrees with the entry's Actions.
    @Test func anyWordsCanBeReflectedOn() {
        for text in ["Today’s entry!", "Tired", "One two three four five six"] {
            #expect(entry(text).canBeReflectedOn)
            #expect(entry(text).summary.canBeReflectedOn)
        }
        for text in ["", " \n "] {
            #expect(!entry(text).canBeReflectedOn)
            #expect(!entry(text).summary.canBeReflectedOn)
        }
    }

    @Test func aBriefEntrysQuestionIsNeverAboutSomeoneElse() {
        #expect(JournalIntelligence.briefQuestion("**What did Jack say that made it hard to talk?**") == "**What else do you want to say about it?**")
        for reply in ["**What happened during tacos with Sam?**",
                      "This feels heavy. Please reach out to someone you trust right away. **Who can you talk to now?**"] {
            #expect(JournalIntelligence.briefQuestion(reply) == reply)
        }
    }

    @Test func fiveWordsOrFewerAreBrief() {
        #expect(JournalIntelligence.isBrief("Pancakes with Leo this morning"))
        #expect(!JournalIntelligence.isBrief("Pancakes with Leo and Sam this morning"))
    }
}

/// Reflects on a real entry with the on-device model (simulator or device with Apple Intelligence).
/// Opt-in: TEST_RUNNER_DABBLE_REFLECT_FILE points at a text file outside the repo, so personal
/// entries that trip the safety guardrails can be checked without committing them.
@Test(.enabled(if: ProcessInfo.processInfo.environment["DABBLE_REFLECT_FILE"] != nil))
func reflectsOnAHardEntry() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DABBLE_REFLECT_FILE"])
    let text = try String(contentsOfFile: path, encoding: .utf8)
    let reflection = try await JournalIntelligence.reflection(on: text, date: "Sunday, April 26, 2026", ago: "196 days ago",
                                                              today: "Sunday, November 8, 2026", firstName: "Paul", recent: [])
    print("REFLECTION: \(reflection)")
    #expect(!reflection.isEmpty)
}

struct ReflectionRetryTests {
    /// The greeting-card lines Paul saw get a second try; the writer's own words don't count.
    @Test func flowerySoundingRepliesAreCaught() {
        #expect(JournalIntelligence.soundsPurple("They're anchors in a busy week."))
        #expect(JournalIntelligence.soundsPurple("Even chaos can feel like something worth holding onto."))
        #expect(JournalIntelligence.soundsPurple("You still showed up, and that counts."))
        #expect(JournalIntelligence.soundsPurple("**What did the squirrel remind you about moving forward?**"))
        #expect(!JournalIntelligence.soundsPurple("You and Sam barely talked on the way down. **What were you thinking about?**"))
        #expect(!JournalIntelligence.soundsPurple("Sounds like the house was chaos.", entry: "The house was total chaos tonight."))
    }

    /// A good day made to sound hard gets another try; a hard entry, or the entry's own word, doesn't.
    @Test func gloomOnAGoodDayIsCaught() {
        let soup = "Rain all day. Cancelled plans, made soup, watched the drops race down the window."
        #expect(JournalIntelligence.soundsGloomy("Maybe a need to slow down when everything feels heavy.", entry: soup, entryIsHard: false))
        #expect(JournalIntelligence.soundsGloomy("The weight of how much you gave on that climb.", entry: "Seven miles with Sam.", entryIsHard: false))
        #expect(!JournalIntelligence.soundsGloomy("Soup on a rainy day sounds just right.", entry: soup, entryIsHard: false))
        #expect(!JournalIntelligence.soundsGloomy("That sounds heavy.", entry: "Heavy week at work.", entryIsHard: false))
        #expect(!JournalIntelligence.soundsGloomy("Feeling lousy after yelling sounds heavy.", entry: "I yelled at Jack.", entryIsHard: true))
        // Short words match whole: "pain" isn't in "painting".
        #expect(!JournalIntelligence.soundsGloomy("Painting the fence sounds fun.", entry: "Spent the day outside.", entryIsHard: false))
        // Which entries count as hard days: the sample fight and work entries, not soup or the café.
        #expect(!JournalIntelligence.readsHard(soup + " Cancelled plans."))
        #expect(!JournalIntelligence.readsHard("Wrote for an hour at the café. Funny how coffee tastes better when nobody needs anything from you."))
        #expect(!JournalIntelligence.readsHard("Seven miles up to the ridge with Sam. Legs were burning by the last switchback."))
        #expect(JournalIntelligence.readsHard("I yelled at Jack about his homework. Still feel lousy about it."))
        #expect(JournalIntelligence.readsHard("Work was a mess. Missed my run, ate dinner standing up."))
    }

    /// Questions about what someone else said or felt get another try (the model invents those);
    /// one about a thing ("the quiet") doesn't.
    @Test func questionsAboutOthersAreCaught() {
        #expect(JournalIntelligence.asksAboutOthers("**What did Jack say when you yelled?**"))
        #expect(JournalIntelligence.asksAboutOthers("What did Sam feel when the light hit the top?"))
        #expect(JournalIntelligence.asksAboutOthers("What did she think of it?"))
        #expect(!JournalIntelligence.asksAboutOthers("**What did the quiet feel like while you walked?**"))
        #expect(!JournalIntelligence.asksAboutOthers("**What did you want to say to Jack at bedtime?**"))
        #expect(!JournalIntelligence.asksAboutOthers("What made today the day you fixed the gate?"))
    }
}

struct NestedListTests {
    private let blocks = [
        DocumentBlock(type: .number, runs: [DocumentRun("Outer", bold: true)]),
        DocumentBlock(type: .number, runs: [DocumentRun("First in")], level: 1),
        DocumentBlock(type: .number, runs: [DocumentRun("Second in")], level: 1),
        DocumentBlock(type: .bullet, runs: [DocumentRun("Deeper")], level: 2),
        DocumentBlock(type: .number, runs: [DocumentRun("Next")]),
    ]

    /// A list inside an item counts from 1, and the outer list carries on after it.
    @Test func listsInsideListsAreSetInAndNumberedOnTheirOwn() {
        let text = RichText.segments(for: blocks).map(\.text).joined()
        #expect(text == "1. Outer\n    1. First in\n    2. Second in\n        • Deeper\n2. Next")
        #expect(RichText.listNumbers(for: blocks) == [1, 1, 2, 0, 2])
    }

    @Test func levelsRoundTripThroughTheEditorsText() {
        let style = RichText.Style(baseFont: .systemFont(ofSize: 17), textColor: .black)
        #expect(RichText.blocks(from: RichText.attributedString(from: blocks, style: style)) == blocks)
    }

    @Test func levelsDecodeAndEncode() throws {
        let json = #"[{"type":"bullet","runs":[{"text":"a"}]},{"type":"bullet","runs":[{"text":"b"}],"level":1}]"#
        let decoded = try JSONDecoder().decode([DocumentBlock].self, from: Data(json.utf8))
        #expect(decoded.map(\.depth) == [0, 1])
        let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        #expect(encoded.contains(#""level":1"#) && encoded.components(separatedBy: "level").count == 2)
    }

    @Test func spacesBeforeAMarkerSetItsLevel() {
        #expect(RichText.listPrefix(in: "- a")?.level == 0)
        #expect(RichText.listPrefix(in: "    - a")?.level == 1)
        #expect(RichText.listPrefix(in: "   2. a")?.level == 1)
        #expect(RichText.listPrefix(in: "\t\t• a")?.level == 2)
        #expect(RichText.listPrefix(in: "    - a")?.length == 6)
        #expect(RichText.listPrefix(in: "    plain") == nil)
    }
}

struct TrailingHashtagTests {
    @Test func datedTagsAtTheEndAreDropped() {
        #expect(RichText.droppingTrailing(hashtags: ["Leo"], songLinks: false, from: "Park day. #leo") == "Park day.")
        #expect(RichText.droppingTrailing(hashtags: ["Leo", "Mila"], songLinks: false, from: "Park day.\n\n#Leo #Mila\n") == "Park day.")
        #expect(RichText.droppingTrailing(hashtags: ["Leo"], songLinks: false, from: "Park day. #Leo #park") == "Park day. #park")
    }

    @Test func otherTagsAndTagsInTheTextStay() {
        #expect(RichText.droppingTrailing(hashtags: ["Leo"], songLinks: false, from: "#Leo loved the park.") == "#Leo loved the park.")
        #expect(RichText.droppingTrailing(hashtags: ["Leo"], songLinks: false, from: "Park day. #park") == "Park day. #park")
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: false, from: "Park day. #Leo") == "Park day. #Leo")
        #expect(RichText.droppingTrailing(hashtags: ["Leo"], songLinks: false, from: "#Leo") == "#Leo", "Nothing else to show")
    }

    @Test func theLastBlocksTagsAreDropped() {
        let entry = [DocumentBlock.paragraph(DocumentRun("Park "), DocumentRun("day", bold: true), DocumentRun(". #Leo #park"))]
        #expect(RichText.droppingTrailing(hashtags: ["leo"], songLinks: false, from: entry)
            == [DocumentBlock.paragraph(DocumentRun("Park "), DocumentRun("day", bold: true), DocumentRun(". "), DocumentRun("#park"))])
        let tagsLast = [DocumentBlock.paragraph(DocumentRun("Park day.")), DocumentBlock.paragraph(DocumentRun("#Leo"))]
        #expect(RichText.droppingTrailing(hashtags: ["Leo"], songLinks: false, from: tagsLast) == [DocumentBlock.paragraph(DocumentRun("Park day."))])
        #expect(RichText.droppingTrailing(hashtags: ["Leo"], songLinks: false, from: [tagsLast[1]]) == [tagsLast[1]])
    }
}

struct TrailingSongLinkTests {
    private let link = "https://open.spotify.com/track/5vUNRJsvEOUsz4sbKkJpFr"

    @Test func aSongLinkAtTheEndIsDropped() {
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: true, from: "Love it.\n\n\(link)") == "Love it.")
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: true, from: "Love it. [\(link)](\(link)?si=abc)") == "Love it.")
        #expect(RichText.droppingTrailing(hashtags: ["Leo"], songLinks: true, from: "Love it. \(link) #Leo") == "Love it.")
        #expect(RichText.droppingTrailing(hashtags: ["Leo"], songLinks: true, from: "Love it. #Leo \(link)") == "Love it.")
    }

    @Test func linksElsewhereAndOtherLinksStay() {
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: true, from: "\(link) is the one.") == "\(link) is the one.")
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: true, from: "Read https://dabble.me") == "Read https://dabble.me")
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: false, from: "Love it. \(link)") == "Love it. \(link)")
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: true, from: link) == link, "Nothing else to show")
    }

    @Test func theLastBlocksSongLinkIsDropped() {
        let text = DocumentBlock.paragraph(DocumentRun("Love it."))
        let own = DocumentBlock.paragraph(DocumentRun(link, link: link))
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: true, from: [text, own]) == [text])
        let inline = DocumentBlock.paragraph(DocumentRun("Love it. "), DocumentRun("this song", link: link), DocumentRun(" #Leo"))
        #expect(RichText.droppingTrailing(hashtags: ["leo"], songLinks: true, from: [inline]) == [text])
        let bare = DocumentBlock.paragraph(DocumentRun("Love it. \(link)"))
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: true, from: [bare]) == [text])
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: true, from: [own]) == [own])
    }

    @Test func aMomentsSongLinesGoWithTheirMarks() {
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: true, from: "Love it.\n\n🎶 [A – B](\(link))\n\n🎵 [C – D](\(link))") == "Love it.")
        let text = DocumentBlock.paragraph(DocumentRun("Love it."))
        let songs = (1...8).map { DocumentBlock.paragraph(DocumentRun($0.isMultiple(of: 2) ? "🎵 " : "🎶 "), DocumentRun("Artist – Song \($0)", link: link)) }
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: true, from: [text] + songs) == [text])
        // A mark that isn't a song's stays.
        let place = DocumentBlock.paragraph(DocumentRun("📍 "), DocumentRun("Erie", link: "https://maps.apple.com/place?place-id=I1"))
        #expect(RichText.droppingTrailing(hashtags: [], songLinks: true, from: [text, place]) == [text, place])
    }
}

@MainActor
struct EditorPasteTests {
    /// Only one web address, alone, links the selection it's pasted over.
    @Test func aPastedAddressIsOneWebAddressAndNothingElse() {
        #expect(EditorTextView.address(from: " https://example.com/a?b=1\n")?.absoluteString == "https://example.com/a?b=1")
        #expect(EditorTextView.address(from: "see https://example.com") == nil)
        #expect(EditorTextView.address(from: "example.com") == nil)
        #expect(EditorTextView.address(from: "mailto:a@example.com") == nil)
        #expect(EditorTextView.address(from: nil) == nil)
    }
}

struct ThumbnailTests {
    /// A photo's address is asked for at the size it's shown, whatever options it came with;
    /// one that isn't through the resizer is left as it is.
    @Test func thumbnailsAskForASmallerCopy() {
        let full = "https://dabble.me/cdn-cgi/image/quality=100/https://cdn.example/uploads/a/2026-11-12/photo.jpg"
        #expect(EntrySummary.thumbnailURL(full, width: 96)?.absoluteString
            == "https://dabble.me/cdn-cgi/image/width=96,quality=85,fit=cover/https://cdn.example/uploads/a/2026-11-12/photo.jpg")
        #expect(EntrySummary.thumbnailURL("https://dabble.me/cdn-cgi/image/quality=95/https://cdn.example/p.jpg", width: 400)?.absoluteString
            == "https://dabble.me/cdn-cgi/image/width=400,quality=85,fit=cover/https://cdn.example/p.jpg")
        #expect(EntrySummary.thumbnailURL("https://cdn.example/p.jpg", width: 96)?.absoluteString == "https://cdn.example/p.jpg")
        #expect(EntrySummary.thumbnailURL(nil, width: 96) == nil)
    }
}

struct SpotifyPlayerTests {
    /// An entry's player shows its song without starting it; a tap on a song is what plays.
    @Test func thePlayerOnlyStartsWhenAsked() {
        let shown = SpotifyPlayer.page(for: "abc123", autoplay: false)
        let played = SpotifyPlayer.page(for: "abc123", autoplay: true)
        #expect(shown.contains("spotify:track:abc123") && shown.contains("var wants = false"))
        #expect(played.contains("var wants = true"))
    }
}

@MainActor
struct ReminderTests {
    private func plan(_ json: String) throws -> ReminderPlan {
        try APIClient.decoder.decode(ReminderPlan.self, from: Data(json.utf8))
    }

    /// How long ago is as of the day the reminder shows, not the day it was scheduled.
    @Test func memoriesAreLabelledAsOfTheirDay() throws {
        let plan = try plan(#"""
        {"email_hour":21,"days":[
          {"date":"2026-11-20","kind":"on_this_day","count":2,"entry":{"id":7,"date":"2023-11-20","excerpt":"Snow.","image_url":null}},
          {"date":"2026-11-21","kind":"rewind","count":1,"entry":{"id":9,"date":"2026-11-14","excerpt":"","image_url":"https://x.test/a.jpg"}}]}
        """#)
        #expect(plan.emailHour == 21)
        #expect(ReminderScheduler.label(for: plan.days[0], on: "2026-11-20") == "On This Day · 3 years ago")
        #expect(ReminderScheduler.label(for: plan.days[1], on: "2026-11-21") == "Rewind · 7 days ago")
    }
}


struct RewindTests {
    private func summary(_ id: Int, _ date: String, _ text: String, tags: [String] = [], image: String? = nil, songs: [Song]? = nil) -> EntrySummary {
        EntrySummary(id: id, date: date, excerpt: text, imageUrl: image, imageProcessing: false, hashtags: tags,
                     updatedAt: "\(date)T12:00:00Z", previewText: text, songs: songs)
    }

    private var year: Rewind { rewind() }

    private func rewind(year: Int = 2026, quietDay: String = "Quiet Saturday at home.") -> Rewind {
        let song = Song(title: "Holocene", artists: ["Bon Iver"], spotifyUrl: URL(string: "https://open.spotify.com/track/abc")!)
        return Rewind.build(year: year, summaries: [
            summary(1, "2026-01-03", "Leo and Silas built a fort. **Great** day. #Leo", tags: ["Leo"]),
            summary(2, "2026-01-10", "Leo lost a tooth in Denver. https://open.spotify.com/track/abc", songs: [song]),
            summary(3, "2026-03-07", "Flew to Lisbon with Katelyn. I felt lucky to be there with her.", image: "https://x.test/a.jpg"),
            summary(4, "2026-03-14", "Then Silas rode a bike while Alex cheered. #bikes #Leo", tags: ["bikes", "Leo"]),
            summary(5, "2026-03-21", quietDay, songs: [song]),
            summary(6, "2025-12-31", "Last year's entry about Leo."),
        ], ownName: "Alex", tagDates: [TagDate(id: 1, tag: "Leo", date: "2018-01-18")])
    }

    @Test func countsTheYearsEntriesWordsAndPhotos() {
        #expect(year.entries.map(\.id) == [1, 2, 3, 4, 5], "Only this year's, oldest first")
        #expect(year.entries[0].text == "Leo and Silas built a fort. Great day. #Leo", "Markdown marks go")
        #expect(year.entries[1].text == "Leo lost a tooth in Denver.", "A song's link goes")
        #expect(year.wordCount == 9 + 6 + 13 + 10 + 4)
        #expect(year.photos.map(\.id) == [3])
        #expect(year.span == "January to March")
    }

    @Test func findsTheBiggestMonthTheWeekdayAndTheLongestGap() {
        #expect(year.biggestMonth?.month == 3 && year.biggestMonth?.count == 3)
        #expect(year.busiestWeekday?.name == "Saturday" && year.busiestWeekday?.count == 5)
        #expect(year.longestGap == Rewind.Gap(days: 56, from: JournalDay("2026-01-10")!, to: JournalDay("2026-03-07")!))
    }

    /// People by first name, in two entries or more, without the writer; a song and a tag once each.
    @Test func ranksPeopleAndGathersSongsHashtagsAndMilestones() {
        #expect(year.people.map(\.name) == ["Leo", "Silas"])
        #expect(year.people.first?.entryIDs == [1, 2, 4])
        #expect(!year.people.contains { $0.name == "Alex" })
        #expect(year.songs.count == 1 && year.songs.first?.day.iso == "2026-01-10")
        #expect(year.hashtags.map { "\($0.tag) \($0.count)" } == ["Leo 2", "bikes 1"])
        #expect(year.milestones == [Rewind.Milestone(tag: "Leo", years: 8)])
    }

    /// Without name recognition, names are the words capitalized mid-sentence, and #Tags.
    @Test func findsNamesByTheirCapitals() {
        #expect(Rewind.capitalizedNames(in: "Went to Yosemite with Sam. Sam’s idea. I think Maya knew. #Biscuit slept on Friday.")
            == ["Yosemite", "Sam", "Maya", "Biscuit"])
        #expect(Rewind.capitalizedNames(in: "The list so far:\nThe puzzle\nCards with Sam") == ["Sam"], "A new line starts a sentence")
    }

    /// What Apple Intelligence reads of a long run is spread from its first entry to its last, and
    /// the year is read a quarter at a time: no stretch of it crowds out another.
    @Test func readsTheYearEvenly() {
        #expect(Rewind.spread(Array(1...12), limit: 4) == [1, 5, 8, 12])
        #expect(Rewind.spread([1, 2, 3], limit: 4) == [1, 2, 3])
        #expect(Rewind.spread(Array(1...9), limit: 1) == [1])
        // (All of the sample year falls in January to March.)
        #expect(year.chapters.map(\.quarter) == [1])
        #expect(year.chapters.first?.entries.count == 5)
        #expect(year.chapters.first?.name == "January to March")
        #expect(RewindStory().isEmpty && !RewindStory(chapters: ["1": "A fort and a flight."]).isEmpty)
    }

    /// Opened from Today, the card stays five days (that day is the first), then goes; another
    /// year's opening doesn't count.
    @Test func todaysRewindCardStaysFiveDaysAfterOpening() {
        func hasRun(_ opened: String, on day: String) -> Bool {
            RewindSeason.cardHasRun(year: 2026, opened: opened, on: JournalDay(day)!)
        }
        #expect(!hasRun("", on: "2026-12-20"))
        #expect(!hasRun("2026|2026-12-13", on: "2026-12-13"))
        #expect(!hasRun("2026|2026-12-13", on: "2026-12-17"))
        #expect(hasRun("2026|2026-12-13", on: "2026-12-18"))
        #expect(hasRun("2026|2026-12-30", on: "2027-01-04"))
        #expect(!hasRun("2025|2025-12-13", on: "2026-12-20"))
    }

    /// The model's few words come a phrase a line, quoted or listed as often as not.
    @MainActor @Test func readsTheFewWordsAsOneLine() {
        #expect(JournalIntelligence.fewWords("New job.\nPorch evenings.\nGrateful, mostly.") == "New job. Porch evenings. Grateful, mostly.")
        #expect(JournalIntelligence.fewWords("\"Gate open. Boys outside.\"") == "Gate open. Boys outside.")
        // Six phrases where three were asked for: the first, one from the middle and the last.
        #expect(JournalIntelligence.fewWords("Quiet hours. Repeated attempts. Strength found. Porch evenings. Shared moments. Simple rituals.")
            == "Quiet hours. Porch evenings. Simple rituals.")
        #expect(JournalIntelligence.fewWords("Here are six words:\n- New job\n- Quiet weeks, shared treats") == "New job. Quiet weeks, shared treats.")
    }

    @Test func offersTheWritersOwnSentencesForLineOfTheYear() {
        let lines = year.lineCandidates().map(\.text)
        #expect(lines == ["I felt lucky to be there with her."])
    }

    /// The story Apple Intelligence wrote is kept until an entry changes, even by an edit that
    /// leaves the count of words and the people as they were.
    @Test func aSavedStoryIsDroppedWhenAnEntryIsEdited() {
        let written = rewind()
        defer { UserDefaults.standard.removeObject(forKey: "rewind.story.2026") }
        RewindStory(line: "Quiet Saturday at home.", lineDay: "2026-03-21").save(for: written)
        #expect(RewindStory.saved(for: rewind())?.line == "Quiet Saturday at home.")
        let edited = rewind(quietDay: "Rainy Saturday at home.")
        #expect(edited.wordCount == written.wordCount && edited.people == written.people)
        #expect(RewindStory.saved(for: edited) == nil)
    }

    @Test func theSeasonIsNovemberToJanuary() throws {
        #expect(RewindSeason.year(on: try #require(JournalDay("2026-11-01"))) == 2026)
        #expect(RewindSeason.year(on: try #require(JournalDay("2026-12-31"))) == 2026)
        #expect(RewindSeason.year(on: try #require(JournalDay("2027-01-15"))) == 2026)
        #expect(RewindSeason.year(on: try #require(JournalDay("2027-02-01"))) == nil)
        #expect(RewindSeason.year(on: try #require(JournalDay("2026-10-31"))) == nil)
        // Today shows its card for a month around the new year.
        for (day, named) in [("2026-12-09", false), ("2026-12-10", true), ("2027-01-01", true), ("2027-01-10", true), ("2027-01-11", false), ("2026-11-20", false)] {
            #expect(RewindSeason.isHeadline(on: try #require(JournalDay(day))) == named)
        }
    }
}

@MainActor
struct EntryTemplateTests {
    /// A template is kept as it was typed: its formatting, and the blank lines and empty
    /// list items that are where the writing goes.
    @Test func theTemplateIsKeptAsTyped() {
        defer { EntryTemplate.clear() }
        EntryTemplate.clear()
        #expect(EntryTemplate.templates.isEmpty)
        #expect(EntryTemplate.preferred == nil)
        let template = [DocumentRun("One Win", bold: true), DocumentRun("\n• \n"), DocumentRun("One Bit of Gratitude", bold: true), DocumentRun("\n\n")]
        EntryTemplate.templates = [SavedTemplate(id: "a", name: "Mine", runs: template)]
        #expect(EntryTemplate.templates.first?.runs == template)
        // Through the editor's text and back, nothing's lost.
        let text = RichText.attributedString(typed: template, style: .journal)
        #expect(text.string == "One Win\n• \nOne Bit of Gratitude\n\n")
        #expect(RichText.typedRuns(from: text) == template)
        // Writing starts at the first empty item.
        #expect(RichText.firstBlank(in: text.string) == ("One Win\n• " as NSString).length)
        #expect(RichText.firstBlank(in: "No room here") == nil)
        EntryTemplate.templates = []
        #expect(EntryTemplate.templates.isEmpty)
    }

    /// With several, the empty page shows the one used last (the first, until one's used), and
    /// a deleted one's reminder-email choice goes with it.
    @Test func theOneUsedLastIsShown() {
        defer { EntryTemplate.clear() }
        EntryTemplate.clear()
        let first = SavedTemplate(id: "a", name: "One-One-One", runs: [DocumentRun("One win", bold: true)])
        let second = SavedTemplate(id: "b", name: "Quad Check", runs: [DocumentRun("Body", bold: true)])
        EntryTemplate.templates = [first, second]
        #expect(EntryTemplate.preferred?.id == "a")
        EntryTemplate.markUsed(second)
        #expect(EntryTemplate.preferred?.id == "b")
        EntryTemplate.reminderID = "b"
        EntryTemplate.templates = [first]
        #expect(EntryTemplate.preferred?.id == "a")
        #expect(EntryTemplate.reminderID == nil)
    }

    /// Templates come with PRO: a Free account's are kept, and none is offered.
    @Test func aFreeAccountsTemplatesAreKeptAndNotOffered() {
        defer {
            EntryTemplate.clear()
            EntryTemplate.needsPro = false
        }
        EntryTemplate.clear()
        EntryTemplate.needsPro = false
        let mine = SavedTemplate(id: "a", name: "Mine", runs: [DocumentRun("One win", bold: true)])
        EntryTemplate.templates = [mine, SavedTemplate(id: "b", name: "Empty", runs: [])]
        #expect(EntryTemplate.offered == [mine])
        EntryTemplate.needsPro = true
        #expect(EntryTemplate.offered.isEmpty)
        #expect(EntryTemplate.preferred == nil)
        #expect(EntryTemplate.templates.count == 2)
        EntryTemplate.needsPro = false
        #expect(EntryTemplate.preferred == mine)
        EntryTemplate.needsPro = true
        // Another account's templates are cleared after this one's plan is known: it stays known.
        EntryTemplate.clear()
        #expect(EntryTemplate.needsPro)
    }

    /// The empty page's preview of the template keeps its words and formatting, but not the blank lines
    /// and empty items left for writing.
    @Test func todaysPreviewSkipsTheRoomToWrite() {
        let template = [DocumentRun("One Win", bold: true), DocumentRun("\n\n• \n"), DocumentRun("One Point of Tension", bold: true), DocumentRun("\n1. \n\n"), DocumentRun("Grateful for "), DocumentRun("one thing", italic: true)]
        let preview = EntryTemplate.preview(template)
        #expect(String(preview.characters) == "One Win\nOne Point of Tension\nGrateful for one thing")
        let win = preview.runs.first { String(preview[$0.range].characters) == "One Win" }
        #expect(win?.inlinePresentationIntent == .stronglyEmphasized)
        #expect(EntryTemplate.preview([DocumentRun("\n• \n\n")]).characters.isEmpty)
        // Figures of the writer's own are words, not a list's marker.
        #expect(String(EntryTemplate.preview([DocumentRun("Mood 1-10\n2025\n12. \n")]).characters) == "Mood 1-10\n2025")
    }

    /// A draft is kept as typed too: a link in it keeps where it goes.
    @Test func typedTextKeepsItsLinks() {
        let typed = [DocumentRun("See "), DocumentRun("the trail", link: "https://example.com/trail"), DocumentRun(" soon")]
        let text = RichText.attributedString(typed: typed, style: .journal)
        #expect(RichText.typedRuns(from: text) == typed)
        #expect(RichText.blocks(from: text) == [DocumentBlock(type: .paragraph, runs: typed)])
    }

    /// Today's prompt, tapped, goes at the end of what's written, once, on a line of its own.
    @Test func aPromptGoesUnderWhatsWritten() {
        let prompt = [DocumentRun("What surprised you?", bold: true), DocumentRun("\n")]
        #expect(RichText.typed([], adding: "What surprised you?") == prompt)
        #expect(RichText.typed([DocumentRun("\n")], adding: "What surprised you?") == prompt)
        let written = [DocumentRun("Pancakes")]
        let both = RichText.typed(written, adding: "What surprised you?")
        #expect(both == written + [DocumentRun("\n")] + prompt)
        #expect(RichText.typed(both, adding: "What surprised you?") == both)
        #expect(RichText.typed([DocumentRun("Pancakes\n")], adding: "What surprised you?") == [DocumentRun("Pancakes\n")] + prompt)
        // The empty line under it isn't part of what's saved.
        let text = RichText.attributedString(typed: both, style: .journal)
        #expect(RichText.blocks(from: text) == [.paragraph(DocumentRun("Pancakes")), .paragraph(DocumentRun("What surprised you?", bold: true))])
    }

    /// A template kept by an earlier build (as an entry's blocks) still reads.
    @Test func anEarlierBuildsTemplateStillReads() throws {
        defer { EntryTemplate.clear() }
        EntryTemplate.clear()
        let blocks: [DocumentBlock] = [.paragraph(DocumentRun("Grateful for", bold: true)), DocumentBlock(type: .bullet, runs: [DocumentRun("One thing")])]
        UserDefaults.standard.set(try JSONEncoder().encode(blocks), forKey: EntryTemplate.blocksKey)
        #expect(EntryTemplate.templates.first?.runs.map(\.text).joined() == "Grateful for\n• One thing")
        #expect(EntryTemplate.templates.first?.name == EntryTemplate.defaultName)
    }

    /// The one template a build before several templates kept becomes the first of the list,
    /// with the account's id for it, so it isn't sent up as a second copy.
    @Test func theSingleTemplateBecomesTheList() throws {
        defer { EntryTemplate.clear() }
        EntryTemplate.clear()
        let runs = [DocumentRun("One Win", bold: true), DocumentRun("\n\n")]
        UserDefaults.standard.set(try JSONEncoder().encode(runs), forKey: EntryTemplate.runsKey)
        #expect(EntryTemplate.templates == [SavedTemplate(id: EntryTemplate.legacyID, name: "My Template", runs: runs)])
    }
}

struct ShareTextTests {
    /// Share hands over the entry's date and its words; an entry with no words has none to share.
    @Test func sharesTheDateThenTheWords() {
        #expect(EntryActionsSheet.sharedText(date: "Monday, November 16, 2026", body: "A slow evening.\n") == "Monday, November 16, 2026\n\nA slow evening.")
        #expect(EntryActionsSheet.sharedText(date: "Monday, November 16, 2026", body: "  \n") == nil)
    }
}

struct ReadingTextSizeTests {
    /// Five stops, the default in the middle at 99%, each larger than the one before.
    @Test func theDefaultIsTheMiddleStop() {
        let sizes = ReadingTextSize.allCases
        #expect(sizes.count == 5 && sizes[2] == .standard)
        #expect(sizes.map(\.scale) == [0.90, 0.95, 0.99, 1.05, 1.10])
        #expect(sizes.map(\.label) == ["Smallest", "Smaller", "Default", "Larger", "Largest"])
    }

    /// A size chosen on the old scale lands on the nearest new stop, once.
    @Test func anOldChoiceIsCarriedOver() throws {
        #expect(ReadingTextSize.migrated(fromLegacy: 0) == .smallest)  // Small, 92% → 90%
        #expect(ReadingTextSize.migrated(fromLegacy: 1) == .standard)  // Default, 100% → 99%
        #expect(ReadingTextSize.migrated(fromLegacy: 2) == .largest)   // Large, 108% → 110%
        #expect(ReadingTextSize.migrated(fromLegacy: 3) == .largest)   // Extra Large, 116% → 110%
        #expect(ReadingTextSize.migrated(fromLegacy: 4) == .largest)   // Largest, 124% → 110%
        #expect(ReadingTextSize.migrated(fromLegacy: 9) == .standard)  // not a size at all

        let name = "ReadingTextSizeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        // Never chosen: nothing's written, so the new default applies.
        ReadingTextSize.migrateStoredSize(in: defaults)
        #expect(defaults.object(forKey: ReadingTextSize.storageKey) == nil)
        defaults.set(2, forKey: ReadingTextSize.legacyStorageKey)
        ReadingTextSize.migrateStoredSize(in: defaults)
        #expect(defaults.integer(forKey: ReadingTextSize.storageKey) == ReadingTextSize.largest.rawValue)
        // A choice made since isn't overwritten.
        defaults.set(ReadingTextSize.smallest.rawValue, forKey: ReadingTextSize.storageKey)
        ReadingTextSize.migrateStoredSize(in: defaults)
        #expect(defaults.integer(forKey: ReadingTextSize.storageKey) == ReadingTextSize.smallest.rawValue)
    }
}

struct WhatToTestNotesTests {
    private final class BundleToken {}

    /// Copied into the tests' bundle (project.yml): Xcode Cloud runs the tests on a Mac that
    /// doesn't have the repository.
    private func notes() throws -> String {
        let file = try #require(Bundle(for: BundleToken.self).url(forResource: "WhatToTest.en-US", withExtension: "txt"))
        return try String(contentsOf: file, encoding: .utf8)
    }

    /// TestFlight cuts a build's "What to Test" off at 4,000 characters (Xcode Cloud warns, and
    /// the end is lost): the notes are rewritten for each build, not added to.
    @Test func theNotesFitTestFlight() throws {
        let text = try notes()
        #expect(text.count <= 4000, "WhatToTest.en-US.txt is \(text.count) characters: rewrite it for this build")
        #expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    /// App Store Connect refuses notes with emoji ("notes contains invalid characters", Dec 2026),
    /// and the whole What to Test step fails: plain ASCII only (... not the ellipsis character).
    @Test func theNotesArePlainText() throws {
        let text = try notes()
        let odd = text.unicodeScalars.filter { !$0.isASCII }
        #expect(odd.isEmpty, "WhatToTest.en-US.txt has characters App Store Connect may refuse: \(String(String.UnicodeScalarView(odd)))")
    }
}

/// The Journal list's paragraph gap matches the entry page's: a blank line set in this size,
/// plus the line spacing, is `RichText.paragraphSpacing`.
@MainActor
struct ParagraphGapTests {
    @Test func gapLineAndSpacingMakeTheEntryPagesParagraphSpacing() {
        for (size, spacing) in [(CGFloat(17), CGFloat(7)), (16.83, 6.93), (18.7, 7.7)] {
            let gapSize = TimelineEntryRow.paragraphGapFontSize(fontSize: size, lineSpacing: spacing)
            let base = UIFont.systemFont(ofSize: gapSize)
            let font = base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: gapSize) } ?? base
            #expect(abs(font.lineHeight + spacing - RichText.paragraphSpacing(fontSize: size)) < 0.5)
        }
    }

    @Test func neverBelowOnePoint() {
        #expect(TimelineEntryRow.paragraphGapFontSize(fontSize: 10, lineSpacing: 20) == 1)
    }

    /// A photo under the writing sits as far below it as the next paragraph's capitals would.
    @Test func photoSitsAParagraphBelowTheWriting() {
        for design in [UIFontDescriptor.SystemDesign.serif, .default] {
            for (size, spacing) in [(CGFloat(17), CGFloat(7)), (16.83, 6.93), (18.7, 7.7), (23.8, 9.8)] {
                let base = UIFont.systemFont(ofSize: size)
                let font = base.fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: size) } ?? base
                let paragraphs = RichText.paragraphSpacing(fontSize: size) + spacing + (font.ascender - font.capHeight)
                let gap = EntryPhoto.gapBelowWriting(fontSize: size, lineSpacing: spacing, design: design)
                #expect(abs(gap - paragraphs) <= 0.5)
                #expect(gap > 10) // more than the 10 points it was
            }
        }
    }
}

/// A draft keeps its photos: written once each, read back in order, pruned and cleared with it.
/// (One at a time: they share the app's folder.)
@Suite(.serialized)
struct DraftPhotoTests {
    private func photo(_ byte: UInt8) -> PreparedPhoto {
        PreparedPhoto(data: Data([byte, byte, byte]), contentType: "image/jpeg", filename: "photo.jpg", thumbnail: Data([byte]))
    }

    @Test func photosRoundTripInOrderAndArePrunedAndCleared() {
        let key = "\(Int.random(in: 1_000_000_000...2_000_000_000))/test"
        defer { DraftStore.clear(key) }
        DraftStore.savePhotos([("a", photo(1)), ("b", photo(2))], key: key)
        let loaded = DraftStore.loadPhotos(["b", "a"], key: key)
        #expect(loaded.map(\.name) == ["b", "a"])
        #expect(loaded.map(\.photo) == [photo(2), photo(1)])

        DraftStore.savePhotos([("b", photo(2))], key: key)
        #expect(DraftStore.loadPhotos(["a", "b"], key: key).map(\.name) == ["b"])

        DraftStore.clear(key)
        #expect(DraftStore.loadPhotos(["b"], key: key).isEmpty)
    }

    @Test func eachAccountHasItsOwn() {
        let mine = Int.random(in: 1_000_000_000...2_000_000_000), theirs = mine + 1
        defer { for account in [mine, theirs] { DraftStore.clearAll(account: account) } }
        let draft = DraftStore.Draft(blocks: [.paragraph(DocumentRun("Mine"))], savedAt: .now)
        if let key = DraftStore.key(forEntry: nil, account: mine) { DraftStore.save(draft, key: key) }
        #expect(DraftStore.load(DraftStore.key(forEntry: nil, account: mine))?.blocks == draft.blocks)
        #expect(DraftStore.load(DraftStore.key(forEntry: nil, account: theirs)) == nil)
        #expect(DraftStore.key(forEntry: 5, account: nil) == nil)
        // Someone else signing out leaves it; its writer signing out doesn't.
        DraftStore.clearAll(account: theirs)
        #expect(DraftStore.load(DraftStore.key(forEntry: nil, account: mine)) != nil)
        DraftStore.clearAll(account: mine)
        #expect(DraftStore.load(DraftStore.key(forEntry: nil, account: mine)) == nil)
    }

    @Test func oneFromBeforeAccountsGoesToItsOwn() {
        let account = Int.random(in: 1_000_000_000...2_000_000_000), entry = Int.random(in: 1_000_000_000...2_000_000_000)
        defer { DraftStore.clearAll(account: account) }
        DraftStore.savePhotos([("a", photo(1))], key: "entry-\(entry)")
        DraftStore.save(.init(blocks: [.paragraph(DocumentRun("Before"))], savedAt: .now, photos: ["a"]), key: "entry-\(entry)")
        DraftStore.settleUnowned(account: account)
        #expect(DraftStore.load("entry-\(entry)") == nil)
        let key = "\(account)/entry-\(entry)"
        #expect(DraftStore.load(key)?.photos == ["a"])
        #expect(DraftStore.loadPhotos(["a"], key: key).map(\.photo) == [photo(1)])
    }

    @Test func draftsWithoutPhotosStillDecode() throws {
        let old = #"{"blocks":[],"savedAt":0}"#
        let draft = try JSONDecoder().decode(DraftStore.Draft.self, from: Data(old.utf8))
        #expect(draft.photos == nil)
        #expect(draft.removesPhoto == nil)
    }
}

/// Speaking an entry: what's heard goes in at the cursor as if typed there.
@MainActor
struct DictationTests {
    @Test func spokenWordsAreSpacedLikeTypedOnes() {
        #expect(Dictation.insertion(of: "Today I walked.", before: "") == "Today I walked.")
        #expect(Dictation.insertion(of: " It was quiet. ", before: "A long day.") == " It was quiet.")
        #expect(Dictation.insertion(of: " It was quiet.", before: "A long day. ") == "It was quiet.")
        #expect(Dictation.insertion(of: "  \n", before: "A long day.") == "")
    }

    /// Mid-sentence, a dictionary word starts in lowercase; "I", names and acronyms don't.
    @Test func midSentenceWordsStartInLowercase() {
        #expect(Dictation.insertion(of: "Then we left.", before: "We ate and") == " then we left.")
        #expect(Dictation.insertion(of: "I left early.", before: "After dinner") == " I left early.")
        #expect(Dictation.insertion(of: "NASA called.", before: "Then") == " NASA called.")
        #expect(Dictation.insertion(of: "Then we left.", before: "We ate:") == " Then we left.")
    }

    @Test func hashtagsBecomeWordsToExpect() {
        #expect(Dictation.hints(from: ["#Leo", "leo", "Kenji", " ", "#"]) == ["Leo", "Kenji"])
        #expect(Dictation.hints(from: (1...150).map { "tag\($0)" }).count == Dictation.maxHints)
    }

    /// Custom Vocabulary comes first, so a long list of hashtags never pushes a word out, and
    /// Settings lists only the hashtags that fit, without the writer's own words.
    @Test func customVocabularyComesBeforeHashtags() {
        let words = ["Ouray", "Dabble Me"]
        let all = ["#ouray"] + (1...150).map { "tag\($0)" }
        let expected = Dictation.expected(words: words, recentTags: ["Leo"], allTags: all)
        #expect(Array(expected.prefix(3)) == ["Ouray", "Dabble Me", "Leo"])
        #expect(expected.count == Dictation.maxHints)
        let terms = Dictation.hashtagTerms(words: words, recentTags: ["Leo"], allTags: all)
        #expect(terms.first == "Leo")
        #expect(!terms.contains { $0.lowercased() == "ouray" })
        #expect(terms.count == Dictation.maxHints - words.count)
    }
}

/// Hex's cleanup model, from the app's bundle: spoken corrections and ums go, the rest stays.
struct CleanupTaggerTests {
    @Test func spokenCorrectionsAndFillersGo() throws {
        let tagger = CleanupTagger()
        #expect(try tagger.clean("Let's ship it Tuesday, no wait, Thursday.") == "Let's ship it Thursday.")
        #expect(try tagger.clean("Can you send it to John, I mean Mike?") == "Can you send it to Mike?")
        #expect(try tagger.clean("Test one two three.") == "Test one two three.")
        #expect(tagger.isLoaded)
    }

    @Test func aLateCleanupKeepsWhatWasSaid() async {
        let tagger = CleanupTagger()
        let spoken = "Can you send it to John, I mean Mike?"
        #expect(await tagger.clean(spoken, within: 0) == spoken)
        #expect(await tagger.clean(spoken, within: 5) == "Can you send it to Mike?")
    }
}

/// Settings → Dictation's words to expect: each once, trimmed, removable.
struct DictationSettingsTests {
    @Test func wordsAreAddedOnceAndRemoved() {
        var stored = DictationSettings.adding(" Kenji ", to: "")
        stored = DictationSettings.adding("kenji", to: stored)
        stored = DictationSettings.adding("Ouray", to: stored)
        stored = DictationSettings.adding("  ", to: stored)
        #expect(DictationSettings.words(from: stored) == ["Kenji", "Ouray"])
        #expect(DictationSettings.words(from: DictationSettings.removing("Kenji", from: stored)) == ["Ouray"])
    }

    /// The cleanup model only knows English.
    @Test func onlyEnglishIsCleanedUp() {
        #expect(DictationSettings.cleansUp(Locale(identifier: "en-US")))
        #expect(DictationSettings.cleansUp(Locale(identifier: "en-GB")))
        #expect(!DictationSettings.cleansUp(Locale(identifier: "es-MX")))
    }
}

/// Apple Intelligence's fixes are kept only when they still look like what was said.
struct TranscriptCleanupGuardTests {
    @Test func aFixedWordIsKeptARewriteIsNot() {
        let said = "We went to the beach and I got sun bird on my shoulders."
        #expect(TranscriptCleanupGuard.isAcceptable(original: said, cleaned: "We went to the beach and I got sunburnt on my shoulders."))
        #expect(!TranscriptCleanupGuard.isAcceptable(original: said, cleaned: "We didn't go to the beach and I got sunburnt on my shoulders."))
        #expect(!TranscriptCleanupGuard.isAcceptable(original: "We left at 6.", cleaned: "We left at 7."))
        #expect(!TranscriptCleanupGuard.isAcceptable(original: said, cleaned: "A sunny beach day left my shoulders burnt, which taught me to bring sunscreen next time for sure."))
    }

    /// A question in an entry stays the question; the model never answers it or adds a preamble.
    @Test func neverAnAnswerOrAPreamble() {
        #expect(!TranscriptCleanupGuard.isAcceptable(original: "should I call my sister tonight or wait until sunday",
                                                     cleaned: "Yes, you should call your sister tonight."))
        #expect(!TranscriptCleanupGuard.isAcceptable(original: "would you say", cleaned: "Yes, I would say."))
        #expect(!TranscriptCleanupGuard.isAcceptable(original: "the report needs a short summary before the meeting on monday",
                                                     cleaned: "Sure, I can help with that. Here's the cleaned transcript: The report needs a short summary before the meeting on Monday."))
        #expect(!TranscriptCleanupGuard.isAcceptable(original: "bring these to the meeting", cleaned: "Bring these: notes."))
        #expect(!TranscriptCleanupGuard.isAcceptable(original: "i will call you tomorrow", cleaned: "I will definitely call you tomorrow."))
    }

    @Test func aSelfCorrectionOrStutterMayShortenIt() {
        #expect(TranscriptCleanupGuard.isAcceptable(original: "i'll send it tomorrow, i mean, i'll send it today", cleaned: "I'll send it today."))
        #expect(TranscriptCleanupGuard.isAcceptable(original: "send it on tuesday actually wednesday", cleaned: "Send it on Wednesday."))
        #expect(TranscriptCleanupGuard.isAcceptable(original: "i i think we should go", cleaned: "I think we should go."))
        #expect(TranscriptCleanupGuard.isAcceptable(original: "i am going home", cleaned: "I'm going home."))
        // Without a correction, cutting most of it off is refused.
        #expect(!TranscriptCleanupGuard.isAcceptable(original: "we drove to the coast and walked on the beach until the sun went down",
                                                     cleaned: "We drove to the coast."))
    }
}

/// "Moments from your iPhone" (Journaling Suggestions): what a picked moment adds to an entry.
struct MomentTextTests {
    private let us = Locale(identifier: "en_US")

    @Test func aLineForEachThingInTheOrderADayIsRemembered() {
        var moment = Moment(title: "Morning in Golden Gate Park")
        moment.places = [.init(place: "Golden Gate Park", city: "San Francisco")]
        moment.workouts = [.init(name: "Outdoor Walk", meters: 5_230, seconds: 3_720)]
        moment.steps = 8_214
        moment.people = ["Sam", "Alex"]
        moment.songs = [.init(title: "Bloom", by: "The Paper Kites")]
        moment.podcasts = [.init(title: "Episode 12", by: nil)]
        moment.feelings = ["Pleasant"]
        #expect(moment.heading == "Morning in Golden Gate Park")
        #expect(moment.lines(locale: us) == [
            "📍 Golden Gate Park, San Francisco",
            "🏃 Outdoor Walk · 3.2 mi · 1 hr, 2 min",
            "👣 8,214 steps",
            "👥 With Sam and Alex",
            "🎶 The Paper Kites – Bloom",
            "🎧 Episode 12",
            "💭 Felt pleasant"
        ])
    }

    @Test func repeatsAndBlanksGoInOnce() {
        var moment = Moment(title: "  ")
        // A place offered both on its own and in a group, a city that's also the place's name,
        // a workout with nothing to say but that it happened.
        moment.places = [.init(place: "Home", city: "Denver"), .init(place: "Home", city: "Denver"), .init(place: "Denver", city: "Denver"), .init(place: " ", city: nil)]
        moment.workouts = [.init(name: nil, meters: 0, seconds: 30)]
        moment.songs = [.init(title: "", by: " ")]
        #expect(moment.heading == nil)
        #expect(moment.lines(locale: us) == ["📍 Home, Denver", "📍 Denver", "🏃 Workout"])
    }

    @Test func placesLinkToAppleMaps() throws {
        // Apple's Place ID when there is one; otherwise the spot, under the entry's name for it.
        var moment = Moment(title: "Out")
        moment.places = [
            .init(place: "The Met", city: "New York", latitude: 40.779, longitude: -73.963, placeID: "I521E602783BA9605"),
            .init(place: "Tom & Jerry's +1", city: "Denver", latitude: 39.7392358, longitude: -104.990251),
            .init(place: "Somewhere", city: nil),
            .init(place: "Null Island", city: nil, latitude: 0, longitude: 0)
        ]
        let lines = moment.linkedLines(locale: us)
        #expect(lines.map(\.text) == ["📍 The Met, New York", "📍 Tom & Jerry's +1, Denver", "📍 Somewhere", "📍 Null Island"])
        #expect(lines[0].link?.absoluteString == "https://maps.apple.com/place?place-id=I521E602783BA9605")
        let spot = try #require(lines[1].link)
        let parts = try #require(URLComponents(url: spot, resolvingAgainstBaseURL: false))
        #expect(parts.host == "maps.apple.com" && parts.path == "/place")
        #expect(parts.queryItems?.first { $0.name == "coordinate" }?.value == "39.739236,-104.990251")
        #expect(parts.queryItems?.first { $0.name == "name" }?.value == "Tom & Jerry's +1, Denver")
        // (A "+" goes as %2B: left bare it would read as a space.)
        #expect(parts.percentEncodedQuery?.contains("+") == false)
        #expect(lines[2].link == nil)
        #expect(lines[3].link == nil)
        // The plain lines are the same words.
        #expect(moment.lines(locale: us) == lines.map(\.text))
    }

    @Test func listeningLinksWhereItWasFound() throws {
        let song = try #require(URL(string: "https://open.spotify.com/track/abc123"))
        var moment = Moment(title: "Drive")
        // The same song offered twice, once without its link: it goes in once, linked.
        moment.songs = [.init(title: "Bloom", by: "The Paper Kites"), .init(title: "Bloom", by: "The Paper Kites", link: song),
                        .init(title: "Unknown", by: "Nobody")]
        moment.events = ["Concert"]
        let lines = moment.linkedLines(locale: us)
        #expect(lines.map(\.text) == ["🎟️ Concert", "🎶 The Paper Kites – Bloom", "🎶 Nobody – Unknown"])
        #expect(lines.map(\.link) == [nil, song, nil])
    }

    @Test func onlyALinesWordsAreLinkedNotItsMark() {
        #expect(Moment.Line(text: "🎶 Steve Moakler – How Have We Never").markLength == 3)
        #expect(Moment.Line(text: "📍 Erie, CO").markLength == 3)
        #expect(Moment.Line(text: "Erie, CO").markLength == 0)
        #expect(Moment.Line(text: "🎧").markLength == 0)
    }

    @Test func musicFromAnotherAppHasItsArtistSplitOffTheTitle() {
        let spotify = Moment.Track(title: "How Have We Never · Steve Moakler").withCreditSplit()
        #expect(spotify.title == "How Have We Never" && spotify.by == "Steve Moakler")
        let dotted = Moment.Track(title: "Life With You (Acoustic Mix) • Kelsey Hart", by: " ").withCreditSplit()
        #expect(dotted.title == "Life With You (Acoustic Mix)" && dotted.by == "Kelsey Hart")
        // An artist already given, or nothing to split: as it was.
        let credited = Moment.Track(title: "A · B", by: "Someone")
        #expect(credited.withCreditSplit() == credited)
        #expect(Moment.Track(title: "Radio's Talkin'").withCreditSplit() == Moment.Track(title: "Radio's Talkin'"))
        #expect(Moment.Track(title: " · Steve").withCreditSplit() == Moment.Track(title: " · Steve"))
        var moment = Moment(title: "Media on Repeat")
        moment.media = [spotify]
        #expect(moment.lines() == ["🎵 Steve Moakler – How Have We Never"])
    }

    @Test func songsAndOtherMusicGetSpotifyLinksInOrder() async throws {
        let first = try #require(URL(string: "https://open.spotify.com/track/one"))
        let third = try #require(URL(string: "https://open.spotify.com/track/three"))
        var moment = Moment(title: "Drive")
        moment.songs = [.init(title: "One", by: "A"), .init(title: "Two", by: "B")]
        moment.media = [.init(title: "Three", by: "C")]
        let asked = await MomentLinks.adding(to: moment, spotify: { tracks in
            #expect(tracks.map(\.title) == ["One", "Two", "Three"])
            return [first, nil, third]
        })
        #expect(asked.songs.map(\.link) == [first, nil])
        #expect(asked.media.map(\.link) == [third])

        // A wrong-sized answer links nothing.
        let unsure = await MomentLinks.adding(to: moment, spotify: { _ in [first] })
        #expect(unsure.songs.allSatisfy { $0.link == nil } && unsure.media.allSatisfy { $0.link == nil })
    }

    @Test func aLookupThatHangsDoesNotHoldUpTheMoment() async throws {
        var moment = Moment(title: "Drive")
        moment.songs = [.init(title: "One", by: "A")]
        let started = ContinuousClock.now
        // A lookup that never answers, even when cancelled (a token refresh stuck on a slow
        // connection): the deadline still lets the moment in, unlinked.
        let asked = await MomentLinks.adding(to: moment, spotify: { _ in
            await withUnsafeContinuation { (_: UnsafeContinuation<[URL?], Never>) in }
        }, deadline: .milliseconds(200))
        #expect(asked.songs.map(\.link) == [nil])
        #expect(ContinuousClock.now - started < .seconds(3))
    }

    @Test func episodesFoundInTimeKeepTheirLinks() async throws {
        let found = try #require(URL(string: "https://podcasts.apple.com/us/podcast/x/id1?i=9"))
        var moment = Moment(title: "Commute")
        moment.podcasts = [.init(title: "Quick", by: "Show"), .init(title: "Slow", by: "Show")]
        // The first episode is found at once; the second never answers.
        let asked = await MomentLinks.adding(to: moment, spotify: { _ in [] }, podcast: { episode in
            if episode.title == "Quick" { return found }
            return await withUnsafeContinuation { (_: UnsafeContinuation<URL?, Never>) in }
        }, deadline: .milliseconds(200))
        #expect(asked.podcasts.map(\.link) == [found, nil])
    }

    @Test func podcastEpisodesMatchByNameAndShow() throws {
        let answer = Data(#"""
        {"resultCount": 3, "results": [
          {"trackName": "Episode 12: Bloom", "collectionName": "Another Show", "trackViewUrl": "https://podcasts.apple.com/us/podcast/x/id1?i=9"},
          {"trackName": "Episode 12 – Bloom", "collectionName": "The Daily Café", "trackViewUrl": "https://podcasts.apple.com/us/podcast/the-daily/id2?i=10"},
          {"trackName": "Episode 13", "collectionName": "The Daily Café", "trackViewUrl": "https://podcasts.apple.com/us/podcast/the-daily/id2?i=11"}
        ]}
        """#.utf8)
        #expect(MomentLinks.podcastEpisode(in: answer, show: "The Daily Cafe", episode: "Episode 12: Bloom")?.absoluteString
                == "https://podcasts.apple.com/us/podcast/the-daily/id2?i=10")
        // Without the show, the first with the episode's name.
        #expect(MomentLinks.podcastEpisode(in: answer, show: nil, episode: "episode 12 bloom")?.absoluteString
                == "https://podcasts.apple.com/us/podcast/x/id1?i=9")
        #expect(MomentLinks.podcastEpisode(in: answer, show: "The Daily Café", episode: "Episode 14") == nil)
        // Only Apple's own pages.
        let elsewhere = Data(#"{"results": [{"trackName": "Ep", "trackViewUrl": "https://example.com/ep"}]}"#.utf8)
        #expect(MomentLinks.podcastEpisode(in: elsewhere, show: nil, episode: "Ep") == nil)
        #expect(MomentLinks.podcastEpisode(in: Data("nope".utf8), show: nil, episode: "Ep") == nil)
    }

    @Test func aReflectionGoesInWithoutItsKind() {
        var moment = Moment(title: "Creativity Reflection")
        moment.reflections = ["What did you make this week that you're proud of?"]
        #expect(moment.heading == nil)
        #expect(moment.lines().isEmpty)
    }

    @Test func aMomentFromAnotherDayIsAskedAbout() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Denver"))
        func at(_ day: Int, _ hour: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour)))
        }
        var moment = Moment(title: "Walk")
        // No date: nothing to ask.
        #expect(moment.day(otherThan: try at(22, 9), calendar: calendar) == nil)
        // An afternoon on the 18th, written about on the 18th and on the 22nd.
        moment.when = DateInterval(start: try at(18, 14), end: try at(18, 15))
        #expect(moment.day(otherThan: try at(18, 21), calendar: calendar) == nil)
        #expect(moment.day(otherThan: try at(22, 9), calendar: calendar) == calendar.startOfDay(for: try at(18, 0)))
        // A trip from the 18th to the 20th, ending at midnight: any of those days, not the 21st.
        moment.when = DateInterval(start: try at(18, 8), end: try at(21, 0))
        #expect(moment.day(otherThan: try at(20, 12), calendar: calendar) == nil)
        #expect(moment.day(otherThan: try at(21, 12), calendar: calendar) == calendar.startOfDay(for: try at(18, 0)))
    }

    @Test func nothingToSayAddsNothing() {
        #expect(Moment(title: "").lines().isEmpty)
    }
}

struct PasskeyPromptTests {
    private func defaults() -> UserDefaults {
        let name = "PasskeyPromptTests.\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    @Test func asksOnlyAfterASignInToAnAccountWithoutAPasskey() {
        let store = defaults()
        #expect(PasskeyPrompt.shouldAsk(hasPasskey: false, justSignedIn: true, defaults: store))
        // Not on launch, and not once there's a passkey.
        #expect(!PasskeyPrompt.shouldAsk(hasPasskey: false, justSignedIn: false, defaults: store))
        #expect(!PasskeyPrompt.shouldAsk(hasPasskey: true, justSignedIn: true, defaults: store))
        // An older server doesn't say: don't ask.
        #expect(!PasskeyPrompt.shouldAsk(hasPasskey: nil, justSignedIn: true, defaults: store))
    }

    @Test func notNowPutsItOffForThirtyDays() {
        let store = defaults()
        let now = Date()
        PasskeyPrompt.dismiss(now: now, defaults: store)
        #expect(!PasskeyPrompt.shouldAsk(hasPasskey: false, justSignedIn: true, now: now.addingTimeInterval(86_400), defaults: store))
        let later = now.addingTimeInterval(TimeInterval(PasskeyPrompt.snoozeDays + 1) * 86_400)
        #expect(PasskeyPrompt.shouldAsk(hasPasskey: false, justSignedIn: true, now: later, defaults: store))
    }

    @Test func stopsAfterTheLastNotNow() {
        let store = defaults()
        let now = Date()
        for _ in 0..<PasskeyPrompt.maxAsks { PasskeyPrompt.dismiss(now: now, defaults: store) }
        let later = now.addingTimeInterval(365 * 86_400)
        #expect(!PasskeyPrompt.shouldAsk(hasPasskey: false, justSignedIn: false, now: later, defaults: store))
        #expect(!PasskeyPrompt.shouldAsk(hasPasskey: false, justSignedIn: true, now: later, defaults: store))
    }
}

/// iOS kills the app (TCC) the first time it touches the mic, camera and so on without a usage string.
struct PrivacyUsageTests {
    @Test func everyPermissionWeAskForIsExplained() {
        let info = Bundle.main.infoDictionary ?? [:]
        for key in [
            "NSMicrophoneUsageDescription",
            "NSSpeechRecognitionUsageDescription",
            "NSCameraUsageDescription",
            "NSPhotoLibraryAddUsageDescription",
            "NSCalendarsFullAccessUsageDescription",
            "NSFaceIDUsageDescription",
        ] {
            let text = info[key] as? String ?? ""
            #expect(!text.isEmpty, "Info.plist is missing \(key)")
        }
    }
}
