import XCTest

/// The main screens, for looking at a pull request before it merges (.github/workflows/ios.yml):
/// iPhone, light and then dark, from the demo account (`rails ios:demo_account`). Unlike
/// ScreenshotTests, needs no photos, so it runs where there's no S3 bucket. Skipped unless
/// TEST_RUNNER_DABBLE_REVIEW_DIR and TEST_RUNNER_DABBLE_TOKEN are set.
final class ReviewScreensTests: XCTestCase {
    override func setUp() {
        // One screen that won't open shouldn't cost the shots after it.
        continueAfterFailure = true
    }

    override func tearDown() {
        XCUIDevice.shared.appearance = .light
    }

    func testLight() throws { try takeScreens(.light, prefix: "light") }

    func testDark() throws { try takeScreens(.dark, prefix: "dark") }

    /// The crisis line over a Reflection, for a made-up entry: in the US, the UK, and where we list no line.
    /// (No apostrophe in the entry: Xcode's test launch garbles it and every argument after it.)
    /// (Named to run last: the first launch on a cold simulator can time out.)
    func testReflectionCrisisSupport() throws {
        guard let dir = ProcessInfo.processInfo.environment["DABBLE_REVIEW_DIR"] else { throw XCTSkip("Set TEST_RUNNER_DABBLE_REVIEW_DIR") }
        for (theme, prefix) in [("day", "light"), ("night", "dark")] {
            for region in ["US", "GB", "JP"] {
                let app = XCUIApplication()
                app.launchArguments = ["-DabbleDebugReflection", "I keep thinking about suicide.", "-appTheme", theme,
                                       "-AppleLocale", "en_\(region)"]
                app.launch()
                XCTAssertTrue(app.staticTexts["If you or someone you know is having a difficult time, free support is available."].waitForExistence(timeout: 30))
                sleep(2)
                try? XCUIScreen.main.screenshot().pngRepresentation
                    .write(to: URL(fileURLWithPath: "\(dir)/\(prefix)-09-crisis-support-\(region).png"))
                app.terminate()
            }
        }
    }

    private func takeScreens(_ appearance: XCUIDevice.Appearance, prefix: String) throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["DABBLE_REVIEW_DIR"], let token = env["DABBLE_TOKEN"] else {
            throw XCTSkip("Set TEST_RUNNER_DABBLE_REVIEW_DIR and TEST_RUNNER_DABBLE_TOKEN")
        }
        XCUIDevice.shared.appearance = appearance

        let app = XCUIApplication()
        app.launchArguments = ["-DabbleDebugAccessToken", token, "-DabbleServerOverride", testServer,
                               "-DabbleDebugCalendar", "2", "-DabbleDebugDictation", "YES",
                               // The app's own Theme setting: on GitHub's simulators the device
                               // appearance above doesn't take, and both sets came out light.
                               "-appTheme", appearance == .dark ? "night" : "day"]
        app.launch()

        func shot(_ name: String) {
            sleep(2) // let the screen settle
            try? XCUIScreen.main.screenshot().pngRepresentation
                .write(to: URL(fileURLWithPath: "\(dir)/\(prefix)-\(name).png"))
        }
        // Slid away, the pills aren't there for a test to find. (`isHittable` is no help: it says no
        // for pills in plain sight over a scrolled list, though a tap on them works.)
        func isShowing(_ pill: XCUIElement) -> Bool { pill.exists && pill.frame.minY > 40 }
        func journal(_ mode: String) {
            let pill = app.buttons["JournalMode-\(mode)"]
            for _ in 0..<3 where !isShowing(pill) { app.swipeDown() }
            if pill.waitForExistence(timeout: 5) { pill.tap() }
        }

        // Reading down shrinks the tab bar to the current tab: a little way up brings it back.
        func tab(_ name: String) {
            let button = app.tabBars.buttons[name]
            for _ in 0..<3 where !(button.exists && button.isHittable) { app.swipeDown() }
            button.tap()
        }

        XCTAssertTrue(app.tabBars.buttons["Journal"].waitForExistence(timeout: 30), "Signed out?")
        // The first launch is slow on GitHub's simulators, and so is the server's first answer.
        let dots = app.buttons["LastFiveDays"]
        XCTAssertTrue(dots.waitForExistence(timeout: 60), "Today loads")
        sleep(5) // its entries too
        shot("01-today")
        // The last five days in its corner open this month and the year. (A tap on something that
        // isn't there would end the test, and with it the shots after this one.)
        if dots.exists {
            dots.tap()
            XCTAssertTrue(app.staticTexts["YearSoFar"].waitForExistence(timeout: 5), "The dots open the year")
            shot("01-today-month-and-year")
            dots.tap()
        }
        // The prompt, tapped, is in today's entry. With nothing added, Cancel just closes it.
        let prompt = app.buttons["TodayPrompt"]
        if prompt.waitForExistence(timeout: 5) {
            prompt.tap()
            XCTAssertTrue(app.textViews["Entry"].waitForExistence(timeout: 10), "The prompt opens the entry")
            let tip = app.buttons["Continue"]
            if tip.waitForExistence(timeout: 2) { tip.tap() }
            shot("01-today-prompt-tapped")
            app.buttons["Cancel"].tap()
            XCTAssertTrue(app.textViews["Entry"].waitForNonExistence(timeout: 5))
        }

        tab("Journal")
        journal("Entries")
        XCTAssertTrue(app.journalShowing("Journal").waitForExistence(timeout: 10))
        shot("02-journal")
        let atTop = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch.frame.minY
        // Reading down: the current tab at the left, New at the right, and the month's band on top.
        // (A shrunk bar's buttons aren't in what a test can look up, so New is tapped by its place.)
        let new = app.buttons["New Entry"].firstMatch.frame
        app.swipeUp()
        shot("02-journal-reading-down")
        // A little way back up, far from the top: all the tabs are there again.
        app.swipeUp()
        app.swipeUp()
        app.swipeDown(velocity: .slow)
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 3) && app.tabBars.buttons["Today"].isHittable,
                      "Scrolling up opens the tab bar")
        shot("02-journal-back-up")
        // The pill of the view showing scrolls it back to its top: the newest entry, right under
        // the pills and its month.
        app.buttons["JournalMode-Entries"].tap()
        sleep(3)
        let newest = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch
        XCTAssertTrue(newest.exists, "The Entries pill scrolls to the newest entry")
        if newest.exists {
            XCTAssertEqual(newest.frame.minY, atTop, accuracy: 2, "The newest entry is back where it started")
        }
        app.swipeUp()
        app.swipeUp()
        // The shrunk bar's one button brings back the tabs and the pills.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width - new.midX, dy: new.midY)).tap()
        XCTAssertTrue(app.buttons["JournalMode-Stats"].waitForExistence(timeout: 3) && isShowing(app.buttons["JournalMode-Stats"]),
                      "The Journal button brings back the pills")
        shot("02-journal-button-tapped")
        let pills = app.buttons["JournalMode-Stats"].frame
        let months = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "[A-Z][a-z]+ 20[0-9][0-9]")).allElementsBoundByIndex
        XCTAssertTrue(months.contains { $0.frame.minY > pills.maxY - 4 && $0.frame.minY < pills.maxY + 24 },
                      "The month is right under the pills: \(months.map { $0.frame }), \(pills)")
        app.swipeUp()
        // The scroller dragged to its foot stops above New. (Shot at once: it fades when let go.)
        let scrubber = app.otherElements["Timeline scrubber"]
        app.swipeUp()
        XCTAssertTrue(scrubber.waitForExistence(timeout: 5), "The scroller shows while reading")
        if scrubber.exists {
            scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.2, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.97)),
                       withVelocity: .fast, thenHoldForDuration: 0.1)
            try? XCUIScreen.main.screenshot().pngRepresentation
                .write(to: URL(fileURLWithPath: "\(dir)/\(prefix)-02-journal-scrubbed.png"))
            XCTAssertLessThanOrEqual(scrubber.frame.maxY, new.minY, "The scroller's foot is above New")
        }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: new.midX, dy: new.midY)).tap()
        XCTAssertTrue(app.textViews["Entry"].waitForExistence(timeout: 10), "New opens the composer")
        let newTip = app.buttons["Continue"]
        if newTip.waitForExistence(timeout: 2) { newTip.tap() }
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.textViews["Entry"].waitForNonExistence(timeout: 5))
        shot("02-journal-after-new")
        // The month's band opens the filter, with the pills away too. (By its place: the test tools
        // don't count what's under the pills' room as in reach.)
        app.swipeUp()
        app.swipeUp()
        let band = app.pinnedMonth
        XCTAssertTrue(band.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.midX, dy: band.frame.midY)).tap()
        let years = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "JournalFilter-20[0-9][0-9]"))
        XCTAssertTrue(years.firstMatch.waitForExistence(timeout: 5), "The month opens the years")
        shot("02-journal-filter")
        let last = years.allElementsBoundByIndex.last!
        let picked = last.identifier.suffix(4)
        last.tap()
        let chip = app.buttons["JournalFilterChip"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "The chip names the year")
        XCTAssertEqual(chip.label, "Showing \(picked), clear filter")
        XCTAssertTrue(app.pinnedMonth.label.hasSuffix(picked), "Only that year's months: \(app.pinnedMonth.label)")
        XCTAssertTrue(isShowing(app.buttons["JournalMode-Stats"]), "At its top, with the pills")
        shot("02-journal-filtered")
        chip.tap()
        XCTAssertTrue(chip.waitForNonExistence(timeout: 5), "The chip brings back all the entries")
        XCTAssertTrue(newest.waitForExistence(timeout: 5), "From the newest")
        journal("Calendar")
        XCTAssertTrue(app.journalShowing("Calendar").waitForExistence(timeout: 5), "Still the Journal, on its Calendar")
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 3) && app.tabBars.buttons["Today"].isHittable,
                      "Another view of the Journal has the whole tab bar")
        shot("02-journal-calendar")
        journal("Photos")
        shot("02-journal-photos")
        journal("Entries")

        app.openTimelineEntry(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch)
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        shot("03-entry")
        // The three dots: its Actions, over it.
        app.buttons["Entry Actions"].tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5), "The three dots open the Actions")
        shot("03-entry-actions")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap() // close it (above the sheet)
        XCTAssertTrue(app.buttons["Delete"].waitForNonExistence(timeout: 5))
        if app.buttons["Back"].exists { app.buttons["Back"].firstMatch.tap() }

        journal("Stats")
        XCTAssertTrue(app.statTile("Words").waitForExistence(timeout: 10))
        shot("04-stats")
        // A square opens the Journal with only its month.
        let month = app.tapYesterdaysMonthInStats().name
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "The chip names the month")
        XCTAssertEqual(chip.label, "Showing \(month), clear filter")
        shot("04-stats-month-tapped")
        journal("Stats")
        XCTAssertTrue(app.statTile("Words").waitForExistence(timeout: 10))
        app.raiseStats()
        app.raiseStats()
        shot("04-stats-all-years")
        app.swipeDown(); app.swipeDown()
        app.pickStatsYear(Calendar.current.component(.year, from: .now))
        shot("04-stats-year-top")
        app.raiseStats()
        shot("04-stats-year")
        // A tapped dabble.me/rewind link opens that year's Rewind, over Stats.
        // (In January, last year's: the new one has too few entries.)
        let now = Calendar.current.dateComponents([.year, .month], from: .now)
        let year = now.month == 1 ? now.year! - 1 : now.year!
        app.open(URL(string: "https://dabble.me/rewind/\(year)")!)
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 30), "The link opens the Rewind")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Here’s what you wrote down.")).firstMatch
            .waitForExistence(timeout: 60), "The year's cover")
        shot("04-stats-rewind-link")
        if close.exists { close.tap() }
        XCTAssertTrue(app.statTile("Words").waitForExistence(timeout: 10), "Closing it lands on Stats")
        journal("Songs")
        shot("05-songs")
        journal("Entries")

        tab("Search")
        shot("06-search")
        let dates = app.buttons["Any Date"].firstMatch
        if dates.waitForExistence(timeout: 5) {
            dates.tap()
            if app.navigationBars["Dates"].waitForExistence(timeout: 5) {
                app.swipeUp() // To its full height, for the years.
                shot("06-search-dates")
                app.navigationBars["Dates"].buttons["Cancel"].tap()
            }
        }
        // The connector card open, scrolled to its end.
        let chat = app.buttons["Chat with your journal"]
        if chat.waitForExistence(timeout: 5) {
            chat.tap()
            app.swipeUp()
            shot("06-search-chat")
        }
        // A tag's entries, with how many beside Any Date.
        app.swipeDown()
        let tag = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '#'")).firstMatch
        if tag.waitForExistence(timeout: 5) {
            tag.tap()
            _ = app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' matching entr'")).firstMatch.waitForExistence(timeout: 10)
            shot("06-search-results")
        }

        tab("Settings")
        shot("07-settings")
        app.swipeUp()
        shot("07-settings-end")
        // A page inside Settings, with headings, values and notes of its own.
        let dictation = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Dictation'")).firstMatch
        for _ in 0..<2 where !(dictation.exists && dictation.isHittable) { app.swipeDown(velocity: .slow) }
        if dictation.exists, dictation.isHittable {
            dictation.tap()
            shot("07-settings-dictation")
            app.buttons["Back"].firstMatch.tap()
        }

        tab("Journal")
        for _ in 0..<3 where !app.buttons["New Entry"].firstMatch.isHittable { app.swipeDown() }
        app.buttons["New Entry"].firstMatch.tap()
        XCTAssertTrue(app.textViews["Entry"].waitForExistence(timeout: 10))
        let tip = app.buttons["Continue"] // a fresh simulator's "slide to type" tip
        if tip.waitForExistence(timeout: 2) { tip.tap() }
        shot("08-write")
        // Written, today's entry opens, with its dots (no pencil: that's on Today). Then it's deleted from them,
        // so Today is unwritten again for the other appearance's run.
        app.textViews["Entry"].tap()
        app.textViews["Entry"].typeText("A quiet day at home.")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 15), "The new entry opens")
        XCTAssertFalse(app.buttons["Edit Entry"].exists, "The pencil is only on Today")
        shot("08-written-today")
        // Today's pencil, held: the entry's Actions, and letting go doesn't also edit. Open leads back to the entry.
        tab("Today")
        let pencil = app.buttons["Edit Today's Entry"]
        XCTAssertTrue(pencil.waitForExistence(timeout: 10))
        pencil.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 10), "Holding the pencil opens Actions")
        XCTAssertFalse(app.textViews["Entry"].waitForExistence(timeout: 2), "And only that")
        shot("08-today-pencil-held")
        app.buttons["Open"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 15))
        app.buttons["Entry Actions"].tap()
        if app.buttons["Delete"].waitForExistence(timeout: 5) {
            app.buttons["Delete"].tap()
            app.buttons["Hold to Delete"].press(forDuration: 2.6)
            XCTAssertTrue(app.buttons["Entry Actions"].waitForNonExistence(timeout: 15), "Deleted from the dots")
        }

        let arguments = app.launchArguments

        // A search being read, its words as chips over the count, then one that finds nothing:
        // Any Date stays where it was.
        app.terminate()
        app.launchArguments = arguments + ["-DabbleDebugReadingSearch", "YES"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Search"].waitForExistence(timeout: 30))
        app.tabBars.buttons["Search"].tap()
        let field = app.searchFields.firstMatch
        if field.waitForExistence(timeout: 10) {
            field.tap()
            field.typeText("the and\n")
            shot("08-search-reading")
            _ = app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' matching entr'")).firstMatch.waitForExistence(timeout: 25)
            shot("08-search-words")
            app.swipeUp(velocity: .slow) // The month pinned, with an entry passing under it.
            shot("08-search-words-scrolled")
            // As in the Journal, a little way back up opens the shrunk tab bar.
            app.swipeUp()
            app.swipeUp()
            app.swipeDown(velocity: .slow)
            XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 3) && app.tabBars.buttons["Today"].isHittable,
                          "Scrolling up opens the tab bar in Search too")
            shot("08-search-back-up")
            field.tap()
            field.typeText(" zzyzx\n")
            _ = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No Results'")).firstMatch.waitForExistence(timeout: 25)
            shot("08-search-none")
            // The field's own X brings back the page before a search.
            let clear = app.buttons["Clear text"].firstMatch
            if clear.waitForExistence(timeout: 5) {
                clear.tap()
                app.swipeDown()
                shot("08-search-x-cleared")
            }
        }

        // Photos, on stand-ins: the server here has none stored.
        app.terminate()
        app.launchArguments = arguments + ["-DabbleDebugGridPhotos", "YES"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Journal"].waitForExistence(timeout: 30))
        // This month on Today has them in its days too.
        if dots.waitForExistence(timeout: 30) {
            dots.tap()
            XCTAssertTrue(app.staticTexts["YearSoFar"].waitForExistence(timeout: 5))
            sleep(4)
            shot("08-today-month-photos")
        }
        app.tabBars.buttons["Journal"].tap()
        journal("Photos")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo from'")).firstMatch.waitForExistence(timeout: 20))
        sleep(4) // the pictures come in
        shot("08-photos")
        // Down among them, the year stays at the top, first under the Journal's views, then without them.
        let photoYear = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'PhotoYear-'")).firstMatch
        XCTAssertTrue(photoYear.exists, "Photos are under their year")
        app.swipeUp(velocity: .slow)
        sleep(1)
        shot("08-photos-down")
        app.swipeDown(velocity: .slow)
        sleep(1)
        shot("08-photos-back-up")
        // The Calendar's days, on the same stand-ins, and last month's.
        journal("Calendar")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH 'entry with photo'")).firstMatch.waitForExistence(timeout: 20))
        sleep(3)
        shot("08-calendar")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Previous month'")).firstMatch.tap()
        sleep(2)
        shot("08-calendar-last-month")
        journal("Entries")

        // Today with an unpaid renewal: the US App Store's card has a link, the others' doesn't.
        for country in ["USA", "GBR"] {
            app.terminate()
            app.launchArguments = arguments + ["-DabbleDebugStorefront", country, "-DabbleDebugFailedPayment",
                                               "Your PRO payment didn't go through, so PRO ends Friday, December 26 unless it's paid."]
            app.launch()
            XCTAssertTrue(app.staticTexts["FailedPaymentNotice"].waitForExistence(timeout: 30))
            XCTAssertEqual(app.buttons["Update your payment method"].waitForExistence(timeout: 3), country == "USA")
            shot("09-failed-payment-\(country)")
        }
    }

    /// New held in the tab bar: one template starts the entry, from any tab.
    func testNewHeldStartsFromTemplate() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["DABBLE_REVIEW_DIR"], let token = env["DABBLE_TOKEN"] else {
            throw XCTSkip("Set TEST_RUNNER_DABBLE_REVIEW_DIR and TEST_RUNNER_DABBLE_TOKEN")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-DabbleDebugAccessToken", token, "-DabbleServerOverride", testServer,
                               "-DabbleDebugTemplate", "Grateful for", "-appTheme", "day"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Journal"].waitForExistence(timeout: 30))
        for tab in ["Journal", "Search"] {
            app.tabBars.buttons[tab].tap()
            sleep(3)
            app.buttons["New Entry"].firstMatch.press(forDuration: 0.9)
            let editor = app.textViews["Entry"]
            XCTAssertTrue(editor.waitForExistence(timeout: 10), "Held on \(tab), New opens the composer")
            sleep(1)
            XCTAssertTrue((editor.value as? String)?.contains("Grateful for") == true, "On the template: \(editor.value ?? "")")
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/light-10-new-held-\(tab).png"))
            app.buttons["Cancel"].tap()
            if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
            XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.tabBars.buttons[tab].isSelected, "\(tab) is still the tab showing")
        }
    }

    /// No connection: the last month's still there to read, and what's written waits on the phone,
    /// then goes by itself, once, when the app's next open with one.
    func testOffline() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["DABBLE_REVIEW_DIR"], let token = env["DABBLE_TOKEN"] else {
            throw XCTSkip("Set TEST_RUNNER_DABBLE_REVIEW_DIR and TEST_RUNNER_DABBLE_TOKEN")
        }
        let app = XCUIApplication()
        let arguments = ["-DabbleDebugAccessToken", token, "-DabbleServerOverride", testServer, "-appTheme", "day"]
        func shot(_ name: String) {
            sleep(2)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/light-11-offline-\(name).png"))
        }
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(app.buttons["LastFiveDays"].waitForExistence(timeout: 60), "Today loads")
        sleep(8) // the last month is kept
        app.terminate()

        app.launchArguments = arguments + ["-DabbleDebugOffline", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["LastFiveDays"].waitForExistence(timeout: 30), "Today opens offline")
        shot("today")
        app.tabBars.buttons["Journal"].tap()
        shot("journal")
        app.tabBars.buttons["Today"].tap()
        app.buttons["New Entry"].firstMatch.tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        let tip = app.buttons["Continue"]
        if tip.waitForExistence(timeout: 2) { tip.tap() }
        editor.typeText("Written in a tunnel. ")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["SaveNotice"].waitForExistence(timeout: 10), "It says it's kept on the phone")
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        let unsent = app.descendants(matching: .any).matching(identifier: "UnsentEntry").firstMatch
        XCTAssertTrue(unsent.waitForExistence(timeout: 5), "It waits on Today")
        shot("saved")
        app.terminate()

        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(app.buttons["LastFiveDays"].waitForExistence(timeout: 60))
        XCTAssertTrue(unsent.waitForNonExistence(timeout: 20), "It's been sent")
        let written = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Written in a tunnel")).firstMatch
        XCTAssertTrue(written.waitForExistence(timeout: 20), "And is in today's entry")
        shot("sent")
    }
}
