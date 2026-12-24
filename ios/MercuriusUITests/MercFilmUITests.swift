import XCTest

/// The walks filmed before and after a change to Merc's motion
/// (docs/merc-motion/REVIEW.md): the same taps at the same pace each time.
/// Run with a screen recording; they check only that the walk went through.
final class MercFilmUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ extra: [String], seen: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-UITests", "YES",
            "-hasSeenOnboarding", seen ? "YES" : "NO",
            "-consentVersion", seen ? "1" : "0",
            "-hasSeenChatInputHint", "YES",
            "-seenAllModeDescriptions", "YES",
            "-EphemeralSession", "YES",
            "-Coach", "YES",
            "-StubRelay",
        ] + extra
        app.launch()
        return app
    }

    @MainActor
    private func ask(_ app: XCUIApplication) {
        let tab = app.tabBars.buttons["Ask"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "the Ask tab")
        tab.tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == 'Message' AND (elementType == %d OR elementType == %d)",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the composer")
        field.tap()
        field.typeText("How much water do 5 mol of H2 and 2 mol of O2 make?")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Send'")).firstMatch.tap()
    }

    /// A slow reply, a long wait, a streamed answer, the card, a miss, and
    /// the second question got right.
    @MainActor
    func testAskWalk() {
        let app = launch(["-StubSlow", "-StubFullestCard", "-Flag_commitFirst", "NO"])
        ask(app)
        // Looking for an element holds the app's main thread, and the film
        // with it: nothing is asked while the answer is on its way.
        Thread.sleep(forTimeInterval: 13)
        let first = app.buttons["card.option.A"]
        XCTAssertTrue(first.waitForExistence(timeout: 40), "the card")
        first.tap()
        Thread.sleep(forTimeInterval: 5)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'You picked'")).firstMatch
            .waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 3)
        app.buttons["card.option.B"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["card.asked"].waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 3)
    }

    /// The short answer, the commit line, a right first answer, then a
    /// problem of the student's own, answered right.
    @MainActor
    func testRightAnswerWalk() {
        let app = launch(["-StubSlow"])
        ask(app)
        let noIdea = app.buttons["commit.no_idea"]
        XCTAssertTrue(noIdea.waitForExistence(timeout: 10), "the commit line")
        Thread.sleep(forTimeInterval: 2.5)
        noIdea.tap()
        Thread.sleep(forTimeInterval: 9)
        let right = app.buttons["card.option.B"]
        XCTAssertTrue(right.waitForExistence(timeout: 40), "the card")
        Thread.sleep(forTimeInterval: 2)
        right.tap()
        let practice = app.buttons["Your turn: one like it"]
        XCTAssertTrue(practice.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 2.5)
        practice.tap()
        let option = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'B, O'")).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 2)
        option.tap()
        let check = app.buttons.matching(NSPredicate(format: "label == 'Check my answer'")).firstMatch
        if check.waitForExistence(timeout: 2) { check.tap() }
        Thread.sleep(forTimeInterval: 3)
    }

    /// Practice got wrong: the verdict, then Merc's question, which comes
    /// seconds later under it, then the next problem. Everything that comes
    /// in has to come into view by itself.
    @MainActor
    func testPracticeMissWalk() {
        let app = launch(["-StubSlow"])
        ask(app)
        let noIdea = app.buttons["commit.no_idea"]
        XCTAssertTrue(noIdea.waitForExistence(timeout: 10), "the commit line")
        noIdea.tap()
        let right = app.buttons["card.option.B"]
        XCTAssertTrue(right.waitForExistence(timeout: 40), "the card")
        Thread.sleep(forTimeInterval: 1.5)
        right.tap()
        let practice = app.buttons["Your turn: one like it"]
        XCTAssertTrue(practice.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1)
        practice.tap()
        let wrong = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'A, H'")).firstMatch
        XCTAssertTrue(wrong.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        wrong.tap()
        app.buttons.matching(NSPredicate(format: "label == 'Check my answer'")).firstMatch.tap()
        Thread.sleep(forTimeInterval: 5)
        let last = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'C, 3'")).firstMatch
        XCTAssertTrue(last.exists, "Merc's question")
        XCTAssertTrue(app.windows.firstMatch.frame.contains(last.frame), "Merc's question came in under the lower edge")
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Try another"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 3)
    }

    /// What a student does while he is on his way: scrolls under him, opens
    /// the keyboard, goes to another tab and back, taps before he lands.
    @MainActor
    func testRestlessWalk() { restless([]) }

    /// The same with Reduce Motion: he never moves, and he is never gone.
    @MainActor
    func testRestlessStillWalk() { restless(["-MercReduceMotion", "YES"]) }

    @MainActor
    private func restless(_ extra: [String]) {
        let app = launch(["-StubFullestCard", "-Flag_commitFirst", "NO"] + extra)
        ask(app)
        let first = app.buttons["card.option.A"]
        XCTAssertTrue(first.waitForExistence(timeout: 40), "the card")
        /// From one height of the screen to another, by hand and slowly.
        func drag(_ from: CGFloat, _ to: CGFloat) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: from))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: to)),
                        withVelocity: 260, thenHoldForDuration: 0.2)
            Thread.sleep(forTimeInterval: 0.8)
        }
        // Up under the bar at the top, and down under the composer.
        drag(0.7, 0.25)
        drag(0.7, 0.5)
        drag(0.3, 0.75)
        drag(0.3, 0.6)
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Message'")).firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.5)
        drag(0.3, 0.5)
        // Down into the keyboard, which goes with the finger. Asked of the tab
        // bar: with the Mac's keyboard there is one, but not on the screen.
        let progress = app.tabBars.buttons["Progress"]
        for _ in 0..<3 where !progress.isHittable { drag(0.3, 0.97) }
        XCTAssertTrue(progress.isHittable, "the keyboard won't go away")
        progress.tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(progress.isSelected, "Progress didn't open")
        app.tabBars.buttons["Ask"].tap()
        Thread.sleep(forTimeInterval: 1.5)
        drag(0.6, 0.4)
        if first.exists, first.isHittable { first.tap() }
        Thread.sleep(forTimeInterval: 2.5)
    }

    /// The Ask exchange as fast as the relay can be, tapped as soon as there
    /// is something to tap.
    @MainActor
    func testFastWalk() {
        let app = launch(["-Flag_commitFirst", "NO"])
        ask(app)
        let right = app.buttons["card.option.B"]
        XCTAssertTrue(right.waitForExistence(timeout: 40), "the card")
        right.tap()
        Thread.sleep(forTimeInterval: 3)
    }

    /// The largest text, and Reduce Motion.
    @MainActor
    func testLargeAndStillWalk() {
        for extra in [["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"], ["-MercReduceMotion", "YES"]] {
            let app = launch(["-StubSlow", "-Flag_commitFirst", "NO"] + extra)
            ask(app)
            let right = app.buttons["card.option.B"]
            XCTAssertTrue(right.waitForExistence(timeout: 40), "the card")
            Thread.sleep(forTimeInterval: 2)
            if !right.isHittable { app.scrollViews.firstMatch.swipeUp() }
            right.tap()
            Thread.sleep(forTimeInterval: 3)
            app.terminate()
        }
    }

    /// Meet Merc from its first frame, left alone.
    @MainActor
    func testMeetMercWalk() {
        for flow in [["-Flag_shortOnboarding", "NO", "-GateStep", "meet"], ["-GateStep", "welcome"]] {
            let app = launch(flow, seen: false)
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(
                format: "label CONTAINS 'Merc'")).firstMatch.waitForExistence(timeout: 30))
            Thread.sleep(forTimeInterval: 6)
            app.terminate()
        }
    }

    /// First Light from its first frame into the age screen, left alone, and
    /// then a launch after it.
    @MainActor
    func testFirstLightWalk() {
        for extra in [["-FirstLight", "YES", "-GateStep", "age"], ["-GateStep", "age"]] {
            let app = launch(extra, seen: false)
            Thread.sleep(forTimeInterval: 12)
            XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "onboarding.ageField").firstMatch
                .waitForExistence(timeout: 10))
            app.terminate()
        }
    }
}
