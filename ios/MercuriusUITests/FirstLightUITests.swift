import XCTest

/// First Light in the real app (docs/merc-motion/FIRST_LIGHT.md): when it
/// plays, every way out of it, and what is left behind.
final class FirstLightUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// A new install, decided as a release build decides it.
    private static let fresh = ["-ResetConsent", "-FirstLight", "auto"]
    /// The next launch on the same phone.
    private static let again = ["-FirstLight", "auto"]

    @MainActor
    private func app(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITests", "YES", "-StubRelay", "-MercMotionProbe", "YES"] + arguments
        return app
    }

    @MainActor
    private func skip(_ app: XCUIApplication) -> XCUIElement { app.buttons["firstLight.skip"] }

    @MainActor
    private func age(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "onboarding.ageField").firstMatch
    }

    /// The age screen, in use, empty, and with nothing over it.
    @MainActor
    private func seesAge(_ app: XCUIApplication, within seconds: TimeInterval = 14, line: UInt = #line) {
        XCTAssertTrue(age(app).waitForExistence(timeout: seconds), "the age field", line: line)
        XCTAssertFalse(skip(app).exists, "First Light is gone", line: line)
        XCTAssertTrue(age(app).isHittable, "the age field can be used", line: line)
        XCTAssertFalse(app.buttons["onboarding.ageContinue"].isEnabled, "nothing was filled in", line: line)
    }

    /// The picture itself, not only its Skip button.
    @MainActor
    private func isDrawn(_ app: XCUIApplication, line: UInt = #line) {
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "firstLight.header").firstMatch
            .waitForExistence(timeout: 3), "First Light is drawn", line: line)
    }

    /// It is not on screen at launch, and doesn't come later.
    @MainActor
    private func neverPlays(_ app: XCUIApplication, line: UInt = #line) {
        XCTAssertFalse(skip(app).waitForExistence(timeout: 3), "First Light played", line: line)
    }

    @MainActor
    func testItPlaysOnceAndHandsOver() {
        let first = app(Self.fresh)
        first.launch()
        XCTAssertTrue(skip(first).waitForExistence(timeout: 10), "a new install opens with it")
        isDrawn(first)
        XCTAssertGreaterThanOrEqual(skip(first).frame.width, 44)
        XCTAssertGreaterThanOrEqual(skip(first).frame.height, 44)
        XCTAssertFalse(age(first).exists, "the screen under it can't be reached yet")
        seesAge(first)
        XCTAssertTrue(first.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard comes after it")
        first.terminate()

        // Nobody answered the age question, and it still doesn't come back.
        let second = app(Self.again)
        second.launch()
        neverPlays(second)
        seesAge(second)
    }

    @MainActor
    func testSkipAtOnceAndLate() {
        // The second at half speed (16 s): the test first sees the scene some
        // 3 s in, and then taps with the tagline on screen, from 12 to 14 s.
        for (speed, wait) in [("1", 0), ("0.5", 9.5)] {
            let app = app(Self.fresh + ["-MercTimeScale", speed])
            app.launch()
            XCTAssertTrue(skip(app).waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: wait)
            skip(app).tap()
            seesAge(app, within: 3)
            app.terminate()
        }
    }

    @MainActor
    func testLeavingTheAppEndsIt() {
        let first = app(Self.fresh)
        first.launch()
        XCTAssertTrue(skip(first).waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        first.activate()
        neverPlays(first)
        seesAge(first)
        first.terminate()

        let second = app(Self.again)
        second.launch()
        neverPlays(second)
        seesAge(second)
    }

    @MainActor
    func testALinkEndsIt() {
        let app = app(Self.fresh)
        app.launch()
        XCTAssertTrue(skip(app).waitForExistence(timeout: 10))
        app.open(URL(string: "mercurius://lesson/u1_l1")!)
        // The link doesn't get around the age question.
        XCTAssertTrue(age(app).waitForExistence(timeout: 10))
        XCTAssertFalse(skip(app).exists)
    }

    /// A Live Activity tapped after the system has ended the app: the link
    /// that starts it still goes where it says.
    @MainActor
    func testALinkThatOpensTheAppIsFollowed() {
        let app = app(Self.again + ["-hasSeenOnboarding", "YES", "-consentVersion", "1", "-EphemeralSession", "YES", "-Coach", "YES"])
        app.terminate()
        app.open(URL(string: "mercurius://session")!)
        let lessons = app.tabBars.buttons["Learn AI"]
        XCTAssertTrue(lessons.waitForExistence(timeout: 20))
        XCTAssertTrue(lessons.isSelected, "opened on Ask: the link was lost")
    }

    @MainActor
    func testReduceMotionGoesStraightIn() {
        let app = app(Self.fresh + ["-MercReduceMotion", "YES"])
        app.launch()
        neverPlays(app)
        seesAge(app)
    }

    @MainActor
    func testSomeoneWhoWasHereBeforeNeverSeesIt() {
        let app = app(Self.again + ["-hasSeenOnboarding", "YES", "-consentVersion", "1", "-EphemeralSession", "YES", "-Coach", "YES"])
        app.launch()
        neverPlays(app)
        XCTAssertTrue(app.tabBars.buttons["Ask"].waitForExistence(timeout: 20))
    }

    /// No room for him over the question: the night just fades, and the text
    /// keeps its size.
    @MainActor
    func testTheLargestText() {
        let app = app(Self.fresh + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        app.launch()
        XCTAssertTrue(skip(app).waitForExistence(timeout: 10))
        isDrawn(app)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "first-light-largest"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(age(app).waitForExistence(timeout: 14))
        XCTAssertFalse(skip(app).exists)
    }
}
