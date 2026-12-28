import XCTest

/// "Before I show you: where are you on this?" and what follows it, through a
/// real server with a mock model on localhost:3000 (`ANTHROPIC_MOCK=1`,
/// `COACH_ENABLED=1`). With nothing listening there every test is skipped.
/// `-UITests` keeps the app on localhost whatever else is passed.
final class CommitFirstUITests: XCTestCase {
    private static let problem = "If 5 mol H2 react with 2 mol O2 to form water, how much water forms?"
    private static let largest = "UICTContentSizeCategoryAccessibilityXXXL"

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard relayAnswers() else { throw XCTSkip("Needs the mock relay on localhost:3000") }
    }

    private func relayAnswers() -> Bool {
        let done = DispatchSemaphore(value: 0)
        var answered = false
        let request = URLRequest(url: URL(string: "http://localhost:3000/health")!, timeoutInterval: 2)
        URLSession.shared.dataTask(with: request) { _, response, _ in
            answered = response != nil
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 4)
        return answered
    }

    // MARK: - Helpers

    @MainActor
    private func launch(_ extra: [String] = [], size: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITests", "YES", "-UseLocalServer", "YES", "-Coach", "YES", "-hasSeenOnboarding", "YES",
            "-consentVersion", "1", "-hasSeenChatInputHint", "YES", "-seenAllModeDescriptions", "YES", "-EnterShell",
            // The session ID in memory: an unsigned test build has no Keychain.
            "-EphemeralSession",
        ] + extra
        if let size { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()
        return app
    }

    @MainActor
    private func any(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    private func send(_ text: String, _ app: XCUIApplication) {
        let view = app.textViews.firstMatch
        let box = view.waitForExistence(timeout: 15) ? view : app.textFields.firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.tap()
        box.typeText(text)
        // The keyboard has a "Send" too: the composer's is above it.
        let keyboard = app.keyboards.firstMatch
        let send = app.buttons.matching(identifier: "Send").allElementsBoundByIndex
            .first { !keyboard.exists || $0.frame.minY < keyboard.frame.minY }
        XCTAssertNotNil(send)
        send?.tap()
    }

    @MainActor
    private func answer(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Oxygen runs out first'")).firstMatch
    }

    @MainActor
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "p6-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func reveals(_ choice: String) {
        let app = launch()
        send(Self.problem, app)
        XCTAssertTrue(any("commit.line", app).waitForExistence(timeout: 10), "no line on a new problem")
        // Long enough for the whole answer to arrive behind the line.
        sleep(4)
        XCTAssertFalse(answer(app).exists, "the answer showed before a tap")
        shot("line-\(choice)")
        any("commit.\(choice)", app).tap()
        XCTAssertTrue(answer(app).waitForExistence(timeout: 10), "\(choice) didn't show the answer")
        XCTAssertFalse(any("commit.line", app).exists)
        shot("revealed-\(choice)")
    }

    // MARK: - The line

    @MainActor func testIHaveAnAnswerShowsTheAnswer() { reveals("have_answer") }
    @MainActor func testQuickGuessShowsTheAnswer() { reveals("quick_guess") }
    @MainActor func testNoIdeaYetShowsTheAnswer() { reveals("no_idea") }

    /// A tap while the answer is still coming shows what is there and the
    /// rest as it arrives.
    @MainActor func testATapAtOnceKeepsStreaming() {
        let app = launch()
        send(Self.problem, app)
        let button = any("commit.no_idea", app)
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        XCTAssertTrue(answer(app).waitForExistence(timeout: 15))
    }

    @MainActor func testAMessageWithAnAttemptSkipsTheLine() {
        let app = launch()
        send(Self.problem + " I got 4 mol, is that right?", app)
        XCTAssertTrue(answer(app).waitForExistence(timeout: 15))
        XCTAssertFalse(any("commit.line", app).exists)
        shot("attempt-no-line")
    }

    @MainActor func testFlagOffShowsTheAnswerAsBefore() {
        let app = launch(["-Flag_commitFirst", "NO"])
        send(Self.problem, app)
        XCTAssertTrue(answer(app).waitForExistence(timeout: 15))
        XCTAssertFalse(any("commit.line", app).exists)
    }

    @MainActor func testTheLineAtTheLargestText() {
        let app = launch(size: Self.largest)
        send(Self.problem, app)
        let last = any("commit.no_idea", app)
        XCTAssertTrue(last.waitForExistence(timeout: 10))
        for choice in ["have_answer", "quick_guess", "no_idea"] {
            XCTAssertGreaterThanOrEqual(any("commit.\(choice)", app).frame.height, 43.9)
        }
        sleep(2)
        shot("line-largest")
        scrollBack(app)
        sleep(1)
        shot("line-largest-top")
        for _ in 0..<4 where !last.isHittable { scrollOn(app) }
        XCTAssertTrue(last.isHittable)
        shot("line-largest-end")
        last.tap()
        XCTAssertTrue(answer(app).waitForExistence(timeout: 10))
    }

    // MARK: - Your turn

    @MainActor func testYourTurnFollowsAResolvedCard() {
        let app = launch()
        send(Self.problem, app)
        XCTAssertTrue(any("commit.no_idea", app).waitForExistence(timeout: 10))
        any("commit.no_idea", app).tap()
        let choice = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Stay the same'")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 20))
        if !choice.isHittable { app.swipeUp() }
        choice.tap()
        let check = app.buttons["Check"].firstMatch
        if check.waitForExistence(timeout: 2) { check.tap() }
        let start = any("yourturn.start", app)
        XCTAssertTrue(start.waitForExistence(timeout: 20))
        sleep(2)
        shot("your-turn")
        // Inside the card, in place of its own button, and brought into view.
        for _ in 0..<4 where !start.isHittable { scrollOn(app) }
        XCTAssertTrue(start.isHittable)
        XCTAssertGreaterThanOrEqual(start.frame.height, 43.9)
        XCTAssertGreaterThanOrEqual(any("yourturn.notnow", app).frame.height, 43.9)
        XCTAssertFalse(any("card.tryone", app).exists, "the same thing is offered twice")
        start.tap()
        sleep(5)
        XCTAssertFalse(start.isHittable, "practice opened over the chat")
        shot("your-turn-practice")
    }

    // MARK: - Progress

    @MainActor private func openProgress(_ extra: [String] = [], size: String? = nil) -> XCUIApplication {
        let app = launch(["-SeedStudyDemo", "-engagement.achievements.earned", "(first_conversation, deep_diver)"] + extra,
                         size: size)
        let tab = app.tabBars.buttons["Progress"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        return app
    }

    @MainActor func testOneProgressScreenWithStudyDaysAndNoStreak() {
        let app = openProgress()
        let line = any("studydays.line", app)
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertTrue(line.label.contains("study day"), line.label)
        shot("progress-1")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Chain rule'")).count, 1)
        app.swipeUp(); sleep(1); shot("progress-2")
        app.swipeUp(); sleep(1); shot("progress-3")
        app.swipeUp(); sleep(1); shot("progress-4")
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'streak'")).count, 0)
    }

    @MainActor func testProgressAtTheLargestText() {
        let app = openProgress(size: Self.largest)
        XCTAssertTrue(any("studydays.line", app).waitForExistence(timeout: 10))
        for page in 1...6 { shot("progress-largest-\(page)"); app.swipeUp(); sleep(1) }
    }

    @MainActor func testFlagOffKeepsTheStreak() {
        let app = openProgress(["-Flag_studyDays", "NO", "-Flag_effortRewards", "NO"])
        let hub = app.buttons.matching(NSPredicate(format: "label CONTAINS 'AI literacy progress'")).firstMatch
        for _ in 0..<4 where !hub.isHittable { app.swipeUp() }
        XCTAssertTrue(hub.waitForExistence(timeout: 10))
        XCTAssertFalse(any("studydays.line", app).exists)
        shot("flag-off-progress")
        hub.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'streak'")).firstMatch
            .waitForExistence(timeout: 10))
        shot("flag-off-hub")
    }

    /// Drags the transcript down inside its visible part. The scroll view goes
    /// on under the keyboard, so a plain swipe would land on the keys.
    @MainActor
    private func scrollBack(_ app: XCUIApplication) { drag(app, from: 0.26, to: 0.46) }

    @MainActor
    private func scrollOn(_ app: XCUIApplication) { drag(app, from: 0.42, to: 0.26) }

    @MainActor
    private func drag(_ app: XCUIApplication, from: CGFloat, to: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: from))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: to)))
    }
}
