import XCTest

/// R2 fixes, section 9: the two-screen first run up to a first answer, and
/// test dates, reminders and a review in Study.
///
/// The tests that need an answer talk to a relay on localhost:3000 running
/// with `ANTHROPIC_MOCK=1`, and are skipped where there is none.
final class ReturnUITests: XCTestCase {
    private static let wait: TimeInterval = 20
    private static let largest = "UICTContentSizeCategoryAccessibilityXXXL"

    override func setUpWithError() throws { continueAfterFailure = false }

    // MARK: - Helpers

    private func requireRelay() throws {
        let answered = expectation(description: "relay")
        nonisolated(unsafe) var isUp = false
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:3000/api/health")!) { _, response, _ in
            isUp = (response as? HTTPURLResponse)?.statusCode == 200
            answered.fulfill()
        }.resume()
        wait(for: [answered], timeout: 5)
        try XCTSkipUnless(isUp, "No mock relay on localhost:3000")
    }

    @MainActor
    private func launch(_ arguments: [String], contentSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-UITests", "YES", "-UseLocalServer", "YES", "-hasSeenChatInputHint", "YES",
                                "-seenAllModeDescriptions", "YES"] + arguments
        if let contentSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize] }
        app.launch()
        return app
    }

    private static let live = ["-UITestsLiveFetches", "-CountRequests", "YES"]
    /// A new install. `-ResetConsent` and not the argument domain, so what the
    /// flow writes is read back.
    private static let fresh = ["-ResetConsent"]
    private static let agreed = ["-hasSeenOnboarding", "YES", "-consentVersion", "1"]

    @MainActor
    private func find(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func containing(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    private func see(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: Self.wait), "Missing: \(what)", file: file, line: line)
    }

    @MainActor
    private func scroll(_ app: XCUIApplication, to element: XCUIElement, swipes: Int = 12, from: CGFloat = 0.6) {
        for _ in 0..<swipes where !(element.exists && element.isHittable) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from - 0.3)))
        }
    }

    @MainActor
    private func shot(_ name: String) {
        // Past the 0.3 s slide between steps.
        RunLoop.current.run(until: Date().addingTimeInterval(0.7))
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "p7-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func typeAge(_ app: XCUIApplication, _ age: String) {
        let field = app.textFields["onboarding.ageField"]
        see(field, "the age field")
        field.tap()
        field.typeText(age)
        find(app, "onboarding.ageContinue").tap()
    }

    /// `requests=<n>;session=<yes|no>;install=<yes|no>` (`DebugGateProbe`).
    @MainActor
    private func assertNothingMadeOrSent(_ app: XCUIApplication, _ moment: String) {
        let end = Date().addingTimeInterval(2.5)
        repeat {
            XCTAssertEqual(find(app, "debug.gateProbe").value as? String, "requests=0;session=no;install=no", moment)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        } while Date() < end
    }

    @MainActor
    private func send(_ app: XCUIApplication, _ text: String) {
        let composer = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == 'Message' AND (elementType == %d OR elementType == %d)",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
        see(composer, "the composer")
        composer.tap()
        composer.typeText(text)
        let buttons = app.buttons.matching(NSPredicate(format: "label == 'Send'"))
        see(buttons.firstMatch, "Send")
        let keyboard = app.keyboards.firstMatch
        let inApp = buttons.allElementsBoundByIndex.first { !keyboard.exists || $0.frame.maxY <= keyboard.frame.minY + 1 }
        (inApp ?? buttons.firstMatch).tap()
    }

    /// Settings is in the chat's More menu.
    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        find(app, "chat.more").tap()
        see(app.buttons["Settings"].firstMatch, "Settings in the More menu")
        app.buttons["Settings"].firstMatch.tap()
    }

    // MARK: - No Home

    /// Section 9 item 4: a launch opens in Ask, whose empty chat greets and
    /// says the next step; no Home button is left.
    @MainActor
    func testAskGreetsAndThereIsNoHome() {
        let app = launch(Self.agreed + ["-Coach", "YES"])
        let line = find(app, "ask.nextLine")
        see(line, "the greeting in Ask")
        XCTAssertTrue(line.label.hasSuffix("Start with one problem you're working on."), line.label)
        XCTAssertFalse(find(app, "ask.nextStep").exists, "The message box is a new student's next step")
        XCTAssertFalse(app.buttons["home.chat"].exists)
        shot("30-ask-new")
        // Newer Xcodes tap the middle of a button that can't be reached.
        for name in ["History", "New chat", "More"] {
            XCTAssertTrue(app.buttons[name].firstMatch.isHittable, "\(name) can't be reached")
        }
        XCTAssertTrue(find(app, "chat.modeMenu").isHittable)
        find(app, "chat.more").tap()
        see(app.buttons["Settings"].firstMatch, "the More menu")
        XCTAssertFalse(app.buttons["Home"].exists, "Home is still in the More menu")
        shot("31-more-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
        app.tabBars.buttons["Learn AI"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Home"].waitForExistence(timeout: 2), "Home is still on Learn AI")
        app.terminate()

        // On the way through the course: the next lesson.
        let lessons = launch(Self.agreed + ["-Coach", "YES", "-SeedCompleted", "u1_l1"])
        let next = find(lessons, "ask.nextStep")
        see(next, "the next lesson in Ask")
        XCTAssertTrue(next.label.hasPrefix("Continue"), next.label)
        shot("32-ask-lesson")
        lessons.terminate()

        // A topic is ready: that first, at every size.
        for size in [nil, Self.largest] {
            let app = launch(Self.agreed + ["-Coach", "YES", "-SeedReviews", "YES"], contentSize: size)
            let ready = find(app, "ask.nextStep")
            see(ready, "what is ready, in Ask")
            XCTAssertTrue(ready.label.hasPrefix("Practice "), ready.label)
            scroll(app, to: ready)
            XCTAssertTrue(ready.isHittable)
            shot("33-ask-ready" + (size == nil ? "" : "-AX5"))
            if size == nil {
                ready.tap()
                XCTAssertTrue(ready.waitForNonExistence(timeout: Self.wait) || !ready.isHittable, "Practice didn't open")
            }
            app.terminate()
        }
    }

    // MARK: - First run

    @MainActor
    func testTwoScreensThenAFirstAnswer() throws {
        try requireRelay()
        let app = launch(Self.fresh + Self.live)

        // Screen 1.
        see(app.textFields["onboarding.ageField"], "the age screen, first")
        XCTAssertFalse(find(app, "onboarding.continue").exists, "Meet Merc is no longer a screen of its own")
        assertNothingMadeOrSent(app, "on the age screen")
        shot("01-age")
        typeAge(app, "15")

        // Screen 2: "Not now" and back, then the one agree control.
        see(find(app, "onboarding.welcome"), "Meet Merc and the agreement")
        XCTAssertTrue(find(app, "onboarding.policy").isHittable, "The policy link is on screen")
        assertNothingMadeOrSent(app, "on the agreement")
        shot("02-meet-merc")
        XCTAssertEqual(app.switches.count, 0, "One agree control, not a switch and a button")
        find(app, "onboarding.notNow").tap()
        see(find(app, "onboarding.paused"), "the paused screen")
        assertNothingMadeOrSent(app, "after Not now")
        find(app, "onboarding.review").tap()
        see(find(app, "onboarding.agree"), "the agreement again")
        find(app, "onboarding.agree").tap()

        // Ask, ready for a question.
        see(app.staticTexts["Get the answer. Check it. Prove you know it."], "Ask's empty state")
        XCTAssertFalse(find(app, "onboarding.limitsAck").exists)
        shot("03-ask")
        send(app, "Why do objects fall at the same speed?")
        // A new question gets the commit line first (`commitFirst`), with no
        // card under an answer that isn't on screen yet.
        see(find(app, "commit.line"), "the commit line over the first answer")
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        XCTAssertFalse(find(app, "chat.limits.done").exists, "The card came before the answer")
        shot("26-first-commit-line")
        find(app, "commit.no_idea").tap()
        see(find(app, "chat.limits.done"), "What Merc can't do, with the first answer")
        shot("04-first-answer")
        // The card goes under the answer and moves nothing: the question and
        // the answer's first line are where the send put them.
        let asked = containing(app, "Why do objects fall")
        XCTAssertTrue(asked.isHittable, "The card pushed the first question out of view")
        let foot = find(app, "chat.aiLabel").frame.minY
        XCTAssertLessThan(asked.frame.minY, foot / 2)
        XCTAssertGreaterThan(find(app, "merc.limits").frame.minY, asked.frame.maxY + 40, "No room for the answer above the card")
        // The keyboard goes, then the end of the thread.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        scroll(app, to: find(app, "chat.limits.done"))
        shot("05-limits-card")
        find(app, "chat.limits.done").tap()
        XCTAssertTrue(find(app, "chat.limits.done").waitForNonExistence(timeout: 5))

        // Once.
        send(app, "And on the Moon?")
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        XCTAssertFalse(find(app, "chat.limits.done").exists, "The card shows once")

        // It stays in Settings, beside the counts' off switch.
        openSettings(app)
        let limits = find(app, "settings.limits")
        scroll(app, to: limits)
        limits.tap()
        see(containing(app, "call or text 988"), "the limits in Settings")
        shot("06-settings-limits")
        app.navigationBars.buttons.firstMatch.tap()
        let choices = find(app, "settings.privacyChoices")
        scroll(app, to: choices)
        choices.tap()
        let counts = app.switches["settings.usageCounts"]
        scroll(app, to: counts)
        see(counts, "the usage counts switch")
        shot("07-privacy-choices")
    }

    @MainActor
    func testSecondScreenFitsASmallPhoneAndScrollsAtTheLargestText() {
        // A 375x667 iPhone less its status bar.
        // Through the age screen, so the row about usage counts is there too.
        let small = launch(Self.fresh + ["-UITestsLiveFetches", "-GateSize", "375x647"])
        typeAge(small, "15")
        let agree = find(small, "onboarding.agree")
        let policy = find(small, "onboarding.policy")
        see(agree, "Agree")
        see(policy, "the policy link")
        shot("08-meet-merc-375x667")
        XCTAssertTrue(policy.isHittable && agree.isHittable)
        XCTAssertTrue(containing(small, "The app also sends usage counts").exists)
        XCTAssertFalse(small.scrollViews.firstMatch.exists, "Everything fits, so nothing scrolls")
        XCTAssertLessThanOrEqual(policy.frame.maxY, agree.frame.minY, "The rows run under the button")
        let window = small.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(find(small, "onboarding.welcome").frame.minY, (window.height - 667) / 2,
                                    "The heading is cut off at the top")
        XCTAssertLessThanOrEqual(find(small, "onboarding.notNow").frame.maxY, (window.height + 667) / 2 + 20)
        small.terminate()

        for size in [nil, "375x647"] {
            let app = launch(Self.fresh + ["-GateStep", "welcome"] + (size.map { ["-GateSize", $0] } ?? []),
                             contentSize: Self.largest)
            let agree = find(app, "onboarding.agree")
            see(agree, "Agree at AX5")
            XCTAssertGreaterThan(agree.frame.height, 70, "The AX5 text size didn't apply")
            XCTAssertTrue(agree.isHittable, "Agree isn't reachable at AX5")
            shot("09-meet-merc-AX5" + (size.map { "-" + $0 } ?? ""))
            let policy = find(app, "onboarding.policy")
            // From above the pinned buttons, which take half the screen here.
            scroll(app, to: policy, swipes: 40, from: 0.45)
            XCTAssertTrue(policy.isHittable, "The rows don't scroll to their end")
            shot("10-meet-merc-AX5-end" + (size.map { "-" + $0 } ?? ""))
            app.terminate()
        }
    }

    @MainActor
    func testUnderThirteenStopsBeforeTheAgreement() {
        let app = launch(Self.fresh + Self.live)
        typeAge(app, "12")
        see(find(app, "onboarding.underThirteen"), "the stop screen")
        XCTAssertFalse(find(app, "onboarding.agree").exists)
        assertNothingMadeOrSent(app, "behind the stop")

        // Opened again: still the stop, still nothing made or sent.
        app.terminate()
        let again = launch(Self.live + ["-KeepKeychain"])
        see(find(again, "onboarding.underThirteen"), "the stop screen after a relaunch")
        XCTAssertFalse(find(again, "onboarding.ageField").exists || find(again, "onboarding.agree").exists)
        assertNothingMadeOrSent(again, "behind the stop after a relaunch")
    }

    // MARK: - Study

    @MainActor
    private func openStudy(_ extra: [String] = [], contentSize: String? = nil) -> XCUIApplication {
        let app = launch(Self.agreed + ["-Coach", "YES", "-SeedReviews", "YES"] + extra, contentSize: contentSize)
        // firstMatch: the tab bar can hold two while it settles.
        let study = app.tabBars.buttons["Study"].firstMatch
        see(study, "the Study tab")
        study.tap()
        return app
    }

    @MainActor
    func testTestDateThenReminderQuestionThenRemove() {
        let app = openStudy()
        let ready = find(app, "study.review")
        scroll(app, to: ready)
        see(ready, "a topic ready for review")
        shot("11-study-ready")
        app.tabBars.buttons["Progress"].firstMatch.tap()
        see(containing(app, "Ready now: 2 short problems"), "both topics, with no date")
        app.tabBars.buttons["Study"].firstMatch.tap()

        let add = find(app, "study.addTestDate")
        scroll(app, to: add)
        XCTAssertFalse(app.switches["study.reminders"].exists, "Reminders are offered after a date, not before")
        add.tap()
        see(find(app, "testDate.save"), "the date sheet")
        shot("12-test-date")
        find(app, "testDate.save").tap()
        see(find(app, "testDate.remindMe"), "the reminder question, right after the date")
        shot("13-reminder-question")
        find(app, "testDate.remindMe").tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 6) {
            shot("14-ios-asks")
            allow.tap()
        }
        let reminders = app.switches["study.reminders"]
        scroll(app, to: reminders)
        see(reminders, "the reminder switch")
        shot("15-study-with-date")

        // Progress goes by the same date, set for the first saved subject:
        // Chemistry waits for its first planned day, and Math is still ready.
        app.tabBars.buttons["Progress"].firstMatch.tap()
        see(app.staticTexts["Ready now: a first problem on Chain rule."], "what is ready, by the test date")
        shot("25-progress-with-date")
        app.tabBars.buttons["Study"].firstMatch.tap()

        let test = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Math, Test' OR label BEGINSWITH 'Chemistry, Test'")).firstMatch
        for _ in 0..<4 where !(test.exists && test.isHittable) { app.swipeDown() }
        see(test, "the test in the list")
        test.tap()
        see(find(app, "testDate.remove"), "Remove")
        shot("16-change-date")
        find(app, "testDate.remove").tap()
        XCTAssertTrue(test.waitForNonExistence(timeout: 5), "The date is gone from the list")
    }

    @MainActor
    func testPrivacyChoicesOffersRemindersOnlyAfterATestDate() {
        let app = openStudy()
        func openPrivacyChoices(_ name: String) {
            app.tabBars.buttons["Ask"].firstMatch.tap()
            openSettings(app)
            let choices = find(app, "settings.privacyChoices")
            scroll(app, to: choices)
            choices.tap()
            // The words about dates, then where the switch would be.
            let words = containing(app, "A test date you set")
            scroll(app, to: words)
            see(words, "what is kept about test dates")
            // On past the switch's place, to the row under it: iOS 18 makes
            // no row it doesn't show, so a switch below the screen would
            // count as missing, and so would one that shouldn't be there.
            let policy = containing(app, "Read the full privacy policy")
            scroll(app, to: policy)
            see(policy, "the end of the list")
            shot(name)
        }
        openPrivacyChoices("23-privacy-no-date")
        XCTAssertFalse(app.switches["settings.reviewReminders"].exists, "No reminders before a test date")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()

        app.tabBars.buttons["Study"].firstMatch.tap()
        let add = find(app, "study.addTestDate")
        scroll(app, to: add)
        add.tap()
        see(find(app, "testDate.save"), "the date sheet")
        find(app, "testDate.save").tap()
        see(find(app, "testDate.noReminder"), "the reminder question")
        find(app, "testDate.noReminder").tap()

        openPrivacyChoices("24-privacy-with-date")
        see(app.switches["settings.reviewReminders"], "the switch, now that there is a date")
    }

    @MainActor
    func testReviewIsOneNewQuestion() throws {
        try requireRelay()
        let app = openStudy(["-UITestsLiveFetches"])
        let ready = find(app, "study.review")
        scroll(app, to: ready)
        ready.tap()
        see(app.buttons["Check my answer"], "one practice question")
        shot("17-review-question")
    }

    @MainActor
    func testStudyAtTheLargestText() {
        let app = openStudy(contentSize: Self.largest)
        let add = find(app, "study.addTestDate")
        scroll(app, to: find(app, "study.review"), swipes: 30)
        shot("18-study-AX5")
        scroll(app, to: add, swipes: 30)
        XCTAssertTrue(add.isHittable)
        shot("19-study-AX5-dates")
        add.tap()
        let save = find(app, "testDate.save")
        see(save, "the date sheet at AX5")
        shot("20-test-date-AX5")
        scroll(app, to: save, swipes: 20)
        XCTAssertTrue(save.isHittable)
        save.tap()
        see(find(app, "testDate.remindMe"), "the reminder question")
        shot("21-reminder-AX5")
        let no = find(app, "testDate.noReminder")
        scroll(app, to: no, swipes: 20)
        XCTAssertTrue(no.isHittable)
        shot("22-reminder-AX5-end")
        no.tap()
    }
}
