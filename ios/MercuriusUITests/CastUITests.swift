import XCTest

/// Mina, Mars and Sol where they really come in, and the short hello on a
/// return (docs/merc-motion/CAST.md). The real app, answered on the device.
/// Each walk stands still long enough to be filmed.
final class CastUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ extra: [String], stub: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-UITests", "YES",
            "-hasSeenOnboarding", "YES",
            "-consentVersion", "1",
            "-hasSeenChatInputHint", "YES",
            "-MercMotionProbe", "YES",
        ] + (stub ? ["-StubRelay", "-EphemeralSession", "YES", "-Coach", "YES", "-Flag_commitFirst", "NO"] : []) + extra
        app.launch()
        // Straight after an install the simulator can start the app twice and
        // keep the start without the arguments, which is then a new student's.
        if app.descendants(matching: .any).matching(identifier: "onboarding.ageField").firstMatch.waitForExistence(timeout: 3) {
            XCTContext.runActivity(named: "The launch arguments were lost: launched again") { _ in app.launch() }
        }
        return app
    }

    @MainActor
    private func probe(_ id: String, _ app: XCUIApplication) -> String {
        app.descendants(matching: .any).matching(identifier: id).firstMatch.value as? String ?? ""
    }

    @MainActor
    private func waitFor(_ id: String, _ value: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
        let came = expectation(for: NSPredicate(format: "value CONTAINS %@", value), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [came], timeout: 15), .completed,
                       "\(id) is \(probe(id, app)), not \(value)", file: file, line: line)
    }

    @MainActor
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func send(_ app: XCUIApplication, _ words: String) {
        let field = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == 'Message' AND (elementType == %d OR elementType == %d)",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the composer")
        field.tap()
        field.typeText(words)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Send'")).firstMatch.tap()
    }

    @MainActor
    private func openAsk(_ app: XCUIApplication) {
        let tab = app.tabBars.buttons["Ask"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "the Ask tab")
        tab.tap()
    }

    /// Mars has the whole of a debate, from the scene that brings him in.
    @MainActor
    func testMarsHasADebate() {
        let app = launch(["-StubSlow", "-seenModeDescription.debate", "NO"])
        openAsk(app)
        waitFor("merc.motion.cast", "merc", app)
        shot("ask-landing")
        app.buttons["New chat"].firstMatch.tap()
        let debate = app.buttons["Debate"].firstMatch
        XCTAssertTrue(debate.waitForExistence(timeout: 10), "Debate in the New chat menu")
        debate.tap()
        let start = app.descendants(matching: .any).matching(identifier: "handoff.start").firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 15), "the scene stops on Mars and what he does")
        Thread.sleep(forTimeInterval: 1.5)
        shot("debate-handoff")
        start.tap()
        waitFor("merc.motion.cast", "mars", app)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(probe("merc.motion.drawn", app), "mars", "Mars himself, not Merc under his name")
        XCTAssertEqual(probe("merc.motion.visible", app), "yes", "he moves, in a chat that took another's place")
        shot("debate-empty")
        send(app, "Schools should drop homework.")
        Thread.sleep(forTimeInterval: 2)
        shot("debate-waiting")
        Thread.sleep(forTimeInterval: 10)
        XCTAssertEqual(probe("merc.motion.cast", app), "mars")
        shot("debate-reply")
    }

    /// "I'm not sure" is a request for a clue: Sol has it, and the next answer
    /// gives the page back.
    @MainActor
    func testSolBringsTheClueAndLeavesWithTheAnswer() {
        let app = launch(["-seenAllModeDescriptions", "YES"])
        openAsk(app)
        send(app, "How much water do 5 mol of H2 and 2 mol of O2 make?")
        let unsure = app.buttons["card.unsure"]
        XCTAssertTrue(unsure.waitForExistence(timeout: 20), "the card")
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(probe("merc.motion.cast", app), "merc")
        unsure.tap()
        waitFor("merc.motion.cast", "sol", app)
        shot("sol-arrives")
        Thread.sleep(forTimeInterval: 0.6)
        shot("sol-clue")
        Thread.sleep(forTimeInterval: 3)
        app.buttons["card.option.B"].tap()
        waitFor("merc.motion.cast", "merc", app)
        Thread.sleep(forTimeInterval: 2)
        shot("sol-gone")
    }

    /// Mina has an evidence step. Sol takes it only for the hint.
    @MainActor
    func testMinaHasTheEvidenceStepAndSolItsHint() {
        let app = launch(["-seenAllModeDescriptions", "YES", "-CurriculumTrack", "deepDive", "-EnterShellCurriculum", "YES",
                          "-SeedCompleted", "u1_l1,u1_l2", "-LessonPlayer", "YES", "-LessonPlayerStubGrade", "meets",
                          "-OpenLesson", "u1_l3"], stub: false)
        let mina = app.descendants(matching: .any).matching(identifier: "player.helper.mina").firstMatch
        XCTAssertTrue(mina.waitForExistence(timeout: 30), "Mina on the first step")
        XCTAssertEqual(mina.label, "Mina")
        // On the smallest phone too, she doesn't push the answers off the page.
        for option in ["player.option.supported", "player.option.unverified"] {
            XCTAssertLessThanOrEqual(app.buttons[option].frame.maxY, app.buttons["player.primary"].frame.minY, "\(option) is under the button")
        }
        Thread.sleep(forTimeInterval: 1)
        shot("mina-step")
        Thread.sleep(forTimeInterval: 2.5)
        let hint = app.buttons["Show a hint"]
        for _ in 0..<4 where !hint.isHittable { app.swipeUp(velocity: .slow) }
        hint.tap()
        let sol = app.descendants(matching: .any).matching(identifier: "player.helper.sol").firstMatch
        XCTAssertTrue(sol.waitForExistence(timeout: 5), "Sol with the hint")
        XCTAssertEqual(sol.label, "Sol")
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'has anyone shown you'")).firstMatch.isHittable,
                      "the hint itself is on the page")
        shot("sol-hint")
        Thread.sleep(forTimeInterval: 3)
        let answer = app.buttons["player.option.unverified"]
        for _ in 0..<4 where !answer.isHittable { app.swipeDown(velocity: .slow) }
        answer.tap()
        app.buttons["player.primary"].tap()
        XCTAssertTrue(app.staticTexts["Correct"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.5)
        shot("mina-after")
    }

    /// Once for each time the app is really left; not for a tab, and not while
    /// the keyboard is up.
    @MainActor
    func testHelloAgainOncePerReturn() {
        let app = launch(["-seenAllModeDescriptions", "YES", "-MercReturn", "YES"])
        openAsk(app)
        Thread.sleep(forTimeInterval: 1)
        func greetings() -> Int { probe("merc.motion.log", app).components(separatedBy: "glance").count - 1 }
        func leaveAndReturn() {
            XCUIDevice.shared.press(.home)
            Thread.sleep(forTimeInterval: 1.5)
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
            Thread.sleep(forTimeInterval: 2)
        }
        let before = greetings()
        XCTAssertEqual(before, 1, "once for the cold open")
        leaveAndReturn()
        XCTAssertEqual(greetings(), before + 1)
        shot("return")
        app.tabBars.buttons["Progress"].tap()
        app.tabBars.buttons["Ask"].tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(greetings(), before + 1, "a tab is no return")
        app.descendants(matching: .any).matching(NSPredicate(
            format: "label == 'Message' AND (elementType == %d OR elementType == %d)",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch.tap()
        leaveAndReturn()
        XCTAssertEqual(greetings(), before + 1, "the keyboard is up")
    }
}
