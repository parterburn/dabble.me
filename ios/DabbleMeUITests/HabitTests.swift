import XCTest

/// Draft autosave, reminders, and the Face ID lock, against a local server.
final class HabitTests: XCTestCase {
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

    func testDraftSurvivesQuittingTheApp() throws {
        var app = launch()
        // Today's button, or the Journal's + once today has an entry.
        func startWriting() {
            if app.buttons["Write Today's Entry"].waitForExistence(timeout: 15) {
                app.buttons["Write Today's Entry"].tap()
            } else {
                app.tabBars.buttons["Journal"].tap()
                app.buttons["New Entry"].tap()
            }
        }
        startWriting()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        let tip = app.buttons["Continue"]
        if tip.waitForExistence(timeout: 2) { tip.tap() }
        editor.typeText("A draft that should survive.")
        sleep(2) // autosave settles
        app.terminate()

        app = launch()
        startWriting()
        XCTAssertTrue(app.staticTexts["Restored your unsaved draft."].waitForExistence(timeout: 5))
        XCTAssertTrue((app.textViews["Entry"].value as? String ?? "").contains("A draft that should survive."))
        snap("draft-restored")

        app.buttons["Start Over"].tap()
        XCTAssertFalse((app.textViews["Entry"].value as? String ?? "").contains("A draft that should survive."))
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// A blank new entry's Prompt button shows the prompt Today showed, and Cancel offers to keep
    /// what's written as a draft.
    func testPromptShowsTodaysAndCancelCanSaveADraft() throws {
        let app = launch()
        let write = app.buttons["Write Today's Entry"]
        XCTAssertTrue(write.waitForExistence(timeout: 15))
        sleep(3) // a prompt written on the device may replace the general one
        let todays = app.buttons["TodayPrompt"].label
        XCTAssertFalse(todays.isEmpty)
        write.tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        if app.buttons["Start Over"].exists { app.buttons["Start Over"].tap(); editor.tap() }
        app.buttons["Prompt"].tap()
        let question = app.staticTexts["AskMeQuestion"]
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        XCTAssertEqual(question.label, todays, "The prompt from Today")
        snap("compose-todays-prompt")
        app.buttons["Prompt"].tap() // closes the row
        editor.typeText("Saved for later.")
        // Cancel with the keyboard up and a row open: both go down, so the question about the
        // draft (at the foot of the screen) can be seen.
        app.buttons["Prompt"].tap()
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        app.buttons["Cancel"].tap()
        let saveDraft = app.buttons["Save Draft"]
        XCTAssertTrue(saveDraft.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists, "The keyboard is down")
        XCTAssertFalse(question.exists, "The row is closed")
        snap("compose-save-draft")
        // Put away without an answer (a tap outside it), the keyboard comes back.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(saveDraft.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(saveDraft.waitForExistence(timeout: 5))
        saveDraft.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        write.tap()
        XCTAssertTrue(app.staticTexts["Restored your unsaved draft."].waitForExistence(timeout: 5))
        XCTAssertTrue((app.textViews["Entry"].value as? String ?? "").contains("Saved for later."))
        app.buttons["Start Over"].tap()
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
    }

    /// A tap on Today's prompt opens the entry with the prompt in it. Left at that, there's nothing
    /// to save or to lose.
    func testTappingTodaysPromptAnswersIt() throws {
        let app = launch()
        let prompt = app.buttons["TodayPrompt"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 15))
        sleep(3) // a prompt written on the device may replace the general one
        let question = prompt.label
        prompt.tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue((editor.value as? String ?? "").hasPrefix(question))
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5), "Nothing to lose, so no question")

        prompt.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        editor.typeText("A fox.")
        XCTAssertEqual(editor.value as? String, question + "\nA fox.")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Discard"].waitForExistence(timeout: 5))
        app.buttons["Discard"].tap()
    }

    func testRemindersScheduleNotifications() throws {
        let app = launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.tabBars.buttons["Settings"].tap()
        // Reminders is two rows, each to a page of its own: Push and Email.
        let push = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Push'")).firstMatch
        XCTAssertTrue(push.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Email'")).firstMatch.exists)
        push.tap()
        let daily = app.switches["Push Notifications"]
        XCTAssertTrue(daily.waitForExistence(timeout: 10))
        if (daily.value as? String) != "1" { daily.switches.firstMatch.tap() }
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        // Its days, and its own entry previews switch; which entries can show is on Past
        // Entries, for every kind of reminder.
        XCTAssertTrue(app.buttons["Saturday"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["Show Entry Previews"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["Limit Entries to the Past Year"].exists)

        let scheduled = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", "[1-9][0-9]* reminders scheduled")).firstMatch
        XCTAssertTrue(scheduled.waitForExistence(timeout: 15), "Turning reminders on should schedule notifications")
        snap("reminders-settings")
        // Fewer days, fewer reminders: with only the weekend on, two weeks ahead hold four.
        for day in ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"] {
            let button = app.buttons[day]
            if (button.value as? String) == "On" { button.tap() }
        }
        let weekend = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", "[1-4] reminders scheduled")).firstMatch
        XCTAssertTrue(weekend.waitForExistence(timeout: 15), "Only the weekend's reminders are scheduled")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Push' AND label CONTAINS 'Weekends'")).firstMatch.waitForExistence(timeout: 5))
        // Every day again, for the other tests.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Push'")).firstMatch.tap()
        for day in ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"] { app.buttons[day].tap() }
    }

    /// The daily reminder as it arrives: the entry to look back on. Touch and
    /// hold it for Read the Memory, which opens that entry.
    func testDailyReminderShowsAMemoryAndOpensIt() throws {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let app = launch(["-DabbleDebugReminderSoon", "YES"])
        XCTAssertTrue(app.tabBars.buttons["Settings"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Settings"].tap()
        // On (it may be already, from an earlier run): the first one comes twelve seconds after
        // it's scheduled, by which time the app is in the background.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Push'")).firstMatch.tap()
        let daily = app.switches["Push Notifications"]
        XCTAssertTrue(daily.waitForExistence(timeout: 10))
        if (daily.value as? String) != "1" {
            daily.switches.firstMatch.tap()
            let allow = springboard.buttons["Allow"]
            if allow.waitForExistence(timeout: 3) { allow.tap() }
        }
        XCUIDevice.shared.press(.home)
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "Rewind ·", "On This Day ·")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 25), "The reminder arrives")
        snap("reminder-banner")
        XCTAssertFalse(banner.label.contains("How was your day?"), "The memory is the notification: \(banner.label)")
        banner.press(forDuration: 1.2)
        let read = springboard.buttons["Read the Memory"]
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        snap("reminder-expanded")
        read.tap()
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 15), "The memory opens")
    }

    /// Needs Face ID enrolled on the simulator and a host-side helper that sends one face match
    /// whenever this test creates `$DABBLE_DEBUG_DIR/faceid-match` (see ios/README.md).
    func testFaceIDLockLocksAndUnlocks() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["DABBLE_FACE_ID"] == "1", let dir = env["DABBLE_DEBUG_DIR"] else {
            throw XCTSkip("Set TEST_RUNNER_DABBLE_FACE_ID=1 and TEST_RUNNER_DABBLE_DEBUG_DIR with the face-match helper running")
        }
        func matchFace() {
            FileManager.default.createFile(atPath: "\(dir)/faceid-match", contents: Data())
        }
        let app = launch(["-lock.enabled", "YES", "-DabbleLockGrace", "0"])
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let locked = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Unlock with")).firstMatch
        let journal = app.tabBars.buttons["Journal"]

        XCTAssertTrue(locked.waitForExistence(timeout: 15), "The app should open locked")
        if springboard.buttons["OK"].waitForExistence(timeout: 3) { springboard.buttons["OK"].tap() } // Face ID permission
        matchFace()
        XCTAssertTrue(journal.waitForExistence(timeout: 15), "Face ID should unlock the app")

        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(locked.waitForExistence(timeout: 10), "Coming back should lock again")
        snap("locked")
        sleep(2)
        XCTAssertTrue(locked.exists, "It should stay locked until Face ID succeeds")
        matchFace()
        XCTAssertTrue(journal.waitForExistence(timeout: 15), "And unlock again with Face ID")
    }
}
