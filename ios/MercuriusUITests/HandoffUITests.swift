import XCTest

/// One host hands the chat to another (docs/merc-motion/HANDOFFS.md): the
/// whole scene for each of them, Skip, the words afterwards, and the app
/// killed in the middle. The real app, answered on the device.
final class HandoffUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// `kept`: chats on disk, as a student has them, for a second launch.
    @MainActor
    private func launch(_ extra: [String] = [], kept: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasSeenOnboarding", "YES",
            "-consentVersion", "1",
            "-hasSeenChatInputHint", "YES",
            "-DailyDebateReminderOffer", "NO",
            "-StubRelay", "-EphemeralSession", "YES", "-Coach", "YES", "-Flag_commitFirst", "NO",
        ] + (kept ? [] : ["-UITests", "YES"]) + extra
        app.launch()
        let tab = app.tabBars.buttons["Ask"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "the Ask tab")
        tab.tap()
        return app
    }

    /// Nobody met. Launch arguments win over what a run before this one saved.
    private static let nobodyMet = [
        "-seenModeDescription.debate", "NO", "-seenModeDescription.discussion", "NO", "-seenHandoff.merc", "NO",
        "-seenModeDescription.socratic", "YES",
    ]

    @MainActor
    private func find(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func newChat(_ mode: String, _ app: XCUIApplication) {
        app.buttons["New chat"].firstMatch.tap()
        let item = app.buttons[mode].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "\(mode) in the New chat menu")
        item.tap()
    }

    @MainActor
    private func waitForMode(_ mode: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let pill = find(app, "chat.modeMenu")
        let came = expectation(for: NSPredicate(format: "label == %@", "Mode: \(mode)"), evaluatedWith: pill)
        XCTAssertEqual(XCTWaiter().wait(for: [came], timeout: 10), .completed,
                       "\(pill.label), not \(mode)", file: file, line: line)
    }

    /// The scene to its end, and Start: the chat is there to type in.
    @MainActor
    private func watchToTheEnd(_ mode: String, _ app: XCUIApplication) {
        let start = find(app, "handoff.start")
        XCTAssertTrue(start.waitForExistence(timeout: 15), "the end of the scene to \(mode)")
        XCTAssertTrue(start.isHittable)
        start.tap()
        XCTAssertTrue(start.waitForNonExistence(timeout: 5), "Start left the scene up")
        waitForMode(mode, app)
        let field = app.textFields["Message"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5) && field.isHittable, "the message box after the scene")
    }

    @MainActor
    func testMarsComesInAndMercComesBack() {
        let app = launch(Self.nobodyMet)
        newChat("Debate", app)
        watchToTheEnd("Debate", app)
        find(app, "chat.modeMenu").tap()
        let guide = app.buttons["Guide me first"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 10), "the mode sheet")
        guide.tap()
        watchToTheEnd("Guide me first", app)
    }

    @MainActor
    func testLunaComesIn() {
        let app = launch(Self.nobodyMet)
        newChat("Discussion", app)
        watchToTheEnd("Discussion", app)
    }

    /// Skip is there from the first moment and lands on the same page. What
    /// Debate is for can still be read, in words, in the mode sheet.
    @MainActor
    func testSkipLandsAndTheExplanationIsStillThere() {
        let app = launch(Self.nobodyMet)
        newChat("Debate", app)
        let skip = find(app, "handoff.skip")
        XCTAssertTrue(skip.waitForExistence(timeout: 5), "no Skip")
        XCTAssertGreaterThanOrEqual(skip.frame.height, 44)
        skip.tap()
        XCTAssertTrue(skip.waitForNonExistence(timeout: 5), "Skip left the scene up")
        waitForMode("Debate", app)

        find(app, "chat.modeMenu").tap()
        let what = app.buttons["What it's for: Debate"]
        XCTAssertTrue(what.waitForExistence(timeout: 10), "nowhere to read what Debate is for")
        what.tap()
        XCTAssertTrue(app.buttons["Got it"].waitForExistence(timeout: 10), "the info button explained nothing")
    }

    /// Someone who has been met comes in without a page to read.
    @MainActor
    func testAShortOneNeedsNoTap() {
        let app = launch(["-seenAllModeDescriptions", "YES"])
        newChat("Debate", app)
        waitForMode("Debate", app)
        XCTAssertTrue(find(app, "handoff.scene").waitForNonExistence(timeout: 5), "a short one ends by itself")
        XCTAssertFalse(find(app, "handoff.start").exists)
    }

    /// Killed at any moment of the scene, the app opens in the chat that was
    /// picked, with nothing over it, and he counts as met.
    @MainActor
    func testKilledInTheMiddleItOpensInTheNewChat() {
        for seconds in [1.0, 4, 7] {
            let app = launch(Self.nobodyMet, kept: true)
            // Another host first: the run before this one ended in a debate.
            if find(app, "chat.modeMenu").label == "Mode: Debate" {
                newChat("Ask a question", app)
                let skip = find(app, "handoff.skip")
                if skip.waitForExistence(timeout: 5) { skip.tap() }
                XCTAssertTrue(skip.waitForNonExistence(timeout: 5))
            }
            newChat("Debate", app)
            Thread.sleep(forTimeInterval: seconds)
            app.terminate()

            let again = launch(["-seenHandoff.merc", "YES", "-seenModeDescription.socratic", "YES"], kept: true)
            waitForMode("Debate", again)
            XCTAssertFalse(find(again, "handoff.scene").exists, "a scene over the chat after \(seconds) s")
            newChat("Ask a question", again)
            waitForMode("Answer first", again)
            XCTAssertTrue(find(again, "handoff.scene").waitForNonExistence(timeout: 5))
            newChat("Debate", again)
            XCTAssertFalse(find(again, "handoff.start").waitForExistence(timeout: 9), "Mars was met before the kill")
            waitForMode("Debate", again)
            again.terminate()
        }
    }
}
