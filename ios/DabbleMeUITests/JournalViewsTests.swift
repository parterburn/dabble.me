import XCTest

/// Journal's List / Stats / Photos views, the Search hashtag cloud, and list formatting,
/// against a local server with the demo account (rails ios:demo_account).
final class JournalViewsTests: XCTestCase {
    var token: String!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let token = ProcessInfo.processInfo.environment["DABBLE_TOKEN"] else {
            throw XCTSkip("Needs a local server and TEST_RUNNER_DABBLE_TOKEN (rails ios:demo_account)")
        }
        self.token = token
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-DabbleDebugAccessToken", token, "-DabbleServerOverride", testServer] + extra
        app.launch()
        return app
    }

    private func snap(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["DABBLE_DEBUG_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    private func tab(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.tabBars.buttons[name].exists ? app.tabBars.buttons[name] : app.buttons[name].firstMatch
    }

    /// Picks one of the Journal's views from the pills at the top (by their identifiers, not
    /// the tab bar's buttons of the same name). `current` is the one showing.
    private func switchJournal(_ app: XCUIApplication, from current: String, to mode: String) {
        let pill = ["Journal": "Entries"][mode] ?? mode
        let item = app.buttons["JournalMode-\(pill)"]
        // (Scrolled down, the pills are hidden: back up to them.)
        for _ in 0..<3 where !item.isHittable { app.swipeDown() }
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        item.tap()
    }

    /// A tap on a held photo's preview opens its entry (in the Photos grid).
    func testTappingAPreviewOpensItsEntry() throws {
        let app = launch()
        tab(app, "Journal").tap()
        switchJournal(app, from: "Journal", to: "Photos")
        let photo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo from")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        photo.press(forDuration: 1.2)
        XCTAssertTrue(app.entryPreview.waitForExistence(timeout: 10))
        sleep(1)
        snap("photo-held")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap() // on the preview
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10), "The entry opens")
        snap("photo-preview-tapped")
    }

    /// Tapping the Journal tab again, from another of the Journal's views, is the way back to the
    /// list; on the list, it's back to the top.
    func testJournalTabLeadsBackToTheList() throws {
        let app = launch()
        tab(app, "Journal").tap()
        var current = "Journal"
        for mode in ["Stats", "Photos", "Songs"] {
            switchJournal(app, from: current, to: mode)
            XCTAssertTrue(app.journalShowing(mode).waitForExistence(timeout: 5))
            tab(app, "Journal").tap()
            XCTAssertTrue(app.journalShowing("Journal").waitForExistence(timeout: 5), "The tab leads back from \(mode)")
            current = "Journal"
        }
        let newest = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to")).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 10))
        app.swipeUp()
        app.swipeUp()
        XCTAssertFalse(newest.isHittable, "Scrolled away from the top")
        // Reading down hid the tab bar: a little way up brings it back.
        let journalTab = tab(app, "Journal")
        for _ in 0..<3 where !journalTab.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.55)))
            sleep(1)
        }
        XCTAssertFalse(newest.isHittable, "Still away from the top")
        journalTab.tap()
        sleep(2)
        XCTAssertTrue(newest.isHittable, "A tap on the tab is back to the top")
    }

    func testJournalStatsAndPhotos() throws {
        // The default square size, whatever an earlier run pinched it to (the tap below is measured).
        let app = launch(["-stats.heatmapZoom", "13"])
        let journal = tab(app, "Journal")
        XCTAssertTrue(journal.waitForExistence(timeout: 15))
        journal.tap()

        switchJournal(app, from: "Journal", to: "Stats")
        XCTAssertTrue(app.statTile("Words").waitForExistence(timeout: 10))
        app.pickStatsYear(Calendar.current.component(.year, from: .now))
        XCTAssertTrue(app.staticTexts["Entries per Month"].exists)
        sleep(1)
        snap("journal-stats")

        // The year: tapping yesterday's square (the demo always wrote yesterday) opens its entries
        // in the drawer, every time. Today is at its weekday's row (Sunday on top), so yesterday is
        // the row above, or the bottom of the column before on a Sunday.
        let heatmap = app.otherElements["Writing days in \(Calendar.current.component(.year, from: .now))"]
        XCTAssertTrue(heatmap.waitForExistence(timeout: 5))
        app.raiseStats()
        let pitch: CGFloat = 13 + 3, monthRow: CGFloat = 2 + 16 + 4
        let todayRow = Calendar(identifier: .gregorian).component(.weekday, from: .now) - 1
        // Today's column is up to four weeks from the right edge: the year's days to come follow it.
        let calendar = Calendar(identifier: .gregorian)
        let sunday = calendar.date(byAdding: .day, value: -todayRow, to: calendar.startOfDay(for: .now))!
        let yearEnd = calendar.date(from: DateComponents(year: calendar.component(.year, from: .now), month: 12, day: 31))!
        let ahead = min(4, (calendar.dateComponents([.day], from: sunday, to: yearEnd).day ?? 0) / 7)
        let (column, row) = todayRow == 0 ? (ahead + 1, 6) : (ahead, todayRow - 1)
        let yesterday = CGVector(dx: heatmap.frame.width - 6.5 - CGFloat(column) * pitch,
                                 dy: monthRow + CGFloat(row) * pitch + 6.5)
        // A written day opens its entry in full, and Back returns to Stats.
        for attempt in 1...3 {
            heatmap.coordinate(withNormalizedOffset: .zero).withOffset(yesterday).tap()
            XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10), "The day's entry opens (try \(attempt))")
            if attempt == 1 {
                sleep(1)
                snap("stats-day-entry")
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.journalShowing("Stats").waitForExistence(timeout: 5), "Back is back to Stats")
        }

        // Pinch out for bigger squares (kept for next time), then back. Up the page first, so the
        // pinch's fingers stay clear of the tab bar under the heatmap.
        let middle = heatmap.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -160)))
        heatmap.pinch(withScale: 2, velocity: 1)
        sleep(1)
        snap("stats-heatmap-zoomed")
        heatmap.pinch(withScale: 0.5, velocity: -1)

        app.swipeUp()
        // At the bottom: where to take sentiment analysis, with a prompt to copy.
        if !app.staticTexts["Sentiment analysis"].waitForExistence(timeout: 3) { app.swipeUp() }
        snap("journal-stats-2")
        XCTAssertTrue(app.staticTexts["Sentiment analysis"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Copy Prompt"].exists)
        app.swipeDown()
        app.swipeDown()

        switchJournal(app, from: "Stats", to: "Photos")
        let photo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo from'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        sleep(2)
        snap("journal-photos")
        photo.tap()
        XCTAssertTrue(app.journalShowing("Photos").waitForExistence(timeout: 5) || app.navigationBars.buttons.firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()

        switchJournal(app, from: "Photos", to: "Journal")
        XCTAssertTrue(app.journalShowing("Journal").waitForExistence(timeout: 5))
    }

    func testSearchHashtagCloud() throws {
        let app = launch()
        let search = tab(app, "Search")
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        search.tap()
        XCTAssertTrue(app.staticTexts["Your tags"].waitForExistence(timeout: 10))
        snap("search-cloud")
        // Jump to a Day is here too: it opens the calendar of written days.
        app.buttons["Jump to a Day"].tap()
        XCTAssertTrue(app.staticTexts["Jump to a Day"].waitForExistence(timeout: 5))
        app.buttons["Close"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Chat with your journal")).firstMatch.waitForExistence(timeout: 5),
                      "A pointer to the Claude/ChatGPT connector")
        let tag = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '#'")).firstMatch
        XCTAssertTrue(tag.exists)
        tag.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'entries' OR label ENDSWITH 'entry'")).firstMatch.waitForExistence(timeout: 10))
        // The search field stays at the top while the results scroll.
        app.swipeUp()
        app.swipeUp()
        XCTAssertTrue(app.searchFields.firstMatch.isHittable)
        snap("search-sticky")
        // With a search submitted (keyboard gone, search still active), tapping Search again
        // still focuses the field.
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText("trail\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        tab(app, "Search").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Search tab focuses the field with a search showing")
    }

    /// Lists hang in the editor; PRO gets on-device hashtag suggestions (when Apple Intelligence is available).
    func testComposerListsAndSuggestions() throws {
        let app = launch()
        if app.buttons["Write Today's Entry"].waitForExistence(timeout: 15) {
            app.buttons["Write Today's Entry"].tap()
        } else {
            tab(app, "Journal").tap()
            app.buttons["New Entry"].tap()
        }
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        editor.typeText("Hiked the Mist Trail at Yosemite with Sam before sunrise. Things to remember:\n- The rainbow in the spray halfway up the trail, which lasted much longer than either of us expected\nCold sandwiches at the top")
        sleep(1)
        snap("compose-lists")
        // "- " became a bullet, and Return continued the list.
        let text = editor.value as? String ?? ""
        XCTAssertTrue(text.contains("• The rainbow"), text)
        XCTAssertTrue(text.contains("• Cold sandwiches"), text)
        XCTAssertTrue(app.buttons["Bold"].exists, "Bold is always in the bar")
        XCTAssertFalse(app.toolbars.buttons["Dictate"].exists, "Dictation is the keyboard's own")

        // The row: suggestions for what's written come by themselves (where Apple Intelligence
        // is on), then recent tags. No Suggest button, and no alert when nothing fits.
        app.buttons["Hashtags"].tap()
        XCTAssertFalse(app.buttons["Suggest Hashtags"].exists)
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '#'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 60))
        XCTAssertTrue(app.descendants(matching: .any)["Suggesting hashtags"].waitForNonExistence(timeout: 60))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        snap("compose-hashtags")
        chip.tap()
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// An entry's Actions has Share: its words, and its photo when it has one, to iOS's share
    /// sheet (to be read aloud by Accessibility Reader, copied, printed, sent…).
    func testShareOpensTheShareSheet() throws {
        let app = launch()
        tab(app, "Journal").tap()
        // An entry with words and a photo.
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        app.openTimelineEntry(row)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.2)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.2)))
        let share = app.buttons["Share"]
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        XCTAssertLessThan(share.frame.minY, app.buttons["Delete"].frame.minY, "Above Delete")
        snap("actions-share")
        share.tap()
        // iOS's share sheet: two things to share, the words and the photo.
        let sheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 20), "The share sheet opens")
        sleep(2)
        snap("share-sheet")
    }

    /// Bold is always in the bar. With words selected the bar is theirs alone: Bold, Italic,
    /// Underline and Link, and no photos, hashtags or prompts until the selection's let go.
    func testTheBarIsTheSelectionsWhileWordsAreSelected() throws {
        let app = launch()
        let editor = openComposer(app)
        editor.typeText("A slow evening.")
        XCTAssertTrue(app.buttons["Bold"].exists, "Nothing's selected: Bold, for what's typed next")
        XCTAssertFalse(app.buttons["Italic"].exists)
        XCTAssertFalse(app.buttons["Underline"].exists)
        XCTAssertFalse(app.buttons["Link"].exists)
        XCTAssertTrue(app.buttons["Hashtags"].exists)
        XCTAssertTrue(app.buttons["Prompt"].exists)
        // Select a word.
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 30)).doubleTap()
        XCTAssertTrue(app.buttons["Italic"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Bold"].exists)
        XCTAssertTrue(app.buttons["Underline"].exists)
        XCTAssertTrue(app.buttons["Link"].exists)
        XCTAssertFalse(app.buttons["Hashtags"].exists, "Not for a selection")
        XCTAssertFalse(app.buttons["Prompt"].exists)
        snap("format-with-selection")
        app.buttons["Bold"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard stays up")
        sleep(1)
        XCTAssertTrue(app.buttons["Bold"].isSelected, "Lit: the selected word is bold now")
        snap("format-bold-lit")
        // The cursor put somewhere, with nothing selected: the bar's as it was.
        editor.typeText(" ")
        XCTAssertTrue(app.buttons["Italic"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Link"].exists)
        XCTAssertTrue(app.buttons["Hashtags"].exists)
        app.buttons["Cancel"].tap()
        app.buttons["Discard"].tap()
    }

    private func openComposer(_ app: XCUIApplication) -> XCUIElement {
        if app.buttons["Write Today's Entry"].waitForExistence(timeout: 15) {
            app.buttons["Write Today's Entry"].tap()
        } else {
            tab(app, "Journal").tap()
            app.buttons["New Entry"].tap()
        }
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        if app.buttons["Start Over"].waitForExistence(timeout: 2) { app.buttons["Start Over"].tap() }
        return editor
    }

    /// The hashtag row's "Auto Tag", at its left: the words in the entry that are the
    /// writer's hashtags, tagged in one go. Only while there are some.
    func testHashtagRowAddsTheMatchedOnes() throws {
        let app = launch(["-tips.shown.tag", "NO"])
        let editor = openComposer(app)
        editor.typeText("Went hiking and did some cooking after.")
        app.buttons["Hashtags"].tap()
        let add = app.buttons["Auto Tag"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        let hiking = app.buttons["#hiking"]
        XCTAssertTrue(hiking.exists)
        XCTAssertFalse(app.buttons["Insert"].exists)
        // At the left of the row, before the matched tags, which stay where they are while
        // suggestions are looked for and when they come.
        XCTAssertLessThan(add.frame.maxX, hiking.frame.minX)
        let place = hiking.frame.minX
        snap("hashtags-add-matched")
        sleep(6)
        XCTAssertEqual(hiking.frame.minX, place, accuracy: 1, "The matched tags don't move")
        snap("hashtags-add-matched-settled")
        add.tap()
        let tip = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "touch and hold the tag button")).firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 5))
        app.buttons["OK"].tap()
        // Tagged where they're written, and nothing added at the end.
        XCTAssertEqual(editor.value as? String, "Went #hiking and did some #cooking after.")
        XCTAssertTrue(add.waitForNonExistence(timeout: 5), "Nothing left to match")
        // Held, without the row: the same.
        app.buttons["Hashtags"].tap() // closes the row
        editor.typeText(" Some travel soon.")
        app.buttons["Hashtags"].press(forDuration: 0.9)
        XCTAssertTrue(app.staticTexts["Tagged #travel"].waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "Went #hiking and did some #cooking after. Some #travel soon.")
        app.buttons["Cancel"].tap()
        app.buttons["Discard"].tap()
    }

    /// With a template (Settings → Entry Templates), the empty page has a tray over the bar with
    /// its name, headings and a +: a tap puts it in, and the tray goes
    /// once there's writing. It steps aside while the lightbulb row is open.
    func testTheTemplateIsOfferedOnTheEmptyPage() throws {
        let app = launch(["-DabbleDebugTemplate", "What went well today?"])
        let editor = openComposer(app)
        let use = app.buttons["Use My Template"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        snap("template-tray")
        use.tap()
        XCTAssertEqual(editor.value as? String, "What went well today?")
        XCTAssertTrue(use.waitForNonExistence(timeout: 2), "Gone once there's writing")

        // Not in the lightbulb row.
        app.buttons["Prompt"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Writing ideas")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(use.exists)
        app.buttons["Prompt"].tap()

        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// Today's Write button held, with a template: the entry starts from it. A tap writes a
    /// blank one, as ever.
    func testHoldingWriteStartsFromTheTemplate() throws {
        let app = launch(["-DabbleDebugTemplate", "What went well today?"])
        let write = app.buttons["Write Today's Entry"]
        XCTAssertTrue(write.waitForExistence(timeout: 15))
        write.press(forDuration: 0.9)
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        if app.buttons["Start Over"].waitForExistence(timeout: 2) { app.buttons["Start Over"].tap() }
        XCTAssertEqual(editor.value as? String, "What went well today?")
        XCTAssertFalse(app.buttons["Save"].isEnabled, "Nothing of the writer's own to save yet")
        snap("today-held-write")
        // It's in already: nothing offers it again.
        app.buttons["Prompt"].tap()
        XCTAssertTrue(app.staticTexts["AskMeQuestion"].waitForExistence(timeout: 60))
        XCTAssertFalse(app.buttons["Use My Template"].exists)
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        // A tap: a blank entry.
        write.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String ?? "", "")
        app.buttons["Cancel"].tap()
    }

    /// New held in the tab bar with several templates: the list opens above it, over its middle,
    /// and the one picked starts the entry. (With one, see `ReviewScreensTests`.)
    func testHoldingNewOffersTheTemplatesAboveIt() throws {
        let app = launch(["-DabbleDebugTemplate", "Morning|Evening"])
        let new = app.buttons["New Entry"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 15))
        for shrunk in [false, true] {
            if shrunk {
                tab(app, "Journal").tap()
                XCTAssertTrue(app.pinnedMonth.waitForExistence(timeout: 15))
                app.swipeUp()
                sleep(1)
            }
            let place = new.frame
            new.press(forDuration: 0.9)
            XCTAssertTrue(app.staticTexts["Start from a Template"].waitForExistence(timeout: 5))
            sleep(1)
            let list = app.popovers.firstMatch.frame
            XCTAssertEqual(list.maxY, place.minY, accuracy: 6, "Its arrow comes down to New")
            XCTAssertTrue((list.minX...list.maxX).contains(place.midX), "Over New: \(list), \(place)")
            snap("new-held-templates\(shrunk ? "-shrunk" : "")")
            if !shrunk { app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.12)).tap() }
            if !shrunk { XCTAssertTrue(app.staticTexts["Start from a Template"].waitForNonExistence(timeout: 5)) }
        }
        app.buttons["Evening"].firstMatch.tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "Evening")
        app.buttons["Cancel"].tap()
    }

    /// The "Start New Entries with It" setting is gone: one left on by an earlier build doesn't
    /// put the template in a new entry, or on Today in place of the prompt. The empty page shows it.
    func testAnOldAutoTemplateSettingDoesNothing() throws {
        let app = launch(["-DabbleDebugTemplate", "What went well today?", "-template.auto", "YES"])
        XCTAssertTrue(app.buttons["Write Today's Entry"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["TodayTemplate"].exists)
        let editor = openComposer(app)
        XCTAssertEqual(editor.value as? String ?? "", "")
        XCTAssertTrue(app.buttons["Use My Template"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
    }

    /// Settings → Entry Templates → New Template: named, written like an entry, kept as it's
    /// typed (blank lines and empty list items too: they're where the writing goes).
    func testWritingATemplateInSettings() throws {
        let app = launch()
        tab(app, "Settings").tap()
        let row = app.buttons["Entry Templates"]
        for _ in 0..<4 where !row.exists || !row.isHittable { app.swipeUp() }
        row.tap()
        app.buttons["New Template"].tap()
        let name = app.textFields["Template Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("UI Test Template")
        let editor = app.textViews["Entry"]
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        editor.typeText("One Win\n- ")
        XCTAssertTrue(app.buttons["Format"].exists, "Format is always there in a template")
        snap("template-settings")
        // Back: it's in the list. In again: as it was typed, the empty list item included.
        app.navigationBars.buttons.firstMatch.tap()
        let saved = app.buttons.containing(NSPredicate(format: "label CONTAINS 'UI Test Template'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        snap("template-list")
        saved.tap()
        XCTAssertEqual(app.textViews["Entry"].value as? String, "One Win\n• ")
        // Then deleted, so no other test starts with it.
        app.navigationBars.buttons.firstMatch.tap()
        saved.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertFalse(saved.waitForExistence(timeout: 2))
    }

    /// The bar's microphone: recorded, then written in at the cursor once Done is tapped, with the
    /// cleanup's ums and correction taken out. (A made-up recording here: the simulator has no
    /// transcriber.)
    func testSpeakingAnEntry() throws {
        let app = launch(["-DabbleDebugDictation", "YES"])
        if app.buttons["Write Today's Entry"].waitForExistence(timeout: 15) {
            app.buttons["Write Today's Entry"].tap()
        } else {
            tab(app, "Journal").tap()
            app.buttons["New Entry"].tap()
        }
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        if app.buttons["Start Over"].exists { app.buttons["Start Over"].tap() }
        editor.typeText("A slow evening.")
        app.buttons["Speak Your Entry"].tap()
        // An X to drop it on the left, Done on the right.
        XCTAssertTrue(app.buttons["Cancel Recording"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Done"].exists)
        sleep(1)
        snap("compose-dictation")
        // Nothing goes in while it's said.
        XCTAssertFalse((editor.value as? String ?? "").contains("river"))
        app.buttons["Done"].tap()
        // After what was typed, spaced as if typed, and without the "um".
        let heard = NSPredicate(format: "value CONTAINS %@", "A slow evening. We walked along the river after")
        wait(for: [expectation(for: heard, evaluatedWith: editor)], timeout: 15)
        XCTAssertFalse((editor.value as? String ?? "").contains("um,"))
        XCTAssertTrue(app.buttons["Speak Your Entry"].waitForExistence(timeout: 5))
        snap("compose-dictation-done")
        // The X drops a recording: nothing more goes in.
        let before = editor.value as? String ?? ""
        app.buttons["Speak Your Entry"].tap()
        XCTAssertTrue(app.buttons["Cancel Recording"].waitForExistence(timeout: 5))
        app.buttons["Cancel Recording"].tap()
        XCTAssertTrue(app.buttons["Speak Your Entry"].waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertEqual(editor.value as? String ?? "", before)
        app.buttons["Cancel"].tap()
        app.buttons["Discard"].tap()
    }

    func testTodayPromptEntrySummaryAndSettings() throws {
        let app = launch()
        // With Apple Intelligence on, Today writes its own prompt (no button to ask for one).
        XCTAssertTrue(app.staticTexts["On This Day"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Prompt from My Recent Entries"].exists)
        let another = app.buttons["Another Prompt"]
        if another.waitForExistence(timeout: 60) {
            snap("today-ai-prompt")
            another.tap()
            XCTAssertTrue(another.waitForExistence(timeout: 60))
        } else {
            print("AI_UNAVAILABLE_OR_ENTRY_WRITTEN")
        }

        tab(app, "Journal").tap()
        let firstEntry = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch
        XCTAssertTrue(firstEntry.waitForExistence(timeout: 10))
        app.openTimelineEntry(firstEntry)
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        sleep(1)
        snap("entry-lists")
        // The title is the date; tapping it shows how long ago it was, and back.
        let title = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", ", 2026")).firstMatch
        XCTAssertTrue(title.exists)
        title.tap()
        sleep(1)
        snap("entry-relative-date")
        title.tap()
        // The entry's Actions: a swipe left on its card.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.2)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.2)))
        let reflect = app.buttons["Reflection"]
        if reflect.waitForExistence(timeout: 3) {
            reflect.tap()
            XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5), "The reflection's sheet opens right away")
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Written on this device")).firstMatch.waitForExistence(timeout: 90))
            snap("entry-reflection")
            app.buttons["Close"].tap()
        } else {
            app.tap() // close the menu
        }

        // Tapping Search again focuses the search field.
        tab(app, "Search").tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10))
        tab(app, "Search").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let close = app.buttons.matching(NSPredicate(format: "label IN {'Close', 'Cancel'}")).firstMatch
        XCTAssertTrue(close.exists)
        close.tap()

        tab(app, "Settings").tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Account'")).firstMatch.waitForExistence(timeout: 5))
        snap("settings-top")
        app.swipeUp()
        snap("settings-privacy")
    }

    private func pullUp(_ app: XCUIApplication) {
        let scroll = app.scrollViews.firstMatch
        scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            .press(forDuration: 0.05, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
    }

    /// Tapping a #hashtag in an entry opened from search results goes back to the results for it.
    func testHashtagFromSearchResultEntry() throws {
        let app = launch()
        tab(app, "Search").tap()
        XCTAssertTrue(app.buttons["#hiking"].waitForExistence(timeout: 10))
        app.buttons["#hiking"].tap()
        let yosemite = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch
        XCTAssertTrue(yosemite.waitForExistence(timeout: 10))
        app.openTimelineEntry(yosemite)
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        let tag = app.links["#hiking"].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        tag.tap()
        XCTAssertTrue(app.staticTexts["2 matching entries"].waitForExistence(timeout: 10))
        // Results sit under sticky month headers, like the Journal.
        let month = Calendar.current.date(byAdding: .day, value: -1, to: .now)!.formatted(.dateTime.month(.wide).year())
        XCTAssertTrue(app.staticTexts[month].exists, "A month header over the results")
        XCTAssertFalse(app.buttons["Entry Actions"].exists, "The entry should close to show the results")
    }

    /// A long entry's preview says "Show more" and a tap expands it in place (the month header
    /// stays); a short one, or an expanded one, opens on a tap. Swipe left to Open, right for
    /// Actions; on the entry, swiping left shows its actions.
    func testTimelineExpandSwipeAndEntryActions() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let long = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch
        XCTAssertTrue(long.waitForExistence(timeout: 10))
        let collapsed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Finally made it to Yosemite", "Show more")).firstMatch
        XCTAssertTrue(collapsed.exists, "A long entry's preview says Show more")
        long.tapRowText()
        XCTAssertTrue(collapsed.waitForNonExistence(timeout: 5), "Tapping it expands it in place")
        XCTAssertFalse(app.buttons["Entry Actions"].exists, "Expanding doesn't open it")
        let month = Calendar.current.date(byAdding: .day, value: -1, to: .now)!.formatted(.dateTime.month(.wide).year())
        XCTAssertTrue(app.staticTexts[month].exists, "The sticky header stays the month")
        sleep(1)
        snap("timeline-expanded")

        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Big presentation went well")).firstMatch
        app.scrollTo(row)
        // Swipe left: Actions, with Edit (and the entry's tags). There's no right swipe.
        row.swipeRow(left: false)
        XCTAssertFalse(app.buttons["Actions"].waitForExistence(timeout: 2), "Nothing on a right swipe")
        row.swipeRow(left: true)
        // A long swipe opens the sheet straight away; a shorter one shows the Actions button.
        if app.buttons["Actions"].waitForExistence(timeout: 2) { app.buttons["Actions"].tap() }
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10))
        // From a list the sheet starts with Open (the entry in full), above the rest.
        XCTAssertTrue(app.buttons["Open"].exists)
        XCTAssertLessThan(app.buttons["Open"].frame.minY, app.buttons["Edit"].frame.minY)
        XCTAssertTrue(app.buttons.matching(identifier: "ActionsSheetTag").matching(NSPredicate(format: "label == %@", "work")).firstMatch.exists, "The entry's tags are in the Actions sheet")
        snap("timeline-actions-sheet")
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.textViews["Entry"].waitForExistence(timeout: 10))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.textViews["Entry"].waitForNonExistence(timeout: 10))

        row.swipeLeft()
        app.buttons["Actions"].tap()
        let reflect = app.buttons["Reflection"]
        if reflect.waitForExistence(timeout: 10) {
            snap("timeline-actions-reflect")
            reflect.tap()
            XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 90))
            app.buttons["Close"].tap()
        }

        // Open, from the sheet, is the entry in full.
        row.swipeLeft()
        app.buttons["Actions"].tap()
        XCTAssertTrue(app.buttons["Open"].waitForExistence(timeout: 10))
        app.buttons["Open"].tap()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.2)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.2)))
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5), "Swiping left on the entry shows its actions")
        XCTAssertFalse(app.buttons["Open"].exists, "It's open already: no Open here")
        snap("entry-swipe-actions")
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.textViews["Entry"].waitForExistence(timeout: 10))
        app.buttons["Cancel"].tap()
    }

    /// Long-press an entry to preview it; long-press a dated #hashtag to see how old it was.
    func testLongPressPreviewAndHashtagAge() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Biscuit has discovered")).firstMatch
        // Text and a photo: the preview shows the whole entry, not a truncated start.
        let yosemite = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch
        XCTAssertTrue(yosemite.waitForExistence(timeout: 10))
        yosemite.press(forDuration: 1.2)
        XCTAssertTrue(app.entryPreview.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Open"].exists, "No Open in the menu: a tap on the preview opens it")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Sam singing badly")).firstMatch.exists,
                      "The preview shows the entry's text, not just the start")
        sleep(1)
        snap("preview-yosemite")
        // Tapping the preview grows it into the entry.
        // The preview sits just above its menu.
        let menuTop = app.buttons.matching(NSPredicate(format: "label IN %@", ["Reflection", "Edit", "More"]))
            .allElementsBoundByIndex.map { $0.frame.minY }.min() ?? app.buttons["More"].frame.minY
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.midX, dy: menuTop - 150)).tap()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10), "Tapping the preview opens the entry")
        XCTAssertTrue(app.buttons["More"].waitForNonExistence(timeout: 5))
        sleep(1)
        snap("preview-opened")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(1)

        app.scrollTo(row)
        row.press(forDuration: 1.2)
        let preview = app.entryPreview
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        sleep(1)
        snap("entry-preview")
        app.tapEntryPreview()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))

        let chip = app.buttons["Biscuit"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.press(forDuration: 1.2)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "since entry")).firstMatch.waitForExistence(timeout: 5))
        snap("hashtag-age")
    }

    /// With no hashtags yet, suggestions aren't limited to (an empty) vocabulary. Needs a PRO
    /// With nothing on this date in past years and no earlier entries, Today shows Rewind with
    /// a nudge to write. TEST_RUNNER_DABBLE_EMPTY_TOKEN (an account with no past entries).
    func testThrowbackNudgeWithoutPastEntries() throws {
        guard let empty = ProcessInfo.processInfo.environment["DABBLE_EMPTY_TOKEN"] else {
            throw XCTSkip("Set TEST_RUNNER_DABBLE_EMPTY_TOKEN to an account with no entries")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-DabbleDebugAccessToken", empty, "-DabbleServerOverride", testServer]
        app.launch()
        XCTAssertTrue(app.staticTexts["Rewind"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["On This Day"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "This is where your past entries come back")).firstMatch.exists)
        snap("today-throwback-empty")
    }

    /// account with no entries: TEST_RUNNER_DABBLE_EMPTY_TOKEN.
    func testHashtagSuggestionsForNewWriter() throws {
        guard let empty = ProcessInfo.processInfo.environment["DABBLE_EMPTY_TOKEN"] else {
            throw XCTSkip("Set TEST_RUNNER_DABBLE_EMPTY_TOKEN to a PRO account with no hashtags")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-DabbleDebugAccessToken", empty, "-DabbleServerOverride", testServer]
        app.launch()
        let write = app.buttons["Write Today's Entry"]
        XCTAssertTrue(write.waitForExistence(timeout: 15))
        write.tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        editor.typeText("Took the kids to the climbing gym after school. Maya made it to the top of the blue wall.")
        // No hashtags yet: opening the row suggests some for this entry, the people it names among them.
        app.buttons["Hashtags"].tap()
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '#'")).firstMatch
        let found = chip.waitForExistence(timeout: 60)
        XCTAssertTrue(app.descendants(matching: .any)["Suggesting hashtags"].waitForNonExistence(timeout: 60))
        snap("hashtags-new-writer")
        XCTAssertTrue(found, "no suggestions")
        XCTAssertTrue(app.buttons["#Maya"].exists, "The person named is suggested")
        XCTAssertLessThanOrEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '#'")).count, 5)
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))

        tab(app, "Settings").tap()
        if !app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Account'")).firstMatch.waitForExistence(timeout: 5) { tab(app, "Settings").tap() }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Account'")).firstMatch.waitForExistence(timeout: 10))
        print("PLAN_LINK=\(app.links.matching(NSPredicate(format: "label CONTAINS 'Plan'")).firstMatch.exists)")
        snap("settings-plan")
    }

    /// On This Day cards preview like entries elsewhere: the whole entry, not just the card's excerpt.
    func testOnThisDayPreview() throws {
        let app = launch()
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Bruges!")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        card.press(forDuration: 1.2)
        XCTAssertTrue(app.entryPreview.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Open"].exists)
        sleep(2)
        snap("today-preview")
    }

    /// Today's AI prompt treats earlier entries as earlier (EMPTY token account seeded with a
    /// "yesterday" basketball entry). Prints each prompt for review.
    func testAIPromptKeepsPastInThePast() throws {
        guard let token = ProcessInfo.processInfo.environment["DABBLE_EMPTY_TOKEN"] else { throw XCTSkip("Needs TEST_RUNNER_DABBLE_EMPTY_TOKEN") }
        let app = XCUIApplication()
        app.launchArguments = ["-DabbleDebugAccessToken", token, "-DabbleServerOverride", testServer]
        app.launch()
        let another = app.buttons["Another Prompt"]
        guard another.waitForExistence(timeout: 60) else { throw XCTSkip("Apple Intelligence isn't available here") }
        for round in 0..<4 {
            let prompt = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '?'")).firstMatch
            print("PROMPT\(round)=\(prompt.label)")
            another.tap()
            sleep(1)
            XCTAssertTrue(another.waitForExistence(timeout: 60))
        }
        snap("ai-prompt-dated")
    }

    /// Tapping Journal again from Stats (or deep in the list) goes back to the list's newest entry.
    func testJournalTabRetapReturnsToTopOfList() throws {
        let app = launch()
        tab(app, "Journal").tap()
        switchJournal(app, from: "Journal", to: "Stats")
        XCTAssertTrue(app.statTile("Words").waitForExistence(timeout: 10))
        tab(app, "Journal").tap()
        let newest = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 10))
        XCTAssertFalse(app.statTile("Words").exists)

        app.swipeUp(); app.swipeUp(); app.swipeUp()
        XCTAssertFalse(newest.isHittable)
        // Reading down shrinks the tab bar to the tab's own button at the left (from iOS 27, and not in
        // the elements XCTest sees). A tap on that opens the bar, and the next goes to the top.
        if #available(iOS 27.0, *), !app.tabBars.buttons["Journal"].exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 1)).withOffset(CGVector(dx: 52, dy: -52)).tap()
            XCTAssertTrue(app.tabBars.buttons["Journal"].waitForExistence(timeout: 5), "The first tap opens the tab bar")
            XCTAssertFalse(newest.isHittable, "And the list stays where it was")
        }
        tab(app, "Journal").tap()
        sleep(1)
        XCTAssertTrue(newest.isHittable, "Back at the top")
    }

    /// A swipe in from an edge of the Journal. `x` is how far in from that edge it starts.
    private func swipeIn(_ app: XCUIApplication, fromRight: Bool, startingAt x: CGFloat = 10, by distance: CGFloat = 230) {
        let width = app.frame.width
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: fromRight ? width - x : x, dy: 420))
        start.press(forDuration: 0.03, thenDragTo: start.withOffset(CGVector(dx: fromRight ? -distance : distance, dy: 0)))
    }

    /// The Journal's edge swipe (a trial: `JournalEdgeSwipe`): in from the right edge for the next
    /// view, in from the left for the one before.
    func testSwipingInFromAnEdgeChangesTheView() throws {
        let app = launch()
        tab(app, "Journal").tap()
        XCTAssertTrue(app.pinnedMonth.waitForExistence(timeout: 15))
        func shows(_ view: String) -> Bool {
            app.buttons.matching(NSPredicate(format: "identifier == %@ AND selected == YES", "JournalMode-\(view)")).firstMatch.waitForExistence(timeout: 5)
        }
        swipeIn(app, fromRight: false)
        XCTAssertTrue(shows("Entries"), "Nothing before the first")
        swipeIn(app, fromRight: true)
        XCTAssertTrue(shows("Calendar"), "In from the right: the next view")
        swipeIn(app, fromRight: true)
        XCTAssertTrue(shows("Photos"))
        swipeIn(app, fromRight: false)
        XCTAssertTrue(shows("Calendar"), "In from the left: the one before")
        swipeIn(app, fromRight: false)
        XCTAssertTrue(shows("Entries"))
    }

    /// Past the edge a swipe is still the entry's own, and an open entry's edge is still Back.
    func testTheEdgeSwipeLeavesActionsAndBackAlone() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Slow Saturday")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        swipeIn(app, fromRight: true, startingAt: 30)
        // (A long swipe opens the sheet straight away.)
        if app.buttons["Actions"].waitForExistence(timeout: 2) { app.buttons["Actions"].tap() }
        XCTAssertTrue(app.buttons["Open"].waitForExistence(timeout: 5), "Actions, not the next view")
        app.buttons["Open"].tap()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        sleep(1)
        swipeIn(app, fromRight: false, startingAt: 1, by: 330)
        XCTAssertTrue(app.buttons["Entry Actions"].waitForNonExistence(timeout: 5), "Back from the entry")
        XCTAssertTrue(app.buttons["JournalMode-Entries"].isSelected, "To the view it was opened from")
    }

    /// On This Day rows show dated #tags (how old Biscuit was) above the photo, like the Journal's.
    func testOnThisDayShowsDatedTags() throws {
        let app = launch()
        // Below the fold under the photo memories: scroll down to it.
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Bruges!")).firstMatch.waitForExistence(timeout: 15))
        let memory = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Biscuit ate the carrot nose")).firstMatch
        app.scrollTo(memory)
        XCTAssertTrue(memory.exists)
        let pill = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Biscuit")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "The memory shows its dated tag")
        snap("on-this-day-dated-tag")
    }

    /// Pulling down on an entry asks Apple Intelligence for a reflection.
    func testPullDownOnEntryReflects() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch
        app.openTimelineEntry(row)
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        let scroll = app.scrollViews.firstMatch
        scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            .press(forDuration: 0.05, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        guard app.buttons["Close"].waitForExistence(timeout: 5) else {
            throw XCTSkip("Apple Intelligence isn't available here")
        }
        // The sheet opens first, reflecting inside it, then the text arrives.
        XCTAssertTrue(app.navigationBars["Reflection"].exists || app.staticTexts["Reflection"].exists)
        XCTAssertTrue(app.staticTexts["Generating…"].exists, "The sheet shows it's reflecting")
        snap("pull-reflecting")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Written on this device")).firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(app.staticTexts["Generating…"].exists)
        snap("pull-reflection")
        app.buttons["Close"].tap()
    }

    /// After a reflection, answering its question starts a short chat (on the device): a reply
    /// streams in, the note says it isn't saved, and reopening starts fresh.
    func testReflectionChat() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch
        app.openTimelineEntry(row)
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        func pullForReflection() {
            let scroll = app.scrollViews.firstMatch
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
                .press(forDuration: 0.05, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        }
        pullForReflection()
        guard app.buttons["Close"].waitForExistence(timeout: 5) else { throw XCTSkip("Apple Intelligence isn't available here") }
        let written = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Written on this device")).firstMatch
        XCTAssertTrue(written.waitForExistence(timeout: 90))

        let field = app.textFields["ReflectionReply"].exists ? app.textFields["ReflectionReply"] : app.textViews["ReflectionReply"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "A field to answer the reflection")
        field.tap()
        field.typeText("Honestly the sunrise on the trail was the best part.")
        app.buttons["Send"].tap()
        sleep(1)
        XCTAssertFalse((field.value as? String ?? "").contains("sunrise"), "Sending clears the field")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard stays up for the next reply")
        sleep(3)
        XCTAssertFalse((field.value as? String ?? "").contains("sunrise"), "And it stays cleared")
        // A shake while the reflection is up leaves it there (no random memory in its place).
        XCUIDevice.shared.system.open(URL(string: "me.dabble.app:/shake")!) // Debug stand-in for a shake
        XCTAssertFalse(app.staticTexts["A Random Memory"].waitForExistence(timeout: 3), "A shake doesn't replace the reflection")
        XCTAssertTrue(app.buttons["Send"].exists)
        let reply = app.descendants(matching: .any).matching(identifier: "ReflectionChatReply").firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 90), "Apple Intelligence replies")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "not saved anywhere")).firstMatch.exists)
        sleep(2)
        snap("reflection-chat")

        // After the first answer: an offer to sum it up and add it to the entry.
        let sumUp = app.buttons["Sum Up & Add to Entry"]
        XCTAssertTrue(sumUp.waitForExistence(timeout: 10), "It offers to add a summary to the entry")
        sumUp.tap()
        let summary = app.staticTexts["ReflectionSummary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 60), "A summary to look over first")
        let summed = summary.label
        snap("reflection-summary")
        sleep(1) // the buttons fade in with the summary
        app.buttons["Add to Entry"].tap()
        if !app.staticTexts["Added to this day's entry."].waitForExistence(timeout: 15) { snap("reflection-add-failed") }
        XCTAssertTrue(app.staticTexts["Added to this day's entry."].waitForExistence(timeout: 1))
        app.buttons["Close"].tap()
        let added = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@",
                                                                         String(summed.prefix(30)), String(summed.prefix(30)))).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 10), "The summary is in the entry")
        app.swipeUp()
        snap("entry-with-reflection")
        app.swipeDown() // back to the top, where pulling down asks for a reflection
        sleep(1)

        pullForReflection()
        XCTAssertTrue(written.waitForExistence(timeout: 90))
        XCTAssertFalse(reply.exists, "The chat isn't kept: reopening starts fresh")
        app.buttons["Close"].tap()
    }

    /// Prompt (the sparkles) while writing: always there; on an empty page it offers a way in from
    /// recent entries, and once there's writing it asks about that. Add puts it in the entry.
    func testPromptWhileWriting() throws {
        let app = launch()
        tab(app, "Journal").tap()
        app.buttons["New Entry"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        let tip = app.buttons["Continue"]
        if tip.waitForExistence(timeout: 2) { tip.tap() }
        // A draft left by an earlier run comes back: start from a blank page.
        if app.buttons["Start Over"].exists { app.buttons["Start Over"].tap(); editor.tap() }
        // On an empty page: a prompt from recent entries, to get started.
        let prompt = app.buttons["Prompt"]
        guard prompt.waitForExistence(timeout: 5) else { throw XCTSkip("Apple Intelligence isn't available here") }
        prompt.tap()
        XCTAssertTrue(app.staticTexts["AskMeQuestion"].waitForExistence(timeout: 60), "A prompt to start with")
        snap("prompt-empty")
        prompt.tap() // close it
        editor.tap()
        editor.typeText("Took Biscuit to the lake this morning. He chased the ducks and then fell asleep in the car on the way home.")
        // No random memory over the composer, even with the keyboard down.
        app.swipeDown()
        XCUIDevice.shared.system.open(URL(string: "me.dabble.app:/shake")!) // Debug stand-in for a shake
        XCTAssertFalse(app.staticTexts["A Random Memory"].waitForExistence(timeout: 3), "No random memory while writing")
        XCTAssertTrue(editor.exists)
        editor.tap()
        prompt.tap()
        let question = app.staticTexts["AskMeQuestion"]
        // "Generating prompt…" while it works (it can be quick enough to miss).
        XCTAssertTrue(app.staticTexts["Generating prompt…"].waitForExistence(timeout: 5) || question.exists)
        XCTAssertTrue(question.waitForExistence(timeout: 60), "Prompt asks a question")
        let asked = question.label
        XCTAssertTrue(asked.hasSuffix("?"), "It's a question: \(asked)")
        snap("prompt-row")
        app.staticTexts["AskMeQuestion"].tap() // the row itself puts it in
        XCTAssertTrue((editor.value as? String ?? "").contains(asked), "Add puts the question in the entry")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// From Today: an entry's reflection closes with a pull down (Today's pull to reset doesn't
    /// leak into its sheets or entry pages).
    func testPullDownClosesReflectionFromToday() throws {
        let app = launch()
        let memory = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Bruges!")).firstMatch
        XCTAssertTrue(memory.waitForExistence(timeout: 15))
        app.openTimelineEntry(memory)
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        let scroll = app.scrollViews.firstMatch
        scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            .press(forDuration: 0.05, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        guard app.buttons["Close"].waitForExistence(timeout: 5) else {
            throw XCTSkip("Apple Intelligence isn't available here")
        }
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Written on this device")).firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(app.activityIndicators.firstMatch.exists, "No refresh spinner on the entry")
        // Pull down on the reflection's text (the sheet opens half height, its text near the bottom).
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)),
                   withVelocity: .fast, thenHoldForDuration: 0)
        snap("reflection-after-pull")
        XCTAssertTrue(app.buttons["Close"].waitForNonExistence(timeout: 5), "Pulling down closes the reflection")
    }

    private func openDailyEmail(_ app: XCUIApplication) {
        tab(app, "Settings").tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Email'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        for _ in 0..<3 where !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.buttons["Monday"].waitForExistence(timeout: 10))
    }

    private func pickTimeZone(_ app: XCUIApplication, _ name: String) {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Time Zone'")).firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(name)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Time Zone' AND label CONTAINS %@", name)).firstMatch.waitForExistence(timeout: 10))
    }

    private func pickHour(_ app: XCUIApplication, _ prefix: String, _ meridiem: String) {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Time,'")).firstMatch.tap()
        // iOS writes "7:00 AM" with a narrow no-break space before AM.
        let option = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", prefix, meridiem)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 3))
        option.tap()
        sleep(1)
    }

    /// Settings → Reminders → Daily Email: days, hour and time zone save to the account (PRO demo).
    func testEmailScheduleSaves() throws {
        var app = launch()
        openDailyEmail(app)
        let wasOn = (app.buttons["Monday"].value as? String) == "On"
        app.buttons["Monday"].tap()
        pickHour(app, "7:00", "PM") // the menu opens around the current 8 PM
        pickTimeZone(app, "Hawaii")
        sleep(1)
        snap("email-schedule")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Email' AND label CONTAINS '7:00'")).firstMatch.waitForExistence(timeout: 5))
        snap("email-schedule-row")

        // Saved on the server: a fresh launch shows the same.
        app.terminate()
        app = launch()
        openDailyEmail(app)
        XCTAssertEqual((app.buttons["Monday"].value as? String) == "On", !wasOn)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '7:00' AND label CONTAINS 'PM'")).firstMatch.exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Hawaii'")).firstMatch.exists)

        // Put the demo account back (its time zone is the journal's "today" for other tests).
        app.buttons["Monday"].tap()
        pickHour(app, "8:00", "PM")
        pickTimeZone(app, "Mountain")
    }

    /// Whether a past entry itself shows is each place's own switch, on its own page: the
    /// email's off (an email stays in an inbox) leaves the push reminder's and the widget's.
    func testPastEntrySwitchesAreSeparate() throws {
        let app = launch()
        tab(app, "Settings").tap()
        let emailRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Email'")).firstMatch
        let pushRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Push'")).firstMatch
        let widgetRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Home Screen Widget'")).firstMatch
        XCTAssertTrue(emailRow.waitForExistence(timeout: 10))
        let show = app.switches["Include Past Entry"]
        let pushShow = app.switches["Show Entry Previews"]
        func set(_ toggle: XCUIElement, _ on: Bool) {
            if (toggle.value as? String == "1") != on { toggle.switches.firstMatch.tap() }
        }
        // The email's off.
        emailRow.tap()
        XCTAssertTrue(show.waitForExistence(timeout: 5))
        set(show, false)
        sleep(2)
        snap("email-show-past-entry")
        app.buttons["Back"].firstMatch.tap()

        // The push reminder's is its own, and still on.
        pushRow.tap()
        let pushSwitch = app.switches["Push Notifications"]
        XCTAssertTrue(pushSwitch.waitForExistence(timeout: 5))
        let pushWasOn = pushSwitch.value as? String == "1"
        if !pushWasOn {
            pushSwitch.switches.firstMatch.tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
            if allow.waitForExistence(timeout: 3) { allow.tap() }
        }
        if pushShow.waitForExistence(timeout: 5) {
            XCTAssertEqual(pushShow.value as? String, "1", "The push reminder keeps its own")
            snap("push-show-past-entry")
        }
        if !pushWasOn, pushSwitch.value as? String == "1" { pushSwitch.switches.firstMatch.tap() }
        app.buttons["Back"].firstMatch.tap()

        // And a widget on Rewind still looks back.
        widgetRow.tap()
        XCTAssertTrue(app.staticTexts["Rewind"].waitForExistence(timeout: 5))
        app.staticTexts["Rewind"].tap()
        let count = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "from this day")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 10), "Rewind still looks back with the email's past entry off")
        app.staticTexts["A Prompt for You"].tap() // back to the default
        app.buttons["Back"].firstMatch.tap()

        // Put the demo account back.
        emailRow.tap()
        XCTAssertTrue(show.waitForExistence(timeout: 5))
        set(show, true)
        sleep(2)
    }

    /// Settings → Calendars: the phone's calendars, each with a switch, for the composer's lightbulb.
    func testCalendarsSettingsListsThePhonesCalendars() throws {
        let app = launch()
        tab(app, "Settings").tap()
        let row = app.buttons["Calendars"]
        for _ in 0..<4 where !row.exists { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.navigationBars["Calendars"].waitForExistence(timeout: 5))
        let first = app.switches.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5), "The simulator has a calendar (given access: see the iOS README)")
        sleep(1)
        snap("settings-calendars")
        let was = first.value as? String
        first.switches.firstMatch.tap()
        XCTAssertNotEqual(first.value as? String, was)
        first.switches.firstMatch.tap() // as it was
    }

    /// Settings → Reminders → Past Entries: the filters push, email and the widget share (words
    /// that leave entries out, and entries over a year old), there whichever switches are on.
    func testPastEntriesForNotifications() throws {
        let app = launch()
        tab(app, "Settings").tap()
        // Reminders: Push and Email, each to a page of its own, then Past Entry Filters under them.
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Past Entry Filters'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let push = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Push'")).firstMatch
        let email = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Email'")).firstMatch
        XCTAssertTrue(push.exists && email.exists)
        XCTAssertLessThan(push.frame.minY, email.frame.minY)
        XCTAssertLessThan(email.frame.minY, row.frame.minY, "Under Email")
        snap("settings-reminders")
        row.tap()
        XCTAssertTrue(app.switches["Limit Entries to the Past Year"].waitForExistence(timeout: 5), "The demo account has entries over a year old")
        // (Assumes the demo account starts with no words left out.)
        let words = app.textFields["Add a word, like work"]
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        words.tap()
        words.typeText("waffles\n")
        let leftOut = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "1 entry is left out of the past entries in push notifications, emails and the widget.")).firstMatch
        XCTAssertTrue(leftOut.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["waffles"].exists, "The word is a chip")
        snap("past-entries")
        // (Whether each shows the entry itself is on its own page, not here.)
        XCTAssertFalse(app.switches["Include Past Entry"].exists)

        // Put the demo account back: the chip's ×.
        app.buttons["Remove waffles"].tap()
        XCTAssertTrue(leftOut.waitForNonExistence(timeout: 10))
        // The row says what's left out; the email's page has its own switch for showing one.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Email'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Email Notifications"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["Include Past Entry"].waitForExistence(timeout: 5))
    }

    /// Settings → Manage Hashtags: dated tags, adding one by name, and removing it.
    func testManageHashtags() throws {
        let app = launch()
        tab(app, "Settings").tap()
        app.buttons["Manage Hashtags"].tap()
        XCTAssertTrue(app.staticTexts["#Biscuit"].waitForExistence(timeout: 10), "The demo's dated #Biscuit")
        snap("manage-hashtags")
        app.buttons["Another Hashtag…"].tap()
        let name = app.textFields["Hashtag"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Leo")
        app.buttons["Add"].tap()
        let leo = app.staticTexts["#Leo"]
        XCTAssertTrue(leo.waitForExistence(timeout: 10))
        // Swipe to remove.
        app.cells.containing(.staticText, identifier: "#Leo").firstMatch.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertTrue(leo.waitForNonExistence(timeout: 10))
    }

    /// Pulling down far enough resets a tab: expanded entries collapse (Journal and Search).
    func testPullToResetCollapsesEntries() throws {
        let app = launch()
        func pullDown(_ list: XCUIElement) {
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
            start.press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        }
        // A long entry's preview says "Show more"; expanded, it doesn't.
        let collapsed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Finally made it to Yosemite", "Show more")).firstMatch
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch

        tab(app, "Journal").tap()
        XCTAssertTrue(collapsed.waitForExistence(timeout: 10))
        row.tapRowText()
        XCTAssertTrue(collapsed.waitForNonExistence(timeout: 5), "Expanded")
        pullDown(app.collectionViews.firstMatch)
        XCTAssertTrue(collapsed.waitForExistence(timeout: 10), "Pulling down collapses it")

        tab(app, "Search").tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Yosemite\n")
        let result = row
        XCTAssertTrue(collapsed.waitForExistence(timeout: 10))
        result.tapRowText()
        XCTAssertTrue(collapsed.waitForNonExistence(timeout: 5), "Expanded in the results")
        pullDown(app.collectionViews.firstMatch)
        XCTAssertTrue(collapsed.waitForExistence(timeout: 10), "Pulling down collapses it")
        XCTAssertTrue(result.exists, "The results stay")
    }

    /// Quick date changes save in order, and the last pick wins, even going back to the original
    /// date (which used to be skipped, leaving the earlier change saved).
    func testTagDateRapidChangesKeepTheLastPick() throws {
        // The demo dates #Biscuit 3 years and 5 months back.
        let original = Calendar.current.date(byAdding: DateComponents(year: -3, month: -5), to: .now)!
        let step = Calendar.current.component(.day, from: original) <= 26 ? 1 : -1
        func day(_ offset: Int) -> String {
            Calendar.current.date(byAdding: .day, value: offset * step, to: original)!.formatted(.dateTime.weekday(.wide).month(.wide).day())
        }
        func openBiscuit(_ app: XCUIApplication) -> XCUIElement {
            tab(app, "Settings").tap()
            app.buttons["Manage Hashtags"].tap()
            let cell = app.cells.containing(.staticText, identifier: "#Biscuit").firstMatch
            XCTAssertTrue(cell.waitForExistence(timeout: 10))
            return cell.buttons.firstMatch
        }

        // Slow saves, so the picks overlap requests still in flight.
        var app = launch(["-DabbleDebugSlowWrites", "2500"])
        openBiscuit(app).tap()
        XCTAssertTrue(app.buttons[day(1)].waitForExistence(timeout: 5))
        app.buttons[day(1)].tap()
        app.buttons[day(2)].tap()
        app.buttons[day(0)].tap()
        app.buttons["Done"].tap()
        sleep(10) // let the saves finish

        app.terminate()
        app = launch()
        let picker = openBiscuit(app)
        let shown = original.formatted(.dateTime.month(.abbreviated).day().year())
        XCTAssertTrue(picker.label.contains(shown) || (picker.value as? String ?? "").contains(shown),
                      "Expected \(shown), got \(picker.label) \(picker.value ?? "")")
    }

    /// Settings → Theme: the text size and font change entry text across the app, not just
    /// an open entry.
    func testAccessibilitySettingsApplyToTimeline() throws {
        let app = launch()
        func accessibility(_ change: () -> Void) {
            tab(app, "Settings").tap()
            let link = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Theme")).firstMatch
            for _ in 0..<5 where !link.isHittable { app.collectionViews.firstMatch.swipeUp() }
            link.tap()
            change()
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        func setSize(_ label: String) {
            // The slider's stops: Smallest, Smaller, Default, Larger, Largest.
            let stops = ["Smallest": 0.0, "Default": 0.5, "Largest": 1.0]
            app.sliders["Entry Text Size"].adjust(toNormalizedSliderPosition: stops[label]!)
        }
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Ran 5 miles without stopping")).firstMatch
        accessibility { setSize("Smallest") }
        tab(app, "Journal").tap()
        app.scrollTo(row)
        let small = row.frame.width * row.frame.height

        accessibility {
            setSize("Largest")
            app.buttons["Sans Serif"].tap()
            app.buttons["Dark"].tap()
            snap("accessibility-settings")
        }
        tab(app, "Journal").tap()
        app.scrollTo(row)
        // (Smallest to largest is 0.92× to 1.24×: the row takes up clearly more room.)
        XCTAssertGreaterThan(row.frame.width * row.frame.height, small * 1.15, "The timeline's text is larger")
        snap("accessibility-timeline")

        accessibility { // back to the defaults for other runs
            setSize("Default")
            app.buttons["Serif"].tap()
            app.buttons["Auto"].tap()
        }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Theme", "Auto")).firstMatch.waitForExistence(timeout: 5))
    }

    /// A web address written into an entry is a link.
    /// Long-pressing a row's preview offers More, which opens its Actions sheet; long-pressing
    /// an entry's Edit button does the same (a tap still edits).
    func testMoreActionsFromPreviewAndEditButton() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Biscuit has discovered")).firstMatch
        app.scrollTo(row)
        row.press(forDuration: 1.2)
        let more = app.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "The preview's menu has More")
        snap("preview-more")
        more.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 10), "More opens the Actions sheet")
        XCTAssertTrue(app.buttons.matching(identifier: "ActionsSheetTag").firstMatch.exists, "with the entry's tags as pills")
        snap("actions-pills")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap() // close it (above the sheet)
        XCTAssertTrue(app.buttons["Delete"].waitForNonExistence(timeout: 5))

        app.openTimelineEntry(row)
        let dots = app.buttons["Entry Actions"]
        XCTAssertTrue(dots.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Edit Entry"].exists, "The pencil is only on Today")
        snap("entry-dots")
        dots.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5), "The three dots open the Actions sheet")
        XCTAssertFalse(app.buttons["Open"].exists, "It's open already")
        snap("entry-dots-actions")
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.textViews["Entry"].waitForExistence(timeout: 10), "Edit goes into editing")
        app.buttons["Cancel"].tap()
    }

    func testURLsInEntriesAreLinks() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "The Overstory")).firstMatch
        app.scrollTo(row, maxSwipes: 20) // a few months back
        app.openTimelineEntry(row)
        let link = app.links.matching(NSPredicate(format: "label CONTAINS %@", "goodreads.com")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10), "The web address is a link")
        snap("entry-url-link")
    }

    /// An easter egg: at the bottom of Today, keep pulling up and let go for a random memory.
    func testPullUpAtBottomOfTodayShowsRandomMemory() throws {
        let app = launch()
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        for _ in 0..<6 { list.swipeUp(velocity: .fast) }
        sleep(1)
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.staticTexts["A Random Memory"].waitForExistence(timeout: 10))
        snap("pull-up-random-memory")
        // Another at the foot picks again; the round button by the X opens the entry in full.
        XCTAssertTrue(app.buttons["Another"].waitForExistence(timeout: 5))
        app.buttons["Another"].tap()
        XCTAssertTrue(app.staticTexts["A Random Memory"].exists)
        sleep(1)
        app.buttons["Open"].tap()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10), "Open goes to the entry in the Journal")
    }

    /// Stats opens on all the years, a row of months for each. Picking one at the top turns the
    /// tiles, the grid, the months and the hashtags to it. A month held in the bars is named in full.
    func testStatsFollowTheYearPicked() throws {
        let app = launch(["-stats.heatmapZoom", "13"])
        tab(app, "Journal").tap()
        switchJournal(app, from: "Journal", to: "Stats")
        let thisYear = Calendar.current.component(.year, from: .now)
        XCTAssertTrue(app.statsYearPicked(nil).waitForExistence(timeout: 10), "All the years to begin with")
        XCTAssertTrue(app.staticTexts["Days of the Week"].waitForExistence(timeout: 10))
        // Its row in the grid reads as the year's entries, and a tap turns Stats to it.
        let row = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier == '' AND value CONTAINS ' entries. '", String(thisYear))).firstMatch
        XCTAssertTrue((row.value as? String)?.contains(" entries. ") == true, "\(row.value ?? "")")
        app.raiseStats()
        snap("stats-all-years")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
        let picked = app.statsYearPicked(thisYear)
        XCTAssertTrue(picked.waitForExistence(timeout: 10))
        func bringUp(_ element: XCUIElement) {
            for _ in 0..<6 where !(element.exists && element.isHittable && element.frame.minY < 520) { app.swipeUp(velocity: .slow) }
        }
        bringUp(app.staticTexts["Entries per Month"])
        sleep(1)
        snap("stats-year-section")

        // A month held: its name in full under the bars (seen in the screenshot, taken mid-hold).
        let bars = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Entries per month")).firstMatch
        XCTAssertTrue(bars.waitForExistence(timeout: 5))
        let named = expectation(description: "The month is named while it's held")
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) {
            if app.staticTexts.matching(identifier: "StatsSelectedMonth").firstMatch.exists { named.fulfill() }
            self.snap("stats-month-held")
        }
        bars.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.5)).press(forDuration: 3)
        wait(for: [named], timeout: 5)

        // Last year: the demo wrote once, about Bruges (#travel).
        app.swipeDown(); app.swipeDown()
        XCTAssertEqual(app.buttons["StatsYear-\(thisYear - 1)"].firstMatch.value as? String, "1 entry")
        app.pickStatsYear(thisYear - 1)
        XCTAssertTrue(app.statTile("Longest Streak").waitForExistence(timeout: 10), "The tiles are the year's")
        XCTAssertEqual(app.statTile("Entry").label, "1, Entry")
        XCTAssertFalse(app.buttons["StatsRewind"].exists, "Too few entries for a Rewind")
        sleep(1)
        snap("stats-last-year-top")
        let summary = app.staticTexts.matching(identifier: "StatsYearSummary").firstMatch
        XCTAssertTrue(app.staticTexts.matching(identifier: "StatsYearSummary").matching(NSPredicate(format: "label BEGINSWITH %@", "1 entry")).firstMatch.waitForExistence(timeout: 10),
                      "The year's own count: \(summary.label)")
        let hashtags = app.staticTexts["Top Hashtags in \(thisYear - 1)"]
        bringUp(hashtags)
        XCTAssertTrue(hashtags.waitForExistence(timeout: 10), "The hashtags are the year's")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "#travel, 1 ")).firstMatch.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "#hiking")).firstMatch.exists)
        snap("stats-last-year")
    }

    /// A day held down in the year's grid: its entry in a preview with Open, or, for a day gone by
    /// without one, "Nothing written on this day." with Write Entry (the composer, on that day).
    func testHoldingADayInTheGridShowsItOrOffersToWriteIt() throws {
        let app = launch(["-stats.heatmapZoom", "13"])
        tab(app, "Journal").tap()
        switchJournal(app, from: "Journal", to: "Stats")
        let calendar = Calendar(identifier: .gregorian)
        app.pickStatsYear(calendar.component(.year, from: .now))
        let heatmap = app.otherElements["Writing days in \(calendar.component(.year, from: .now))"]
        XCTAssertTrue(heatmap.waitForExistence(timeout: 10))
        app.raiseStats()
        // Where a day `back` days ago sits: today's column is up to four weeks from the right edge.
        func square(daysAgo back: Int) -> XCUICoordinate {
            let pitch: CGFloat = 13 + 3, monthRow: CGFloat = 2 + 16 + 4
            let today = calendar.startOfDay(for: .now)
            let day = calendar.date(byAdding: .day, value: -back, to: today)!
            func sunday(_ date: Date) -> Date { calendar.date(byAdding: .day, value: -(calendar.component(.weekday, from: date) - 1), to: date)! }
            let yearEnd = calendar.date(from: DateComponents(year: calendar.component(.year, from: .now), month: 12, day: 31))!
            let ahead = min(4, (calendar.dateComponents([.day], from: sunday(today), to: yearEnd).day ?? 0) / 7)
            let column = ahead + (calendar.dateComponents([.day], from: sunday(day), to: sunday(today)).day ?? 0) / 7
            let row = calendar.component(.weekday, from: day) - 1
            return heatmap.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: heatmap.frame.width - 6.5 - CGFloat(column) * pitch, dy: monthRow + CGFloat(row) * pitch + 6.5))
        }
        // Yesterday (always written): the entry, previewed as the Journal previews one.
        square(daysAgo: 1).press(forDuration: 1.2)
        XCTAssertTrue(app.entryPreview.waitForExistence(timeout: 10), "A written day is previewed")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to")).firstMatch.waitForExistence(timeout: 10),
                      "Yesterday's entry is previewed")
        sleep(1)
        snap("stats-day-held")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap() // away from it: closes it
        XCTAssertTrue(app.entryPreview.waitForNonExistence(timeout: 5))
        sleep(1)

        // Held again, and the preview itself tapped: the day's entry opens, as Open opens it.
        square(daysAgo: 1).press(forDuration: 1.2)
        let previewed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to")).firstMatch
        XCTAssertTrue(previewed.waitForExistence(timeout: 10))
        sleep(1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32)).tap() // the preview's text
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10), "A tap on the preview opens the day's entry")
        snap("stats-day-preview-tapped")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.journalShowing("Stats").waitForExistence(timeout: 5), "Back is back to Stats")
        sleep(1)

        // Eleven days ago: nothing written.
        square(daysAgo: 11).press(forDuration: 1.2)
        let write = app.buttons["Write Entry"]
        XCTAssertTrue(write.waitForExistence(timeout: 5), "A day without an entry offers one")
        XCTAssertTrue(app.staticTexts["Nothing written on this day."].exists)
        sleep(1)
        snap("stats-day-write")
        let day = calendar.date(byAdding: .day, value: -11, to: .now)!
        write.tap()
        XCTAssertTrue(app.textViews["Entry"].waitForExistence(timeout: 10), "The composer opens")
        let date = day.formatted(.dateTime.month(.wide).day().year())
        XCTAssertTrue((app.buttons["Entry date"].value as? String)?.contains(date) == true, "On that day: \(date)")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// A web address pasted over selected words links them, instead of replacing them.
    func testPastingAnAddressOverSelectedTextLinksIt() throws {
        UIPasteboard.general.string = "https://example.com/trail"
        let app = launch()
        tab(app, "Journal").tap()
        app.buttons["New Entry"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        if app.buttons["Start Over"].exists { app.buttons["Start Over"].tap() } // a draft from an earlier run
        editor.typeText("Trailhead")
        editor.doubleTap() // selects the word
        let paste = app.menuItems["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        let allow = app.alerts.buttons["Allow Paste"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        sleep(1)
        snap("compose-paste-link")
        XCTAssertEqual(editor.value as? String, "Trailhead", "The word stays; the address isn't pasted in as text")
        // (The word's link shows in the screenshot: the editor doesn't offer its links to the tests.)
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// A web address pasted by itself goes in as a link: its row opens when it's tapped.
    func testPastingAnAddressLinksIt() throws {
        UIPasteboard.general.string = "https://example.com/trail"
        let app = launch()
        let editor = openComposer(app)
        editor.typeText("See ")
        // The menu at the cursor.
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 30)).tap()
        let paste = app.menuItems["Paste"]
        if !paste.waitForExistence(timeout: 3) { editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 30)).tap() }
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        let allow = app.alerts.buttons["Allow Paste"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        sleep(1)
        XCTAssertEqual(editor.value as? String, "See https://example.com/trail")
        // What's typed after it isn't part of the link.
        editor.typeText(" soon")
        XCTAssertEqual(editor.value as? String, "See https://example.com/trail soon")
        snap("compose-pasted-link")
        // It's a link: a tap on it opens its row, with its address.
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 150, dy: 30)).tap()
        let address = app.textFields["Link address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5), "Tapping the pasted address opens its link row")
        XCTAssertEqual(address.value as? String, "https://example.com/trail")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// Settings → Email is a switch, like Push: off hides its days and time (and the row says Off);
    /// back on, the days it had are back.
    func testEmailNotificationsSwitch() throws {
        let app = launch()
        tab(app, "Settings").tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Email'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        snap("settings-sections")
        row.tap()
        let email = app.switches["Email Notifications"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        XCTAssertEqual(email.value as? String, "1", "The demo's email is on (Sundays)")
        XCTAssertEqual(app.buttons["Sunday"].value as? String, "On")
        snap("email-on")
        email.switches.firstMatch.tap()
        XCTAssertTrue(app.buttons["Sunday"].waitForNonExistence(timeout: 5), "Off: no days or time")
        snap("email-off")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Email' AND label CONTAINS 'Off'")).firstMatch.waitForExistence(timeout: 10))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Email'")).firstMatch.tap()
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        email.switches.firstMatch.tap()
        XCTAssertTrue(app.buttons["Sunday"].waitForExistence(timeout: 5), "On again")
        XCTAssertEqual(app.buttons["Sunday"].value as? String, "On", "With the day it had")
        XCTAssertEqual(app.buttons["Monday"].value as? String, "Off")
    }

    /// The photo viewer's Photos button goes to the Journal's grid of photos; a swipe to the right
    /// on an entry's song player goes to the Playlist.
    func testPhotoViewerAndSongPlayerLeadToTheirViews() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Last farmers market")).firstMatch
        app.scrollTo(row)
        app.openTimelineEntry(row)
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        snap("entry-back-arrow")
        app.buttons["The Killers – Mr. Brightside"].tap()
        let player = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Spotify player, ")).firstMatch
        XCTAssertTrue(player.waitForExistence(timeout: 10))
        player.swipeRight()
        XCTAssertTrue(app.buttons["The Weeknd – Blinding Lights"].waitForExistence(timeout: 10), "The Playlist")
        XCTAssertTrue(app.journalShowing("Songs").exists)
        snap("journal-title-menu")

        switchJournal(app, from: "Songs", to: "Journal")
        app.scrollTo(row)
        app.openTimelineEntry(row)
        let photo = app.buttons["Entry photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        sleep(2)
        photo.tap()
        let photos = app.buttons["Photos"]
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5))
        XCTAssertTrue(photos.waitForExistence(timeout: 5))
        sleep(1)
        snap("photo-viewer")
        photos.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo from'")).firstMatch.waitForExistence(timeout: 10), "The photo grid")
    }

    /// Jump to a Day's calendar: a written day opens its entry in full, and a day without an
    /// entry opens the composer on it. An open entry's date, held, brings the calendar up again.
    func testCalendarOpensWrittenDaysAndWritesOnEmptyOnes() throws {
        let app = launch()
        tab(app, "Search").tap()
        app.buttons["Jump to a Day"].tap()
        let now = Date.now, calendar = Calendar.current
        XCTAssertTrue(app.buttons["Previous Month"].waitForExistence(timeout: 10), "The calendar opens")
        XCTAssertFalse(app.buttons["Next Month"].isEnabled, "Nothing after this month")
        sleep(1)
        snap("calendar")
        // Turned back a couple of months, the header's Today button brings this one back.
        app.buttons["Previous Month"].tap()
        app.buttons["Previous Month"].tap()
        XCTAssertTrue(app.buttons["Next Month"].isEnabled)
        app.buttons["Go to Today"].tap()
        sleep(1)
        XCTAssertFalse(app.buttons["Next Month"].isEnabled, "Back on this month")
        snap("calendar-today-button")
        // The demo journal has yesterday's entry and none three days ago; both are in this
        // month from the 4th on.
        guard calendar.component(.day, from: now) > 3 else { return }
        func day(_ back: Int) -> (label: String, cell: XCUIElement) {
            let label = calendar.date(byAdding: .day, value: -back, to: now)!.formatted(.dateTime.month(.wide).day())
            return (label, app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch)
        }
        day(1).cell.tap()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10), "A written day opens its entry")
        XCTAssertTrue(app.staticTexts["Jump to a Day"].waitForNonExistence(timeout: 5), "No drawer in between")
        let title = app.buttons[calendar.date(byAdding: .day, value: -1, to: now)!.formatted(.dateTime.weekday(.wide).month(.wide).day().year())]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "It's yesterday's")
        title.press(forDuration: 1.0)
        XCTAssertTrue(app.staticTexts["Jump to a Day"].waitForExistence(timeout: 5), "Held, the date opens the calendar")
        let empty = day(3)
        XCTAssertTrue(empty.cell.waitForExistence(timeout: 10), "The calendar again")
        empty.cell.tap()
        let date = app.buttons["Entry date"]
        XCTAssertTrue(date.waitForExistence(timeout: 10), "A day without an entry opens the composer")
        XCTAssertTrue((date.value as? String)?.contains(empty.label) == true, "Dated \(empty.label): \(date.value ?? "")")
        snap("calendar-empty-day")
    }

    /// The Journal's Calendar: the arrows turn the month, a filled day opens its entry with Back to
    /// the same month, an empty one opens the composer, and the month can be read in Entries.
    func testJournalCalendar() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let pill = app.buttons["JournalMode-Calendar"]
        XCTAssertTrue(pill.waitForExistence(timeout: 20))
        pill.tap()
        let title = app.buttons["CalendarMonth"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let thisMonth = title.label
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Previous month'")).firstMatch.tap()
        sleep(1)
        XCTAssertNotEqual(title.label, thisMonth, "The month turns")
        let month = title.label
        sleep(1)
        snap("journal-calendar")
        /// The days in view (the months either side are there too, off screen).
        func day(written: Bool) -> XCUIElement? {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'CalendarDay-'")).allElementsBoundByIndex.first {
                $0.label.contains("entry") == written && $0.isEnabled && $0.frame.minX >= 0 && $0.frame.maxX <= app.frame.width
            }
        }
        try XCTUnwrap(day(written: true), "The demo journal has entries last month").tap()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10), "A filled day opens its entry")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, month, "Back to the same month")
        if let empty = day(written: false) {
            empty.tap()
            XCTAssertTrue(app.textViews["Entry"].waitForExistence(timeout: 10), "An empty day opens the composer")
            let tip = app.buttons["Continue"]
            if tip.waitForExistence(timeout: 2) { tip.tap() }
            app.buttons["Cancel"].tap()
            XCTAssertTrue(app.textViews["Entry"].waitForNonExistence(timeout: 5))
        }
        pill.tap()
        sleep(1)
        XCTAssertEqual(title.label, thisMonth, "Its word goes back to this month")
        app.buttons["Read \(thisMonth)"].tap()
        XCTAssertTrue(app.buttons["Showing \(thisMonth), clear filter"].waitForExistence(timeout: 5), "In Entries, on that month")
    }

    /// The Journal's views are words at the top, all in view: Entries, Calendar, Photos, Songs (the
    /// journal has songs) and Stats, the one showing selected. New Entry is at the bottom right.
    /// No title bar.
    func testJournalViewPills() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let list = app.buttons["JournalMode-Entries"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        for pill in ["Calendar", "Photos", "Songs", "Stats"] {
            XCTAssertTrue(app.buttons["JournalMode-\(pill)"].waitForExistence(timeout: 10), "\(pill) is in view without opening anything")
            XCTAssertTrue(app.buttons["JournalMode-\(pill)"].isHittable)
        }
        XCTAssertTrue(app.buttons["New Entry"].isHittable, "New is there too")
        XCTAssertFalse(app.navigationBars.firstMatch.exists, "No title bar")
        XCTAssertTrue(list.isSelected, "The view that's showing is marked")
        sleep(1)
        snap("journal-pills")
        for pill in ["Calendar", "Photos", "Songs", "Stats"] {
            app.buttons["JournalMode-\(pill)"].tap()
            XCTAssertTrue(app.journalShowing(pill).waitForExistence(timeout: 10))
            snap("journal-\(pill.lowercased())")
        }
        // Reading down hides the pills; a little way up brings them back.
        list.tap()
        XCTAssertTrue(app.journalShowing("Journal").waitForExistence(timeout: 10))
        app.swipeUp()
        sleep(1)
        XCTAssertFalse(list.exists && list.frame.minY > 40, "Hidden while reading down")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6)))
        sleep(1)
        // (By a tap where it shows: `isHittable` is false for what's over a scrolled list.)
        let calendar = app.buttons["JournalMode-Calendar"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 5), "Back on the way up")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: calendar.frame.midX, dy: calendar.frame.midY)).tap()
        XCTAssertTrue(app.buttons["CalendarMonth"].waitForExistence(timeout: 5), "And takes a tap")
    }

    /// The month's name filters the list by year or month; Back from an entry keeps the filter, the
    /// chip and the Journal tab take it off, and a tap elsewhere closes the list without a change.
    func testMonthFiltersTheJournal() throws {
        let app = launch()
        tab(app, "Journal").tap()
        XCTAssertTrue(app.pinnedMonth.waitForExistence(timeout: 15))
        let all = app.buttons["JournalFilter-All"], chip = app.buttons["JournalFilterChip"]
        app.pinnedMonth.tap()
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertTrue(all.isSelected, "All Entries, to begin with")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        XCTAssertTrue(all.waitForNonExistence(timeout: 5), "A tap outside closes it")
        XCTAssertFalse(chip.exists)

        app.pinnedMonth.tap()
        let month = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "JournalFilter-[A-Z][a-z]+ [0-9]{4}")).firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: 5), "This year's months")
        let name = String(month.identifier.dropFirst("JournalFilter-".count))
        month.tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        XCTAssertEqual(chip.label, "Showing \(name), clear filter")
        XCTAssertEqual(app.pinnedMonth.label, name)
        app.openTimelineEntry(app.collectionViews.firstMatch.cells.element(boundBy: 1))
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "Back keeps the filter")
        chip.tap()
        XCTAssertTrue(chip.waitForNonExistence(timeout: 5))

        app.pinnedMonth.tap()
        app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "JournalFilter-[0-9]{4}")).firstMatch.tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        tab(app, "Journal").tap()
        XCTAssertTrue(chip.waitForNonExistence(timeout: 5), "The Journal tab brings back every entry")
    }

    /// A square of Stats' Every Month opens the Journal with only that month showing, and a year's
    /// Entries tile with only that year; the Entries tile of all the years shows them all.
    func testStatsOpenTheJournalFiltered() throws {
        let app = launch()
        tab(app, "Journal").tap()
        switchJournal(app, from: "Journal", to: "Stats")
        XCTAssertTrue(app.staticTexts["Days of the Week"].waitForExistence(timeout: 10))
        app.raiseStats()
        let (name, year) = app.tapYesterdaysMonthInStats()
        let chip = app.buttons["JournalFilterChip"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "The month's filter is on")
        XCTAssertEqual(chip.label, "Showing \(name), clear filter")
        XCTAssertEqual(app.pinnedMonth.label, name)
        snap("stats-month-filtered")

        switchJournal(app, from: "Journal", to: "Stats")
        app.pickStatsYear(year)
        app.statTile("Entries").tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        XCTAssertEqual(chip.label, "Showing \(year), clear filter")

        switchJournal(app, from: "Journal", to: "Stats")
        app.statTile("Entries").tap()
        XCTAssertTrue(app.pinnedMonth.waitForExistence(timeout: 5))
        XCTAssertFalse(chip.exists, "Every entry")
    }

    /// However a pull to refresh goes, the page comes back to rest: the tabs where they were and
    /// the first month right under them.
    func testRefreshLeavesNoGap() {
        let app = launch(["-DabbleDebugPulls", "fail,ok,fail,ok,slow,slow,slow"])
        tab(app, "Journal").tap()
        let entries = app.buttons["JournalMode-Entries"], error = app.buttons["Try Again"]
        XCTAssertTrue(entries.waitForExistence(timeout: 20))
        let month = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "[A-Z][a-z]+ 20[0-9]{2}")).firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: 20))
        sleep(2)
        let tabsTop = entries.frame.minY, monthTop = month.frame.minY
        func pull() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)), withVelocity: .default, thenHoldForDuration: 0.1)
        }
        func atRest(_ after: String) {
            sleep(1)
            XCTAssertEqual(entries.frame.minY, tabsTop, accuracy: 1, "The tabs after \(after)")
            XCTAssertEqual(month.frame.minY, monthTop, accuracy: 1, "The month after \(after)")
        }
        // (A refresh ending in the very moment the finger lifts, which `PulledPage` is also for,
        // comes down to a few hundredths of a second: this doesn't catch it.)
        for _ in 0..<2 {
            pull()
            XCTAssertTrue(error.waitForExistence(timeout: 5))
            sleep(1)
            XCTAssertEqual(entries.frame.minY, tabsTop, accuracy: 1, "The tabs after a failed refresh")
            XCTAssertGreaterThan(error.frame.minY, entries.frame.maxY, "The message is in view, under the tabs")
            pull()
            XCTAssertTrue(error.waitForNonExistence(timeout: 10))
            atRest("a refresh that works after one that failed")
        }
        pull()
        sleep(6)
        atRest("a slow refresh")
        pull()
        app.buttons["JournalMode-Photos"].tap()
        entries.tap()
        sleep(6)
        atRest("another view while it loads")
        pull()
        tab(app, "Settings").tap()
        sleep(6)
        tab(app, "Journal").tap()
        atRest("another tab while it loads")
    }

    /// A long journal (1,500 entries, most of its months not loaded): the scrubber dragged to
    /// its foot reaches the oldest entry.
    /// TEST_RUNNER_DABBLE_BIG_TOKEN (a scratch account with 1,500 entries, numbered from the newest).
    func testLongJournalJumpsToItsEnd() throws {
        guard let big = ProcessInfo.processInfo.environment["DABBLE_BIG_TOKEN"] else { throw XCTSkip("Needs TEST_RUNNER_DABBLE_BIG_TOKEN") }
        let app = XCUIApplication()
        // Months that take a while to arrive, as on a phone's connection.
        app.launchArguments = ["-DabbleDebugAccessToken", big, "-DabbleServerOverride", testServer, "-DabbleDebugMonthDelay", "1.2"]
        app.launch()
        tab(app, "Journal").tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Entry number 1. ")).firstMatch.waitForExistence(timeout: 20))
        let oldest = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Entry number 1500.")).firstMatch

        app.swipeUp()
        let scrubber = app.otherElements["Timeline scrubber"]
        XCTAssertTrue(scrubber.waitForExistence(timeout: 5))
        scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.97)), withVelocity: .fast, thenHoldForDuration: 0.1)
        let scrubbed = oldest.waitForExistence(timeout: 15)
        snap("long-journal-scrubbed")
        XCTAssertTrue(scrubbed, "The scrubber's foot is the oldest month")
    }

    /// The same journal once most of its months are loaded (rows of very different heights, which
    /// the list can only guess at until it draws them): the scrubber swept down and back up it,
    /// then let go of in the middle.
    func testLongLoadedJournalJumpsWhereAsked() throws {
        guard let big = ProcessInfo.processInfo.environment["DABBLE_BIG_TOKEN"] else { throw XCTSkip("Needs TEST_RUNNER_DABBLE_BIG_TOKEN") }
        let app = XCUIApplication()
        app.launchArguments = ["-DabbleDebugAccessToken", big, "-DabbleServerOverride", testServer, "-DabbleDebugMonthDelay", "0.6"]
        app.launch()
        tab(app, "Journal").tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Entry number 1. ")).firstMatch.waitForExistence(timeout: 20))
        app.swipeUp()
        let scrubber = app.otherElements["Timeline scrubber"]
        XCTAssertTrue(scrubber.waitForExistence(timeout: 5))
        func point(_ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: y)) }
        // Down the journal in steps, pausing so the months passed load.
        var y = 0.5
        scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.2, thenDragTo: point(y), withVelocity: .slow, thenHoldForDuration: 0.3)
        while y < 0.9 {
            let next = y + 0.08
            let thumb = app.otherElements["Timeline scrubber"]
            thumb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.2, thenDragTo: point(next), withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(2)
            y = next
        }
        tab(app, "Journal").tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Entry number 1. ")).firstMatch.waitForExistence(timeout: 15))

        // A quick drag that lets go in the middle: the month in the scrubber's label is the
        // month the list shows.
        app.swipeUp()
        app.otherElements["Timeline scrubber"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: point(0.62), withVelocity: .fast, thenHoldForDuration: 0.1)
        sleep(6)
        snap("loaded-journal-scrubbed-middle")
        let year = String((app.otherElements["Timeline scrubber"].value as? String ?? "").suffix(4))
        XCTAssertTrue(["2018", "2019", "2020"].contains(year), "Let go of in the middle of the journal's years (\(year))")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", year)).firstMatch.exists, "The list is in the year the scrubber says")
    }

    /// Around the new year Today's Rewind card needs a few entries in the year: an empty account
    /// gets none. A free account with them gets the card, and it opens the teaser (a few counts
    /// and Unlock Your Full Rewind) rather than the Rewind. TEST_RUNNER_DABBLE_EMPTY_TOKEN and
    /// _FREE_TOKEN.
    func testRewindCardForEmptyAndFreeAccounts() throws {
        let env = ProcessInfo.processInfo.environment
        guard let empty = env["DABBLE_EMPTY_TOKEN"], let free = env["DABBLE_FREE_TOKEN"] else { throw XCTSkip("Needs the empty and free tokens") }
        let year = Calendar.current.component(.year, from: .now)
        for (name, token) in [("empty", empty), ("free", free)] {
            let app = XCUIApplication()
            app.launchArguments = ["-DabbleDebugAccessToken", token, "-DabbleServerOverride", testServer,
                                   "-DabbleDebugRewindYear", String(year), "-DabbleDebugForgetRewindTap", "YES"]
            app.launch()
            XCTAssertTrue(tab(app, "Today").waitForExistence(timeout: 20))
            let card = app.buttons["\(year) Rewind"]
            if name == "empty" {
                sleep(6) // Today loads and the year's entries are counted
                XCTAssertFalse(card.exists, "No Rewind card without entries")
            } else if card.waitForExistence(timeout: 15) {
                card.tap()
                XCTAssertTrue(app.staticTexts["In your full Rewind"].waitForExistence(timeout: 30), "The free teaser")
                snap("rewind-teaser-free")
                app.buttons["Close"].tap()
                XCTAssertTrue(card.waitForNonExistence(timeout: 5))
            }
            app.terminate()
        }
    }

    /// Screenshots, for looking over: each of the Journal's views (and Today and Search) with an
    /// empty journal, and on a free account. TEST_RUNNER_DABBLE_EMPTY_TOKEN and _FREE_TOKEN.
    func testSnapEmptyAndFreeViews() throws {
        let env = ProcessInfo.processInfo.environment
        guard let empty = env["DABBLE_EMPTY_TOKEN"], let free = env["DABBLE_FREE_TOKEN"] else { throw XCTSkip("Needs the empty and free tokens") }
        for (name, token) in [("empty", empty), ("free", free)] {
            let app = XCUIApplication()
            app.launchArguments = ["-DabbleDebugAccessToken", token, "-DabbleServerOverride", testServer]
            app.launch()
            XCTAssertTrue(tab(app, "Journal").waitForExistence(timeout: 15))
            sleep(3)
            snap("\(name)-today")
            tab(app, "Journal").tap()
            sleep(3)
            snap("\(name)-journal")
            var current = "Journal"
            for mode in ["Stats", "Photos", "Songs"] {
                switchJournal(app, from: current, to: mode)
                current = mode
                sleep(3)
                snap("\(name)-\(mode.lowercased())")
            }
            tab(app, "Search").tap()
            sleep(3)
            snap("\(name)-search")
            app.terminate()
        }
    }

    /// Stats' tiles go to what they count: Entries to the Journal, Photos to the photo grid, the
    /// streak to its year in the year card, and Words to the top hashtags.
    func testStatsTilesGoToWhatTheyCount() throws {
        let app = launch()
        tab(app, "Journal").tap()
        switchJournal(app, from: "Journal", to: "Stats")
        XCTAssertTrue(app.statTile("Words").waitForExistence(timeout: 10))
        snap("stats-tiles")

        app.statTile("Photos").tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo from'")).firstMatch.waitForExistence(timeout: 10), "Photos opens the grid")
        switchJournal(app, from: "Photos", to: "Stats")
        XCTAssertTrue(app.statTile("Words").waitForExistence(timeout: 10))

        let hashtags = app.staticTexts["Top Hashtags"]
        XCTAssertTrue(hashtags.waitForExistence(timeout: 10))
        app.statTile("Words").tap()
        sleep(1)
        XCTAssertLessThan(hashtags.frame.minY, 320, "Words scrolls to the hashtags")
        snap("stats-words-to-hashtags")
        app.swipeDown(); app.swipeDown()

        let streak = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Streak'")).firstMatch
        XCTAssertTrue(streak.waitForExistence(timeout: 5))
        streak.tap()
        let picked = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'StatsYear-2' AND selected == true")).firstMatch
        XCTAssertTrue(picked.waitForExistence(timeout: 5), "The streak turns Stats to its year")
        sleep(1)
        XCTAssertTrue(picked.isHittable, "In sight")
        snap("stats-streak-to-year")

        app.statTile("Entries").tap()
        XCTAssertTrue(app.journalShowing("Journal").waitForExistence(timeout: 10), "Entries opens the Journal's list")
    }

    /// An entry with songs has Spotify's player under it, showing the first (in bold above) and
    /// not started. A tap on another song puts that one in the player; a swipe left puts the
    /// player away, and a tap on a song brings it back.
    func testEntryWithSongsHasThePlayerUnderIt() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Last farmers market")).firstMatch
        app.scrollTo(row)
        app.openTimelineEntry(row)
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        func player(_ song: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Spotify player, \(song)")).firstMatch
        }
        let first = app.buttons["The Killers – Mr. Brightside"], second = app.buttons["Earth, Wind & Fire – September"]
        // No player until a song is tapped: opening an entry asks nothing of Spotify.
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Spotify player, ")).firstMatch.exists)
        XCTAssertFalse(first.isSelected)
        snap("entry-song-no-player")
        first.tap()
        XCTAssertTrue(player("The Killers – Mr. Brightside").waitForExistence(timeout: 10), "The tapped song is in the player")
        XCTAssertTrue(first.isSelected)
        XCTAssertFalse(second.isSelected)
        // A short swipe either way shows the player's actions, as a list row's: the Playlist on
        // one side, Open in Spotify and the X on the other.
        let playing = player("The Killers – Mr. Brightside")
        func nudge(_ dx: CGFloat) {
            let start = playing.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        nudge(-110)
        XCTAssertTrue(app.buttons["Hide Player"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open in Spotify"].isHittable)
        sleep(1)
        snap("entry-song-player-swiped")
        nudge(110) // back
        nudge(70)
        XCTAssertTrue(app.buttons["Open Songs"].waitForExistence(timeout: 5))
        // On screen (not `isHittable`: with Spotify's page loaded beside it, that reads false
        // for a button that's plainly out).
        XCTAssertGreaterThanOrEqual(app.buttons["Open Songs"].frame.minX, 0)
        snap("entry-song-player-swiped-right")
        nudge(-70)
        sleep(6) // Spotify's player loads
        snap("entry-song-player")
        // Once Spotify's page is in it, a quick swipe (no pause before letting go) leaves the
        // actions out, and they stay out to be tapped.
        let middle = playing.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: -120, dy: 0)), withVelocity: 400, thenHoldForDuration: 0)
        sleep(2)
        snap("entry-song-player-loaded-swiped")
        XCTAssertTrue(app.buttons["Open in Spotify"].isHittable, "The actions stay out after the swipe")
        XCTAssertTrue(playing.exists, "And the player wasn't put away")
        nudge(130) // back

        second.tap()
        XCTAssertTrue(player("Earth, Wind & Fire – September").waitForExistence(timeout: 5), "One song at a time: the one tapped")
        XCTAssertFalse(player("The Killers – Mr. Brightside").exists)
        XCTAssertTrue(second.isSelected)
        XCTAssertFalse(first.isSelected)

        player("Earth, Wind & Fire – September").swipeLeft()
        XCTAssertTrue(player("Earth, Wind & Fire – September").waitForNonExistence(timeout: 5), "A swipe left puts the player away")
        XCTAssertFalse(second.isSelected)
        snap("entry-song-player-hidden")
        first.tap()
        XCTAssertTrue(player("The Killers – Mr. Brightside").waitForExistence(timeout: 5), "A tap on a song brings the player back")
    }

    /// A web address in a row (Today's and the Journal's are the same row) is a link without
    /// expanding or opening the entry first: a tap on it goes to the browser.
    func testALinkInARowOpensWithoutOpeningTheEntry() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "The Overstory")).firstMatch
        app.scrollTo(row)
        let link = app.links.matching(NSPredicate(format: "label CONTAINS %@", "goodreads")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5), "The address is a link in the row")
        link.tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15), "The link opens in the browser")
        app.activate()
        XCTAssertFalse(app.buttons["Entry Actions"].waitForExistence(timeout: 3), "The entry itself didn't open")
    }

    /// An entry's Spotify songs show in its long-press preview.
    func testSongsShowInPreviews() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Slow Saturday")).firstMatch
        app.scrollTo(row)
        row.press(forDuration: 1.2)
        XCTAssertTrue(app.entryPreview.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Blinding Lights")).firstMatch.exists,
                      "The song is in the preview")
        snap("preview-song")
    }

    /// With the search field focused, swiping down hides the keyboard (over the hashtags and the results).
    func testSwipeDownHidesSearchKeyboard() throws {
        let app = launch()
        tab(app, "Search").tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.swipeDown()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "Over the hashtags")

        field.tap()
        field.typeText("Yosemite\n")
        let result = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.collectionViews.firstMatch.swipeDown()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "Over the results")
    }

    /// Search's keyboard put away with nothing typed: the bar goes back to how it rests, without
    /// the X that closes an open search left beside it.
    func testPuttingTheKeyboardAwayClosesAnEmptySearch() throws {
        let app = launch()
        tab(app, "Search").tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let atRest = app.buttons.count
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        snap("search-open")
        let whileOpen = app.buttons.count
        // Swiped down, over the page.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        sleep(1)
        snap("search-keyboard-away")
        XCTAssertLessThan(app.buttons.count, whileOpen, "The open search's X is gone with the keyboard")
        XCTAssertEqual(app.buttons.count, atRest)
    }

    /// On iPhone the search field rests lower before a search, with the tags under it, and goes to
    /// the top for a search, however it starts: typed, or from a tag, which doesn't bring up the
    /// keyboard. Closing the search brings it back down; the keyboard alone doesn't move it.
    func testSearchFieldRestsLowerUntilASearch() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("iPad's field is in its bar") }
        let app = launch()
        tab(app, "Search").tap()
        let field = app.searchFields["Search your journal"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let count = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'matching entries' OR label ENDSWITH 'matching entry'")).firstMatch
        let close = app.buttons["Close"], dates = app.buttons["Any Date"].firstMatch, tag = app.buttons["#hiking"]
        XCTAssertTrue(tag.waitForExistence(timeout: 10))
        let rest = field.frame.minY, datesUnder = dates.frame.minY - rest
        XCTAssertFalse(close.exists, "Nothing to close at rest")
        XCTAssertGreaterThan(tag.frame.minY, dates.frame.maxY, "The tags are under the field and the dates")

        tag.tap()
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        sleep(1) // up at the top
        let top = field.frame.minY
        XCTAssertLessThan(top, rest - 20, "A search takes the field up")
        XCTAssertEqual(dates.frame.minY - top, datesUnder, accuracy: 0.5, "The dates go with it")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "A tag doesn't bring up the keyboard")
        close.tap()
        XCTAssertTrue(app.staticTexts["Your tags"].waitForExistence(timeout: 5), "The round X closes the search")
        sleep(1)
        XCTAssertEqual(field.frame.minY, rest, accuracy: 0.5, "Back down after a tag")

        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertEqual(field.frame.minY, rest, accuracy: 0.5, "With the keyboard up")
        // (Its frame is only the keys: the suggestions are a strip of 44 over them.)
        let lastTag = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '#'")).allElementsBoundByIndex.map { $0.frame.maxY }.max() ?? 0
        XCTAssertLessThan(lastTag, app.keyboards.firstMatch.frame.minY - 44, "The tags are over the keyboard")
        field.typeText("trail")
        XCTAssertEqual(field.frame.minY, rest, accuracy: 0.5, "While typing")
        field.typeText("\n")
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        sleep(1)
        XCTAssertEqual(field.frame.minY, top, accuracy: 0.5, "The same place for a typed search")
        XCTAssertEqual(dates.frame.minY - top, datesUnder, accuracy: 0.5, "The dates go with it")

        // The X in the field empties it to type again (the keyboard stays as the field goes down);
        // the round one puts the keyboard away.
        app.buttons["Clear text"].tap()
        XCTAssertTrue(app.staticTexts["Your tags"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard stays up as the field goes down")
        XCTAssertEqual(field.frame.minY, rest, accuracy: 0.5, "Back down after a typed search")
        close.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.frame.minY, rest, accuracy: 0.5, "Back at rest")
    }

    /// Tapping a hashtag in the row tags the word where it's already written (keeping its
    /// capitalization) rather than adding it at the end.
    func testHashtagTagsTheWordInTheText() throws {
        let app = launch()
        tab(app, "Journal").tap()
        app.buttons["New Entry"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        editor.typeText("Went Hiking with Sam. More hiking soon.")
        app.buttons["Hashtags"].tap()
        let chip = app.buttons["#hiking"] // the most recently used tag, first in the row
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        snap("compose-hashtag-row")
        chip.tap()
        XCTAssertEqual(editor.value as? String, "Went #Hiking with Sam. More hiking soon.")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// The composer's lightbulb (what to write about) has a question over the events on the
    /// phone's calendar that day, scrolling for a busy one; a tap on an event puts it in the entry
    /// as a heading to write under.
    func testCalendarRowAddsAnEventToTheEntry() throws {
        let app = launch(["-DabbleDebugCalendar", "YES"]) // a made-up day, not the simulator's calendar
        tab(app, "Journal").tap()
        app.buttons["New Entry"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        if app.buttons["Start Over"].exists { app.buttons["Start Over"].tap(); editor.tap() } // a draft from an earlier run
        XCTAssertFalse(app.buttons["Calendar"].exists, "No button of its own")
        app.buttons["Prompt"].tap()
        // (Set in capitals, and read that way here.)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Writing ideas")).firstMatch.waitForExistence(timeout: 5))
        let dentist = app.buttons["Dentist, 9:00 AM"]
        XCTAssertTrue(dentist.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Leo's birthday, All day"].exists)
        // The whole day, not just the first few: two and a half of them show, the rest scroll.
        XCTAssertTrue(app.buttons["Lunch with Sam, 12:30 PM"].exists)
        XCTAssertTrue(app.buttons["Book club, 7:00 PM"].exists)
        // The question's over the events; they stay where they are when it comes (the row grows
        // upward for it).
        let dentistBefore = dentist.frame.maxY
        XCTAssertTrue(app.staticTexts["AskMeQuestion"].waitForExistence(timeout: 60))
        XCTAssertLessThan(app.staticTexts["AskMeQuestion"].frame.maxY, app.buttons["Leo's birthday, All day"].frame.minY)
        sleep(1)
        XCTAssertEqual(dentist.frame.maxY, dentistBefore, accuracy: 2, "The events don't move when the question arrives")
        XCTAssertFalse(app.buttons["Insert"].exists, "The question's row is the button")
        snap("compose-calendar-row")
        // The day's last event is past the row's foot until it's scrolled to.
        let bookClub = app.buttons["Book club, 7:00 PM"]
        XCTAssertFalse(bookClub.isHittable, "Two and a half events show, not the whole day")
        dentist.swipeUp()
        XCTAssertTrue(bookClub.isHittable, "The row scrolls to the rest of the day")
        bookClub.tap()
        XCTAssertTrue((editor.value as? String)?.contains("Book club") == true)
        XCTAssertTrue(bookClub.waitForNonExistence(timeout: 5), "The row closes once one's picked")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// The hashtag icon held: every tag of the writer's that's a word in the entry is tagged
    /// where it's written, in one go, and the row stays shut.
    func testHoldingTheHashtagIconTagsMatchingWords() throws {
        let app = launch()
        tab(app, "Journal").tap()
        app.buttons["New Entry"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        if app.buttons["Start Over"].exists { app.buttons["Start Over"].tap(); editor.tap() } // a draft from an earlier run
        editor.typeText("Went hiking and did some cooking. Biscuit came too.")
        app.buttons["Hashtags"].press(forDuration: 1.0)
        let notice = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Tagged ")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        snap("compose-auto-tag")
        let text = editor.value as? String ?? ""
        XCTAssertTrue(text.contains("#hiking") && text.contains("#cooking"), text)
        XCTAssertFalse(app.buttons["#travel"].exists, "The row of suggestions stays shut")
        // Again: nothing left to tag.
        sleep(3)
        app.buttons["Hashtags"].press(forDuration: 1.0)
        XCTAssertTrue(app.staticTexts["No words match your hashtags"].waitForExistence(timeout: 10))
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// Journal > Playlist: the entries with songs, each with a short preview and its songs; a
    /// song plays in Spotify's player docked at the bottom, and tapping the row opens the entry.
    func testPlaylistListsEntriesWithSongsAndPlaysOne() throws {
        let app = launch()
        tab(app, "Journal").tap()
        switchJournal(app, from: "Journal", to: "Songs")
        let song = app.buttons["The Weeknd – Blinding Lights"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["The Killers – Mr. Brightside"].exists)
        XCTAssertTrue(app.buttons["Earth, Wind & Fire – September"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Biscuit has discovered")).firstMatch.exists,
                       "Only entries with songs")
        snap("playlist")
        song.tap()
        // The player, with a way out to Spotify beside it (no close button: it's swiped away).
        let player = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Spotify player, The Weeknd – Blinding Lights")).firstMatch
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Close Player"].exists)
        XCTAssertFalse(app.buttons["Open Songs"].exists, "Already on the Playlist")
        XCTAssertEqual(song.value as? String, "Playing")
        sleep(6) // Spotify's player loads
        snap("playlist-playing")
        player.swipeLeft()
        XCTAssertTrue(player.waitForNonExistence(timeout: 5), "A swipe left puts the player away")
        XCTAssertNotEqual(song.value as? String, "Playing")
        // The row itself opens the entry.
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Slow Saturday")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
    }

    /// A long entry's last line stays in view above the bar, and above a row opened in it (the
    /// row used to sit over it). Checked by eye from the screenshots: the text is one element.
    func testOpenRowLeavesTheEndOfALongEntryInView() throws {
        let app = launch()
        tab(app, "Journal").tap()
        app.buttons["New Entry"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        if app.buttons["Start Over"].exists { app.buttons["Start Over"].tap(); editor.tap() }
        editor.typeText((1...16).map { "Line \($0)" }.joined(separator: "\n") + "\nThe last line about hiking")
        sleep(1)
        snap("long-entry-end")
        app.buttons["Hashtags"].tap()
        XCTAssertTrue(app.buttons["#hiking"].waitForExistence(timeout: 10))
        sleep(1)
        snap("long-entry-hashtags")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// An open row is part of the keyboard's bar, above its buttons: it hides with the keyboard and
    /// comes back with it, still above the buttons.
    func testComposerRowClearsBarAfterKeyboardReturns() throws {
        let app = launch()
        tab(app, "Journal").tap()
        app.buttons["New Entry"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        if app.buttons["Start Over"].exists { app.buttons["Start Over"].tap(); editor.tap() }
        editor.typeText("Went hiking with Sam.")
        let buttons = app.buttons["Hashtags"]
        buttons.tap()
        let chip = app.buttons["#hiking"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(chip.frame.maxY, buttons.frame.minY, "Above the buttons")
        snap("compose-row-open")
        app.swipeDown()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertFalse(chip.isHittable, "Hidden with the keyboard")
        snap("compose-row-keyboard-hidden")
        editor.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        sleep(1) // the keyboard finishes coming in
        snap("compose-row-keyboard-back")
        XCTAssertLessThanOrEqual(chip.frame.maxY, buttons.frame.minY, "Still above the buttons")
        chip.tap()
        XCTAssertEqual(editor.value as? String, "Went #hiking with Sam.")
        // A prompt (it can wrap) clears the buttons too.
        let prompt = app.buttons["Prompt"]
        if prompt.exists {
            prompt.tap()
            let question = app.staticTexts["AskMeQuestion"]
            XCTAssertTrue(question.waitForExistence(timeout: 60))
            sleep(1)
            snap("compose-prompt-row")
            XCTAssertLessThanOrEqual(question.frame.maxY, prompt.frame.minY, "Prompt above the buttons")
        }
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// Link opens a row in the bar for the address; selecting a link's text opens it again to
    /// change or remove the link.
    func testLinkRowInsertsEditsAndRemoves() throws {
        let app = launch()
        tab(app, "Journal").tap()
        app.buttons["New Entry"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        // A draft left by an earlier run comes back: discard it and start from a blank page.
        if app.buttons["Start Over"].waitForExistence(timeout: 1) {
            app.buttons["Cancel"].tap()
            app.buttons["Discard"].tap()
            XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
            app.buttons["New Entry"].tap()
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            editor.tap()
        }
        editor.typeText("Read this now")
        let link = app.buttons["Link"]
        XCTAssertFalse(link.exists, "Link is for selected words")
        // Link a word: select it, tap Link, and type the address.
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 40, dy: 30)).doubleTap()
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        let address = app.textFields["Link address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(address.frame.maxY, link.frame.minY, "Above the buttons")
        XCTAssertFalse(app.buttons["Insert"].isEnabled, "Nothing to insert yet")
        sleep(1)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard stays up for the address")
        snap("link-row-focused")
        // Typing goes to the address without tapping it first: Link gave it the keyboard.
        app.typeText("dabble.me/write")
        XCTAssertEqual(address.value as? String, "dabble.me/write")
        XCTAssertEqual(editor.value as? String, "Read this now", "Nothing typed into the entry")
        snap("link-row-word") // "Read" stays tinted while its address is typed
        app.buttons["Insert"].tap()
        XCTAssertTrue(address.waitForNonExistence(timeout: 5), "The row closes")
        XCTAssertEqual(editor.value as? String, "Read this now", "Linking a word doesn't change the text")
        // Tap the link: its row opens (it doesn't leave for the browser).
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 40, dy: 30)).tap()
        XCTAssertTrue(address.waitForExistence(timeout: 5), "Tapping a link opens its row")
        XCTAssertEqual(address.value as? String, "https://dabble.me/write")
        snap("link-row-existing")
        XCTAssertTrue(app.buttons["Update"].exists)
        app.buttons["Remove Link"].tap()
        XCTAssertTrue(address.waitForNonExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "Read this now", "The text stays")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// The link row, opened on selected words: a tap back in the entry calls the link off. The
    /// row closes, and the address that was being typed isn't there the next time.
    func testTappingBackInTheEntryCallsOffTheLink() throws {
        let app = launch()
        let editor = openComposer(app)
        editor.typeText("Read this now\n\nAnd more here")
        let word = editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 40, dy: 30))
        word.doubleTap()
        XCTAssertTrue(app.buttons["Link"].waitForExistence(timeout: 5))
        app.buttons["Link"].tap()
        let address = app.textFields["Link address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        sleep(1)
        app.typeText("example.com")
        XCTAssertEqual(address.value as? String, "example.com")
        // A tap elsewhere in the entry.
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 120, dy: 100)).tap()
        XCTAssertTrue(address.waitForNonExistence(timeout: 5), "The link row closes")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "Back to writing")
        XCTAssertEqual(editor.value as? String, "Read this now\n\nAnd more here", "Nothing was linked or typed")
        // Nothing of it is left: the word selected again and Link tapped, the address is empty.
        word.doubleTap()
        XCTAssertTrue(app.buttons["Link"].waitForExistence(timeout: 5))
        app.buttons["Link"].tap()
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        XCTAssertNotEqual(address.value as? String, "example.com")
        XCTAssertFalse(app.buttons["Update"].exists, "The word wasn't linked")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// A linked word held in the editor: no web preview of iOS's (it took the keyboard and the
    /// entry couldn't be written in again). Writing carries on.
    func testHoldingALinkLeavesTheEntryEditable() throws {
        let app = launch()
        let editor = openComposer(app)
        editor.typeText("Read this now")
        let word = editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 40, dy: 30))
        word.doubleTap()
        XCTAssertTrue(app.buttons["Link"].waitForExistence(timeout: 5))
        app.buttons["Link"].tap()
        XCTAssertTrue(app.textFields["Link address"].waitForExistence(timeout: 5))
        sleep(1)
        app.typeText("example.com")
        app.buttons["Insert"].tap()
        sleep(1)
        word.press(forDuration: 1.6)
        sleep(2)
        XCTAssertFalse(app.buttons["Open Link"].exists, "No link preview and its menu")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard stays")
        // On with the entry.
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: 30)).tap()
        app.typeText(" more")
        XCTAssertEqual(editor.value as? String, "Read this now more")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// The link row takes the keyboard each time it's opened, also after another row (hashtags)
    /// took its place while its field was being typed in.
    func testLinkFieldTakesTheKeyboardAfterAnotherRow() throws {
        let app = launch()
        tab(app, "Journal").tap()
        app.buttons["New Entry"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        // An empty entry, whatever draft an earlier run left.
        if app.buttons["Start Over"].exists { app.buttons["Start Over"].tap() }
        editor.typeText("Hello there")
        let word = editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 40, dy: 30))
        word.doubleTap()
        XCTAssertTrue(app.buttons["Link"].waitForExistence(timeout: 5))
        app.buttons["Link"].tap()
        let address = app.textFields["Link address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        sleep(1)
        app.typeText("abc")
        XCTAssertEqual(address.value as? String, "abc")
        app.buttons["Hashtags"].tap()
        XCTAssertTrue(address.waitForNonExistence(timeout: 5))
        // (The word's no longer selected once its row has closed: selected again for another go.)
        sleep(1)
        if !app.buttons["Link"].exists { word.doubleTap() }
        XCTAssertTrue(app.buttons["Link"].waitForExistence(timeout: 5))
        app.buttons["Link"].tap()
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        sleep(1)
        app.typeText("xyz")
        snap("link-after-hashtags")
        XCTAssertEqual(address.value as? String, "xyz", "Typing goes to the link's address")
        XCTAssertEqual(editor.value as? String ?? "", "Hello there", "And not into the entry")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// Where there's a camera, it has a button of its own beside Add Photos. (The simulator has
    /// none, so the button is switched on for the test.)
    func testAddPhotosOffersTheCamera() throws {
        let app = launch(["-DabbleDebugCameraMenu", "YES"])
        tab(app, "Journal").tap()
        app.buttons["New Entry"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        // With no photos yet, the library and the camera are each one tap away.
        XCTAssertTrue(app.buttons["Take Photo"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Add Photos"].exists)
        snap("add-photos-buttons")
        app.buttons["Add Photos"].tap()
        XCTAssertFalse(app.buttons["Choose Photos"].waitForExistence(timeout: 2), "Straight to the library, no menu")
        sleep(2)
        snap("add-photos-library")
    }

    /// A dabble.me page from Settings opens in a Safari sheet inside the app, not in Safari.
    func testDabbleLinksOpenInTheApp() throws {
        let app = launch()
        tab(app, "Settings").tap()
        let link = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Privacy Policy")).firstMatch
        for _ in 0..<6 where !(link.exists && link.isHittable) { app.collectionViews.firstMatch.swipeUp() }
        link.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 10), "The page is up in the app, with a Close button")
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertNotEqual(XCUIApplication(bundleIdentifier: "com.apple.mobilesafari").state, .runningForeground)
        snap("in-app-page")
        app.buttons["Close"].tap()
        XCTAssertTrue(link.waitForExistence(timeout: 5))
    }

    /// Jump to a Day from Search opens the day's entry in full, in the Journal; from there, the
    /// date held opens the calendar on that entry's month.
    func testJumpToADayFromSearchOpensTheEntry() throws {
        let app = launch()
        tab(app, "Search").tap()
        let jump = app.buttons["Jump to a Day"]
        XCTAssertTrue(jump.waitForExistence(timeout: 10))
        jump.tap()
        // The demo's Biscuit entry is five days ago, in the month the calendar opens on.
        func day(_ ago: Int) -> Date { Calendar.current.date(byAdding: .day, value: -ago, to: .now)! }
        func cell(_ ago: Int) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", day(ago).formatted(.dateTime.month(.wide).day()))).firstMatch
        }
        func title(_ ago: Int) -> XCUIElement { app.buttons[day(ago).formatted(.dateTime.weekday(.wide).month(.wide).day().year())] }
        XCTAssertTrue(cell(5).waitForExistence(timeout: 10))
        cell(5).tap()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10), "The entry opens, not left behind Search")
        XCTAssertTrue(title(5).waitForExistence(timeout: 10))
        snap("day-entry")
        // Its date, held: the calendar again, and another day from it.
        title(5).press(forDuration: 1.0)
        XCTAssertTrue(app.staticTexts["Jump to a Day"].waitForExistence(timeout: 5))
        XCTAssertTrue(cell(4).waitForExistence(timeout: 10))
        sleep(1)
        snap("day-picker-reopened")
        cell(4).tap()
        XCTAssertTrue(title(4).waitForExistence(timeout: 10), "That day's entry opens")
    }

    /// An entry with formatting the editor can't hold (a heading, a quote, a style) still opens
    /// in the app, simplified, and says so.
    func testEntryWithOtherFormattingEditsSimplified() throws {
        let app = launch()
        tab(app, "Search").tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("plant a tree\n")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Reading notes")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        app.openTimelineEntry(row)
        app.editOpenEntry()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "It opens in the app, not on the web")
        XCTAssertTrue(app.staticTexts["SimplifiedBanner"].exists)
        let text = editor.value as? String ?? ""
        XCTAssertTrue(text.hasPrefix("Reading notes\nThe best time to plant a tree"), text)
        XCTAssertTrue(text.contains("Worth remembering"), text)
        snap("edit-simplified")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// Moving an entry onto a day that has one asks first, then merges the two.
    func testChangingTheDateToATakenDayOffersToMerge() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let editor = app.textViews["Entry"]
        func pickDay(_ offset: Int) {
            app.navigationBars.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let target = Calendar.current.date(byAdding: .day, value: offset, to: .now)!
            let day = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", target.formatted(.dateTime.weekday(.wide).month(.wide).day()))).firstMatch
            XCTAssertTrue(day.waitForExistence(timeout: 5))
            day.tap()
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap() // closes the calendar
        }
        // Two entries of the test's own, on days the demo leaves empty (three and six days ago).
        func write(_ text: String, daysAgo: Int) {
            app.buttons["New Entry"].tap()
            XCTAssertTrue(editor.waitForExistence(timeout: 10))
            editor.tap()
            if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
            if app.buttons["Start Over"].exists { app.buttons["Start Over"].tap(); editor.tap() }
            editor.typeText(text)
            pickDay(-daysAgo)
            app.buttons["Save"].tap()
            XCTAssertTrue(editor.waitForNonExistence(timeout: 15))
            // Written, the entry opens in full: back to the list.
            XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10), "The new entry opens")
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        write("Kept on its day.", daysAgo: 6)
        write("Moved onto it.", daysAgo: 3)
        let moved = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Moved onto it.")).firstMatch
        app.openTimelineEntry(moved)
        app.editOpenEntry()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        pickDay(-6)
        app.buttons["Save"].tap()
        let merge = app.buttons["Merge"]
        XCTAssertTrue(merge.waitForExistence(timeout: 10), "That day has an entry: asked first")
        snap("merge-question")
        // Cancel puts the date back (nothing left to save), and the entry stays where it was.
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(merge.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Save"].isEnabled, "Back on its own day")
        pickDay(-6)
        app.buttons["Save"].tap()
        XCTAssertTrue(merge.waitForExistence(timeout: 10))
        merge.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 15))
        // The open entry is the merged one: that day's, with the moved one after a rule.
        let shown = app.textViews.firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 10))
        let text = shown.value as? String ?? ""
        XCTAssertTrue(text.contains("Kept on its day.") && text.contains("Moved onto it."), text)
        snap("merged-entry")
        // Clean up: delete it.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Kept on its day.")).firstMatch
        app.scrollTo(row)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Moved onto it.")).firstMatch.exists,
                       "The moved entry is gone from its old day")
        row.swipeLeft()
        app.buttons["Actions"].tap()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        delete.tap()
        app.buttons["Hold to Delete"].press(forDuration: 2.6)
        XCTAssertTrue(row.waitForNonExistence(timeout: 15))
    }

    /// Editing an entry, its date can be changed: the entry moves to that day.
    func testEditingCanChangeTheDate() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Big presentation went well")).firstMatch
        app.openTimelineEntry(row)
        // Four days ago to begin with; three days ago has no entry.
        func title(_ offset: Int) -> String {
            Calendar.current.date(byAdding: .day, value: offset, to: .now)!.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year())
        }
        func move(to offset: Int) {
            XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
            app.editOpenEntry()
            // The date, in the middle of the editor's bar, opens a calendar.
            XCTAssertTrue(app.textViews["Entry"].waitForExistence(timeout: 10))
            app.navigationBars.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let target = Calendar.current.date(byAdding: .day, value: offset, to: .now)!
            let day = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", target.formatted(.dateTime.weekday(.wide).month(.wide).day()))).firstMatch
            XCTAssertTrue(day.waitForExistence(timeout: 5))
            day.tap()
            // Close the calendar, then save.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            let save = app.buttons["Save"]
            XCTAssertTrue(save.waitForExistence(timeout: 5))
            XCTAssertTrue(save.isEnabled, "A new date alone is a change to save")
            save.tap()
            XCTAssertTrue(app.staticTexts[title(offset)].waitForExistence(timeout: 15), "The entry is on \(title(offset))")
        }
        move(to: -3)
        snap("entry-date-changed")
        move(to: -4) // back where it was, for the other tests
    }

    /// Results that span a few months get the Journal's timeline scrubber; a tap on it opens the calendar.
    func testSearchResultsHaveTheTimelineScrubber() throws {
        let app = launch()
        tab(app, "Search").tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("the\n")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'matching entries'")).firstMatch.waitForExistence(timeout: 10))
        app.swipeUp(velocity: .slow) // the scrubber shows while scrolling
        let scrubber = app.otherElements["Timeline scrubber"]
        XCTAssertTrue(scrubber.waitForExistence(timeout: 5))
        snap("search-scrubber")
        scrubber.tap()
        XCTAssertTrue(app.staticTexts["Jump to a Day"].waitForExistence(timeout: 5), "A tap opens the calendar")
    }

    /// Once today's written, the pencil beside today's date opens it for editing. (Deletes the
    /// entry afterwards, so Today is unwritten again for the other tests.)
    func testPencilBesideTodaysDateEditsTodaysEntry() throws {
        let app = launch()
        let write = app.buttons["Write Today's Entry"]
        XCTAssertTrue(write.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Edit Today's Entry"].exists, "Nothing to edit yet")
        write.tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        if app.buttons["Start Over"].exists { app.buttons["Start Over"].tap(); editor.tap() }
        editor.typeText("A quiet day at home.")
        app.buttons["Save"].tap()
        // Written, the entry opens in full: back to Today.
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 15), "The new entry opens")
        snap("written-entry-opens")
        // No pencil on the entry itself, today's included: Edit is under its dots.
        XCTAssertFalse(app.buttons["Edit Entry"].exists, "The pencil is only on Today")
        app.editOpenEntry()
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "Straight into editing")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let pencil = app.buttons["Edit Today's Entry"]
        XCTAssertTrue(pencil.waitForExistence(timeout: 15))
        snap("today-edit-pencil")
        pencil.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "Straight into editing")
        XCTAssertEqual(editor.value as? String, "A quiet day at home.")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
        // Held, it opens the entry's Actions, and letting go doesn't also edit.
        XCTAssertTrue(pencil.waitForExistence(timeout: 10))
        pencil.press(forDuration: 1)
        let share = app.buttons["Share"]
        XCTAssertTrue(share.waitForExistence(timeout: 10), "A hold opens Actions")
        XCTAssertFalse(editor.waitForExistence(timeout: 2), "And only that")
        snap("today-pencil-held")
        share.swipeDown(velocity: .fast)
        XCTAssertTrue(share.waitForNonExistence(timeout: 5))
        // The widget's "Edit today" link edits too.
        XCUIDevice.shared.system.open(URL(string: "me.dabble.app:/today/edit")!)
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "Edit today opens today's entry for editing")
        XCTAssertEqual(editor.value as? String, "A quiet day at home.")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
        // Clean up: delete today's entry from its Actions.
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "A quiet day at home.")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        app.buttons["Actions"].tap()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        delete.tap()
        app.buttons["Hold to Delete"].press(forDuration: 2.6)
        XCTAssertTrue(write.waitForExistence(timeout: 15), "Today is unwritten again")
    }

    /// Around the new year a Rewind card sits above the day (the corner keeps its dots): a swipe either way puts it away for good; tapped, it opens the Rewind and stays (for five days).
    func testTodayShowsTheRewindCardAroundTheNewYear() throws {
        let year = Calendar.current.component(.year, from: .now)
        // The year the dots open is named for its Rewind any time of year, card or no card (none here,
        // as if swiped away: the real date may be in its weeks).
        var app = launch(["-today.rewindTapped", String(Calendar.current.component(.month, from: .now) == 1 ? year - 1 : year)])
        let dots = app.buttons["LastFiveDays"]
        /// The buttons on Today named for the year's Rewind: its card, or the year the dots open.
        let rewinds = app.buttons.matching(NSPredicate(format: "label == %@", "\(year) Rewind"))
        XCTAssertTrue(dots.waitForExistence(timeout: 15))
        sleep(2)
        XCTAssertEqual(rewinds.count, 0)
        dots.tap()
        XCTAssertTrue(app.staticTexts["YearSoFar"].waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertEqual(rewinds.count, 1)
        snap("today-dots-out-of-season")
        app.terminate()

        // Around the new year: the card above the day, and the corner as it was.
        app = launch(["-DabbleDebugRewindYear", String(year), "-DabbleDebugForgetRewindTap", "YES"])
        var card = app.buttons["\(year) Rewind"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["LastFiveDays"].exists, "The corner keeps its dots")
        snap("today-rewind-card")
        // The dots open the year, named for the same Rewind: the card makes way until they're closed.
        dots.tap()
        XCTAssertTrue(app.staticTexts["YearSoFar"].waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertEqual(rewinds.count, 1)
        snap("today-dots-in-season")
        dots.tap()
        XCTAssertTrue(app.staticTexts["YearSoFar"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(card.waitForExistence(timeout: 5), "Closed: the card's back")
        sleep(1)
        snap("today-dots-closed-again")
        // Swiped away (either way): gone, and still gone next launch.
        card.swipeLeft()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "Swiped away")
        app.terminate()
        app = launch(["-DabbleDebugRewindYear", String(year)])
        XCTAssertTrue(app.buttons["LastFiveDays"].waitForExistence(timeout: 15))
        sleep(3)
        XCTAssertFalse(app.buttons["\(year) Rewind"].exists, "Still dismissed")
        app.terminate()
        // The other way puts it away too.
        app = launch(["-DabbleDebugRewindYear", String(year), "-DabbleDebugForgetRewindTap", "YES"])
        card = app.buttons["\(year) Rewind"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        card.swipeRight()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "Swiped right puts it away too")
        app.terminate()
        // Tapped: the Rewind opens, and once it's closed the card's still there.
        app = launch(["-DabbleDebugRewindYear", String(year), "-DabbleDebugForgetRewindTap", "YES"])
        card = app.buttons["\(year) Rewind"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        card.tap()
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 30), "The Rewind opens")
        snap("today-rewind-loading")
        close.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5), "Opened: the card stays")
        sleep(1)
        XCTAssertTrue(card.exists, "And doesn't slip away a moment later")
    }

    /// Stats offers the picked year's Rewind, under the years: it opens full screen and is tapped through like a
    /// story, back a card and on to the end, where one more tap closes it.
    func testRewindOpensFromStatsAndPagesThrough() throws {
        let year = Calendar.current.component(.year, from: .now)
        // (Stand-in photos: the demo's own need storage the test server may not have.)
        let app = launch(["-DabbleDebugRewindYear", String(year), "-DabbleDebugRewindPhotos", "YES"])
        tab(app, "Journal").tap()
        switchJournal(app, from: "Journal", to: "Stats")
        app.pickStatsYear(year)
        let card = app.buttons["StatsRewind"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        snap("rewind-stats-row")
        card.tap()
        // The year is read (and, with Apple Intelligence, a few lines written) before the cover.
        let cover = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Here’s what you wrote down.")).firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 300), "The cover comes up")
        snap("rewind-1")
        // Near the top, clear of the last card's See All Stats.
        let forward = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.14))
        forward.tap()
        XCTAssertTrue(app.staticTexts["You showed up"].waitForExistence(timeout: 5))
        snap("rewind-2")
        // The left edge goes back.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.14)).tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        forward.tap()
        XCTAssertTrue(app.staticTexts["You showed up"].waitForExistence(timeout: 5))
        // On through the rest; a tap on the last card closes it, back to Stats.
        var cards = 2
        let close = app.buttons["Close"] // the Rewind's X: there while it's open
        let stats = app.buttons["See All Stats"] // on the last card
        var endedOnStats = false
        while close.exists, cards < 16 {
            // (A tap on a photo of "Every photo" goes on too: only a hold previews its day.)
            endedOnStats = stats.exists
            forward.tap()
            cards += 1
            sleep(2) // photos come in
            if close.exists { snap("rewind-\(cards)") }
        }
        XCTAssertFalse(close.exists, "Tapping on from the last card closes the Rewind")
        XCTAssertTrue(endedOnStats, "The last card offers Stats")
        XCTAssertTrue(card.isHittable)
        XCTAssertGreaterThan(cards, 5)
        XCTAssertFalse(app.buttons["Start Over"].exists)
        // The X closes it from anywhere.
        card.tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 60))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), "Back on Stats")
    }

    /// Today's corner has the last five days as dots, which open this month and the year above the
    /// day and put them away again. A written day opens its entry over Today; the month's name opens
    /// the Journal's Calendar, on this month however it was left; the link under the
    /// year opens Stats, on all the years, where the year's own page says how many entries it has
    /// and the share of its days with one, and can go back to an earlier year.
    func testTheLastFiveDaysOpenTheMonthAndTheYear() throws {
        let app = launch()
        let dots = app.buttons["LastFiveDays"]
        XCTAssertTrue(dots.waitForExistence(timeout: 15))
        sleep(2) // the days come in
        XCTAssertTrue((dots.value as? String)?.hasSuffix("of the last 5 days have entries.") == true, "\(dots.value ?? "")")
        // From a little way down the page, they open in sight.
        app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        for _ in 0..<3 where !dots.isHittable { app.collectionViews.firstMatch.swipeDown(velocity: .slow) }
        dots.tap()
        let calendar = Calendar.current
        let month = app.buttons[Date.now.formatted(.dateTime.month(.wide))]
        XCTAssertTrue(month.waitForExistence(timeout: 5), "This month opens")
        sleep(1)
        XCTAssertTrue(month.isHittable, "In sight")
        snap("today-month-and-year")
        let thisYear = calendar.component(.year, from: .now)
        XCTAssertTrue(app.staticTexts["YearSoFar"].label.contains(" entries so far, on "), app.staticTexts["YearSoFar"].label)

        // Yesterday (always written) opens its entry, over Today.
        let yesterday = calendar.date(byAdding: .day, value: -1, to: .now)!
        if calendar.isDate(yesterday, equalTo: .now, toGranularity: .month) {
            app.buttons[yesterday.formatted(.dateTime.weekday(.wide).month(.wide).day())].tap()
            XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10), "The day's entry opens")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(month.waitForExistence(timeout: 5), "Back is back to Today, still open")
        }

        // The month's name opens the Journal's Calendar on this month, also when it was left on another.
        let shown = app.buttons["CalendarMonth"]
        let thisMonth = Date.now.formatted(.dateTime.month(.wide).year())
        month.tap()
        XCTAssertTrue(shown.waitForExistence(timeout: 10), "It opens the Journal's Calendar")
        XCTAssertEqual(shown.label, thisMonth)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Previous month'")).firstMatch.tap()
        sleep(1)
        XCTAssertNotEqual(shown.label, thisMonth, "Turned to the month before")
        tab(app, "Today").tap()
        XCTAssertTrue(month.waitForExistence(timeout: 5), "Still open on Today")
        month.tap()
        XCTAssertTrue(shown.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertEqual(shown.label, thisMonth, "Back on this month")
        snap("calendar-from-today")
        tab(app, "Today").tap()

        let link = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Stats for [0-9,]+ entries since [0-9]{4}")).firstMatch
        for _ in 0..<3 where !link.isHittable { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
        link.tap()
        XCTAssertTrue(app.journalShowing("Stats").waitForExistence(timeout: 10), "It opens Stats")
        XCTAssertTrue(app.statTile("Words").waitForExistence(timeout: 10))
        XCTAssertTrue(app.statsYearPicked(nil).waitForExistence(timeout: 10), "On all the years")
        XCTAssertTrue(app.statTile("Photos").isHittable, "At its top")
        snap("stats-from-today")

        // The year's dots, anywhere on them, open Stats on this year (it was on all of them).
        tab(app, "Today").tap()
        let grid = app.buttons["Writing days in \(thisYear)"].firstMatch
        for _ in 0..<3 where !grid.isHittable { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
        grid.tap()
        let picked = app.statsYearPicked(thisYear)
        XCTAssertTrue(picked.waitForExistence(timeout: 10), "On this year")
        sleep(1)
        XCTAssertTrue(picked.isHittable, "In sight")
        snap("stats-year-from-today")

        // Tapped again, the dots put them away.
        tab(app, "Today").tap()
        for _ in 0..<3 where !dots.isHittable { app.collectionViews.firstMatch.swipeDown() }
        dots.tap()
        XCTAssertTrue(month.waitForNonExistence(timeout: 5), "Put away")

        tab(app, "Journal").tap()
        switchJournal(app, from: "Journal", to: "Stats")
        func summary(_ pattern: String) -> Bool {
            app.staticTexts.matching(identifier: "StatsYearSummary").matching(NSPredicate(format: "label MATCHES %@", pattern))
                .firstMatch.waitForExistence(timeout: 10)
        }
        app.pickStatsYear(thisYear)
        XCTAssertTrue(summary("[0-9,]+ entries • [0-9]+% of days"))
        snap("stats-year")
        // The demo's first entry is three years back: last year has one entry (its On This Day).
        app.pickStatsYear(thisYear - 1)
        XCTAssertTrue(app.otherElements["Writing days in \(thisYear - 1)"].waitForExistence(timeout: 10))
        XCTAssertTrue(summary("1 entry • 1% of days"))
        snap("stats-year-earlier")
    }

    /// Settings → Home Screen Widget: choosing what shows beside today's date updates the preview.
    func testWidgetSettingsPreview() throws {
        let app = launch()
        tab(app, "Settings").tap()
        XCTAssertTrue(app.staticTexts["Account Settings"].waitForExistence(timeout: 10), "Settings opens on its first heading")
        snap("settings-top")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Home Screen Widget'")).firstMatch
        for _ in 0..<4 where !row.exists { app.swipeUp() } // below Reminders and Privacy
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let previews = app.switches["Show Entry Previews"]
        XCTAssertTrue(previews.waitForExistence(timeout: 5))
        let memory = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Bruges!")).firstMatch
        let count = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "memories from this day")).firstMatch

        // Rewind without previews: how many memories, none of their text.
        app.staticTexts["Rewind"].tap()
        if previews.value as? String == "1" { previews.switches.firstMatch.tap() }
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        XCTAssertFalse(memory.exists, "No entry text")
        snap("widget-count")

        // With previews: the start of a memory.
        previews.switches.firstMatch.tap()
        XCTAssertTrue(memory.waitForExistence(timeout: 5), "The preview shows the start of a memory")
        snap("widget-entry")

        // A Prompt for You (the demo hasn't written today): the prompt, with or without previews.
        app.staticTexts["A Prompt for You"].tap()
        XCTAssertTrue(memory.waitForNonExistence(timeout: 5))
        XCTAssertFalse(count.exists)
        snap("widget-prompt")
        previews.switches.firstMatch.tap() // back to the default: no previews
    }

    /// Settings → Account → Delete Account: an in-app page with the entry count, an export, and the
    /// password; a wrong password is refused, and nothing is deleted (the test stops before the
    /// right one). TEST_RUNNER_DABBLE_DELETION_TOKEN: the free demo account's token will do.
    func testDeletingTheAccountAsksForThePasswordInTheApp() throws {
        guard let spare = ProcessInfo.processInfo.environment["DABBLE_DELETION_TOKEN"] else { throw XCTSkip("Needs TEST_RUNNER_DABBLE_DELETION_TOKEN") }
        let app = XCUIApplication()
        app.launchArguments = ["-DabbleDebugAccessToken", spare, "-DabbleServerOverride", testServer]
        app.launch()
        XCTAssertTrue(tab(app, "Settings").waitForExistence(timeout: 15))
        tab(app, "Settings").tap()
        let account = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Account'")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        account.tap()
        XCTAssertTrue(app.navigationBars["Account"].waitForExistence(timeout: 5))
        let delete = app.buttons["Delete Account…"]
        for _ in 0..<6 where !(delete.exists && delete.isHittable) { app.swipeUp() }
        snap("delete-account-row")
        delete.tap()
        XCTAssertTrue(app.buttons["Export My Entries"].waitForExistence(timeout: 10), "The page offers an export first")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'for good'")).firstMatch.exists)
        let confirm = app.buttons["Delete Account"].firstMatch
        XCTAssertFalse(confirm.isEnabled, "Nothing to confirm without the password")
        snap("delete-account-page")

        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("not-the-password")
        confirm.tap()
        let last = app.sheets.buttons["Delete Account"].exists ? app.sheets.buttons["Delete Account"] : app.buttons.matching(identifier: "Delete Account").element(boundBy: 1)
        XCTAssertTrue(last.waitForExistence(timeout: 5), "One last confirmation")
        snap("delete-account-confirm")
        last.tap()
        XCTAssertTrue(app.staticTexts["Incorrect password."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Export My Entries"].exists, "Still on the page, still signed in")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
    }

    /// A free account writes without photos or links, can delete but not edit, and has no Stats.
    /// TEST_RUNNER_DABBLE_FREE_TOKEN.
    func testFreeAccountLimits() throws {
        guard let free = ProcessInfo.processInfo.environment["DABBLE_FREE_TOKEN"] else { throw XCTSkip("Needs TEST_RUNNER_DABBLE_FREE_TOKEN") }
        let app = XCUIApplication()
        app.launchArguments = ["-DabbleDebugAccessToken", free, "-DabbleServerOverride", testServer]
        app.launch()

        // On This Day is PRO: Today says so (no throwback in its place).
        XCTAssertTrue(app.staticTexts["On This Day"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["See what you wrote on this date in past years with Dabble Me PRO."].exists)
        XCTAssertFalse(app.staticTexts["Rewind"].exists)
        snap("free-on-this-day")
        // Meanwhile, a random memory (free): the same sheet as shaking the phone.
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "for a Random Entry")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["A Random Memory"].waitForExistence(timeout: 5))
        // The journal's only entry: Open, with no arrows to step to another.
        XCTAssertTrue(app.buttons["Open"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Previous Entry"].exists)
        XCTAssertFalse(app.buttons["Next Entry"].exists)
        snap("random-only-entry")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.staticTexts["A Random Memory"].waitForNonExistence(timeout: 5))

        // Writing: no photos, no link button.
        tab(app, "Journal").tap()
        app.buttons["New Entry"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        XCTAssertTrue(app.buttons["Hashtags"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Link"].exists, "Links are PRO")
        // Photos are PRO: the button is there, and says so.
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        editor.tap()
        XCTAssertTrue(app.buttons["Add Photos"].waitForExistence(timeout: 5))
        app.buttons["Add Photos"].tap()
        XCTAssertTrue(app.staticTexts["Photos are a PRO feature"].waitForExistence(timeout: 5))
        snap("free-photos-pro")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Add Photos"].waitForExistence(timeout: 5))
        snap("free-compose-bar")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard Changes"].waitForExistence(timeout: 2) { app.buttons["Discard Changes"].tap() }

        // An entry: Delete, but no Edit.
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "A quiet walk after dinner")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        app.buttons["Actions"].tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Edit"].exists)
        snap("free-actions")
        // Delete confirms in its button: a tap turns it into "Hold to Delete", and holding it deletes.
        app.buttons["Delete"].tap()
        let hold = app.buttons["Hold to Delete"]
        XCTAssertTrue(hold.waitForExistence(timeout: 3))
        XCTAssertTrue(row.exists, "A tap alone doesn't delete")
        hold.press(forDuration: 0.6) // let go early: nothing happens
        XCTAssertTrue(hold.exists)
        sleep(1)
        snap("free-hold-released") // the red fill has emptied again
        hold.press(forDuration: 2.6)
        XCTAssertTrue(hold.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.waitForNonExistence(timeout: 10), "Holding deletes the entry")
        XCTAssertFalse(app.alerts.firstMatch.exists, "No alert after deleting")

        // Stats (from the Journal's segments): a PRO screen.
        app.buttons["JournalMode-Stats"].tap()
        // (In the Rewind's season, November to January, the page names it too.)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@ OR label ENDSWITH %@", "Stats are a PRO feature", "Stats are PRO features")).firstMatch.waitForExistence(timeout: 10))
        snap("free-stats")

        // Reminders: the daily one is for everyone.
        tab(app, "Settings").tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Push'")).firstMatch.tap()
        let daily = app.switches["Push Notifications"]
        XCTAssertTrue(daily.waitForExistence(timeout: 10))
        XCTAssertTrue(daily.isEnabled)
        snap("free-reminders")
    }

    /// A free account can open the email's page (on or off, and whether it shows a past entry);
    /// choosing more days than Sunday stays PRO. TEST_RUNNER_DABBLE_FREE_TOKEN.
    func testEmailScheduleFreeAccount() throws {
        guard let free = ProcessInfo.processInfo.environment["DABBLE_FREE_TOKEN"] else { throw XCTSkip("Needs TEST_RUNNER_DABBLE_FREE_TOKEN") }
        let app = XCUIApplication()
        app.launchArguments = ["-DabbleDebugAccessToken", free, "-DabbleServerOverride", testServer]
        app.launch()
        tab(app, "Settings").tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Email'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.isEnabled)
        row.tap()
        XCTAssertTrue(app.navigationBars["Email Notifications"].waitForExistence(timeout: 5))
        if app.switches["Email Notifications"].value as? String == "1" {
            XCTAssertTrue(app.switches["Include Past Entry"].waitForExistence(timeout: 5))
        }
        snap("email-schedule-free")
    }

    /// Shaking shows a random entry as a preview over what you're reading; Open goes to it.
    /// Settings → Shake for Random Entry: switched off, a shake does nothing.
    func testShakeCanBeSwitchedOff() throws {
        let app = launch()
        tab(app, "Settings").tap()
        let toggle = app.switches["Shake for Random Entry"]
        for _ in 0..<5 where !toggle.exists { app.swipeUp() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1", "On to begin with")
        snap("settings-shake")
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        XCUIDevice.shared.system.open(URL(string: "me.dabble.app:/shake")!) // Debug stand-in for a shake
        XCTAssertFalse(app.staticTexts["A Random Memory"].waitForExistence(timeout: 4), "Nothing comes up")
        // Back on (for the other tests), and it works again.
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertEqual(toggle.value as? String, "1")
        XCUIDevice.shared.system.open(URL(string: "me.dabble.app:/shake")!)
        XCTAssertTrue(app.staticTexts["A Random Memory"].waitForExistence(timeout: 10))
    }

    func testShakeForRandomMemory() throws {
        let app = launch()
        tab(app, "Journal").tap()
        XCTAssertFalse(app.buttons["Random Entry"].exists, "No shuffle button")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Big presentation went well")).firstMatch
        app.openTimelineEntry(row)
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))

        XCUIDevice.shared.system.open(URL(string: "me.dabble.app:/shake")!) // Debug stand-in for a shake
        XCTAssertTrue(app.staticTexts["A Random Memory"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Open"].waitForExistence(timeout: 10))
        sleep(1)
        snap("shake-memory")
        // At the foot: another random memory.
        app.buttons["Another"].tap()
        sleep(2)
        XCTAssertTrue(app.buttons["Open"].exists, "Still a memory, in the same sheet")
        snap("shake-memory-another")
        // Close: still reading the same entry underneath.
        app.buttons["Close"].tap()
        XCTAssertTrue(app.staticTexts["A Random Memory"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Entry Actions"].exists, "Still on the entry underneath")

        XCUIDevice.shared.system.open(URL(string: "me.dabble.app:/shake")!)
        XCTAssertTrue(app.buttons["Open"].waitForExistence(timeout: 10))
        sleep(1)
        app.buttons["Open"].tap()
        XCTAssertTrue(app.staticTexts["A Random Memory"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
    }

    /// Quick taps on several days all stick: saves go one at a time with the latest selection.
    func testEmailScheduleRapidTapsAllSave() throws {
        var app = launch()
        openDailyEmail(app)
        let days = ["Monday", "Tuesday", "Wednesday", "Thursday"]
        let before = days.map { (app.buttons[$0].value as? String) == "On" }
        for day in days { app.buttons[day].tap() } // as fast as XCUITest taps
        sleep(3)

        app.terminate()
        app = launch()
        openDailyEmail(app)
        for (day, wasOn) in zip(days, before) {
            XCTAssertEqual((app.buttons[day].value as? String) == "On", !wasOn, "\(day) should have flipped and been saved")
        }
        // Put them back.
        for day in days { app.buttons[day].tap() }
        sleep(3)
    }

    /// An expanded timeline row shows the edited text right after saving an edit.
    func testExpandedRowShowsEdits() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch
        let collapsed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Finally made it to Yosemite", "Show more")).firstMatch
        XCTAssertTrue(collapsed.waitForExistence(timeout: 10))
        row.tapRowText() // a long entry expands
        XCTAssertTrue(collapsed.waitForNonExistence(timeout: 5))

        row.swipeLeft()
        app.buttons["Actions"].tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10))
        app.buttons["Edit"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText(" Edited from the timeline.")
        app.buttons["Save"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Edited from the timeline")).firstMatch.waitForExistence(timeout: 10),
                      "The expanded row should show the edit")
    }

    /// A list inside a list item reads set in under it, numbered on its own, and opens in the
    /// editor the same way (it used to be web-only, and read as a bare "1." over its text).
    func testNestedListReadsAndEdits() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Planning the cabin weekend")).firstMatch
        app.scrollTo(row)
        row.tapRowText()
        // A long entry expands on the first tap and opens on the second.
        if !app.buttons["Entry Actions"].waitForExistence(timeout: 3) { row.tapRowText() }
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        let text = app.textViews.firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        let shown = text.value as? String ?? ""
        XCTAssertTrue(shown.contains("1. Food\n    1. Chili for Friday night\n    2. Pancake mix"), shown)
        XCTAssertTrue(shown.contains("2. Games\n    • Cards"), shown)
        snap("nested-list")
        app.editOpenEntry()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "Editable in the app")
        XCTAssertTrue((editor.value as? String ?? "").contains("1. Food\n    1. Chili for Friday night"))
        snap("nested-list-editing")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// Swipe left → Actions lists the entry's tags; a dated tag shows its age right there.
    func testActionsSheetShowsDatedTagAge() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Biscuit has discovered")).firstMatch
        // A short entry opens on a tap; its dated tag is a pill with its age.
        app.scrollTo(row)
        row.tapRowText()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        let pill = app.buttons.matching(NSPredicate(format: "label == %@ AND value CONTAINS %@", "Biscuit", "since entry")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 10))
        snap("entry-dated-pill")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        app.buttons["Actions"].tap()
        let tag = app.buttons.matching(identifier: "ActionsSheetTag").matching(NSPredicate(format: "label == %@", "Biscuit")).firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 10))
        XCTAssertTrue((tag.value as? String ?? "").contains("since entry"), "Dated tag shows its age")
        snap("actions-dated-tag")
        tag.tap() // searches it
        XCTAssertTrue(app.staticTexts["2 matching entries"].waitForExistence(timeout: 10)) // #Biscuit is on two
    }

    /// Hold a #tag in an open entry → Add Date: its date is set in a sheet right there, and the
    /// entry shows it as a dated pill, whose menu then offers Edit Date.
    func testHoldingAHashtagAddsItsDate() throws {
        let app = launch()
        tab(app, "Journal").tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Started a pottery class")).firstMatch
        app.scrollTo(row)
        row.tapRowText()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        let link = app.links["#newthings"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Search #newthings"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Open Link"].exists, "The tag's own menu, not iOS's link menu")
        app.buttons["Add Date"].tap()
        XCTAssertTrue(app.navigationBars["#newthings"].waitForExistence(timeout: 10), "The sheet has the tag filled in")
        snap("hashtag-add-date")
        app.buttons["Add"].tap()
        let pill = app.buttons.matching(NSPredicate(format: "label == %@ AND value CONTAINS %@", "newthings", "since entry")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "The entry shows the tag dated")
        pill.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Edit Date"].waitForExistence(timeout: 5))
        app.buttons["Edit Date"].tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 10), "A dated tag's date is changed, not added again")
        app.buttons["Cancel"].tap()

        // Put the demo back.
        tab(app, "Settings").tap()
        app.buttons["Manage Hashtags"].tap()
        let cell = app.cells.containing(.staticText, identifier: "#newthings").firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        cell.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertTrue(cell.waitForNonExistence(timeout: 10))
    }

    /// On This Day rows are the Journal's rows: swipe left for Actions.
    func testOnThisDayRowsSwipe() throws {
        let app = launch()
        let memory = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Bruges!")).firstMatch
        XCTAssertTrue(memory.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "1 year ago")).firstMatch.exists)
        memory.swipeLeft()
        XCTAssertTrue(app.buttons["Actions"].waitForExistence(timeout: 3))
        app.buttons["Actions"].tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 10))
    }
}
