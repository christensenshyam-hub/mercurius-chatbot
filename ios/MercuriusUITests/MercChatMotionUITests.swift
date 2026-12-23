import XCTest

/// Merc in the real chat and practice (docs/r2-fixes/MOTION.md), read through
/// the hidden elements `-MercMotionProbe YES` adds. The real app, answered on
/// the device (`-StubRelay`): no server, no model. The right option is B.
final class MercChatMotionUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-UITests", "YES",
            "-hasSeenOnboarding", "YES",
            "-consentVersion", "1",
            "-hasSeenChatInputHint", "YES",
            "-seenAllModeDescriptions", "YES",
            "-EphemeralSession", "YES",
            "-Coach", "YES",
            "-StubRelay",
            "-MercMotionProbe", "YES"
        ] + extra
        app.launch()
        return app
    }

    @MainActor
    private func probe(_ id: String, _ app: XCUIApplication) -> String {
        app.descendants(matching: .any).matching(identifier: id).firstMatch.value as? String ?? ""
    }

    @MainActor
    private func log(_ app: XCUIApplication) -> [String] {
        probe("merc.motion.log", app).split(separator: ",").map(String.init)
    }

    @MainActor
    private func field(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "label == 'Message' AND (elementType == %d OR elementType == %d)",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
    }

    @MainActor
    private func send(_ app: XCUIApplication, _ words: String) {
        XCTAssertTrue(field(app).waitForExistence(timeout: 15), "the composer")
        field(app).tap()
        field(app).typeText(words)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Send'")).firstMatch.tap()
    }

    @MainActor
    private func ask(_ app: XCUIApplication, _ words: String = "How much water do 5 mol of H2 and 2 mol of O2 make?") {
        let tab = app.tabBars.buttons["Ask"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "the Ask tab")
        tab.tap()
        send(app, words)
    }

    /// The commit line comes first on a new problem; the answer waits for a tap.
    @MainActor
    private func askAndShow(_ app: XCUIApplication) {
        ask(app)
        let noIdea = app.buttons["commit.no_idea"]
        XCTAssertTrue(noIdea.waitForExistence(timeout: 10), "the commit line")
        noIdea.tap()
    }

    @MainActor
    private func waitForMove(_ move: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let probe = app.descendants(matching: .any).matching(identifier: "merc.motion.log").firstMatch
        let played = expectation(for: NSPredicate(format: "value CONTAINS %@", move), evaluatedWith: probe)
        XCTAssertEqual(XCTWaiter().wait(for: [played], timeout: 15), .completed,
                       "\(move) never played: \(log(app))", file: file, line: line)
    }

    @MainActor
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Slowed twenty times, so the tap certainly lands mid-delivery.
    @MainActor
    func testAnOptionTappedDuringSpecialDeliveryRegistersInTheChat() {
        let app = launch(["-MercTimeScale", "0.05", "-Flag_commitFirst", "NO"])
        ask(app)
        let option = app.buttons["card.option.A"]
        XCTAssertTrue(option.waitForExistence(timeout: 20), "the card never arrived")
        XCTAssertTrue(option.isHittable)
        XCTAssertTrue(probe("merc.motion.now", app).hasSuffix("/specialDelivery"),
                      "not delivering: \(probe("merc.motion.now", app))")
        shot("chat-mid-delivery")
        option.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'You picked'")).firstMatch
            .waitForExistence(timeout: 10), "the tap didn't register")
    }

    /// Send, wait, write, deliver, and a head tilt for the wrong option; then
    /// no celebration for a right answer on the second question.
    @MainActor
    func testATurnPlaysItsMovesInOrder() {
        let app = launch(["-Flag_commitFirst", "NO"])
        ask(app)
        waitForMove("specialDelivery", app)
        // He may lean in while the field has the keyboard.
        XCTAssertEqual(log(app).map { $0.split(separator: ":")[0] }.filter { $0 != "leanIn" && $0 != "hover" }.prefix(4),
                       ["dash", "thinking", "writing", "specialDelivery"], "\(log(app))")
        app.buttons["card.option.A"].tap()
        waitForMove("headTilt", app)
        app.buttons["card.option.B"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["card.asked"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(log(app).contains { $0.hasPrefix("wingFlare") }, "\(log(app))")
    }

    /// With the commit line: he waits with his hands behind his back, and the
    /// card is delivered only after the tap.
    @MainActor
    func testTheCommitLineHoldsTheDeliveryUntilATap() {
        let app = launch()
        ask(app)
        waitForMove("handsBehindBack", app)
        let noIdea = app.buttons["commit.no_idea"]
        XCTAssertTrue(noIdea.waitForExistence(timeout: 10), "the commit line")
        Thread.sleep(forTimeInterval: 3)
        shot("chat-commit-pose")
        XCTAssertFalse(log(app).contains { $0.hasPrefix("specialDelivery") }, "\(log(app))")
        noIdea.tap()
        waitForMove("specialDelivery", app)
        waitForMove("specialDelivery:short", app)
        // The card unfolds at once, whatever Merc is doing; his own half comes
        // after he has stepped aside. So the move is there twice, once for each.
        XCTAssertEqual(log(app).filter { !$0.hasPrefix("leanIn") && !$0.hasPrefix("hover") }.prefix(5),
                       ["dash:full", "handsBehindBack:full", "stepAside:full", "specialDelivery:full", "specialDelivery:short"],
                       "\(log(app))")
        shot("chat-commit-delivered")
    }

    @MainActor
    func testARightFirstAnswerGetsAWingFlareAndNotSureDoesNot() {
        var app = launch()
        askAndShow(app)
        waitForMove("specialDelivery", app)
        app.buttons["card.option.B"].tap()
        waitForMove("wingFlare", app)

        app = launch()
        askAndShow(app)
        waitForMove("specialDelivery", app)
        app.buttons["card.unsure"].tap()
        waitForMove("sideBySide", app)
        XCTAssertFalse(log(app).contains { $0.hasPrefix("headTilt") }, "not a miss: \(log(app))")
    }

    @MainActor
    func testReduceMotionPlaysNoFullVariantInTheChat() {
        let app = launch(["-MercReduceMotion", "YES", "-StubFailsFirst"])
        ask(app)
        waitForMove("tangledScroll", app)
        shot("reduced-error")
        app.buttons["Retry sending the last message"].tap()
        waitForMove("specialDelivery", app)
        app.buttons["card.option.A"].tap()
        waitForMove("headTilt", app)
        let log = log(app)
        XCTAssertTrue(log.allSatisfy { $0.hasSuffix(":reduced") }, "not reduced: \(log)")
        for move in ["dash", "thinking", "writing", "tangledScroll", "knotPull", "specialDelivery", "headTilt"] {
            XCTAssertTrue(log.contains("\(move):reduced"), "\(move) never played: \(log)")
        }
    }

    @MainActor
    func testAFailedTurnTanglesTheScrollUntilRetryWorks() {
        let app = launch(["-StubFailsFirst"])
        ask(app)
        waitForMove("tangledScroll", app)
        Thread.sleep(forTimeInterval: 0.6)
        shot("chat-error")
        app.buttons["Retry sending the last message"].tap()
        waitForMove("knotPull", app)
        waitForMove("specialDelivery", app)
        XCTAssertEqual(log(app).filter { $0.hasPrefix("dash") }.count, 1, "Retry sends nothing new: \(log(app))")
    }

    /// The server says so before the reply's first word: nothing moves then,
    /// nor on the next turn.
    @MainActor
    func testASafetyTurnHasNoMotion() {
        let app = launch(["-StubSupport"])
        ask(app, "I don't feel safe today")
        XCTAssertTrue(app.descendants(matching: .any)["crisis.card"].waitForExistence(timeout: 10), "the help card")
        let before = log(app)
        XCTAssertFalse(before.contains { $0.hasPrefix("writing") }, "\(before)")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS 'tell me who you could talk to today'")).firstMatch.waitForExistence(timeout: 20))
        shot("chat-safety")
        send(app, "ok")
        Thread.sleep(forTimeInterval: 2)
        // Nothing since the help card came: not for the reply, nor the next turn.
        XCTAssertEqual(log(app), before)
    }

    /// Below the fold he peeks beside the pill, and goes to the card.
    @MainActor
    func testThePeekGoesToTheCard() {
        let app = launch(["-StubFullestCard"])
        askAndShow(app)
        XCTAssertTrue(app.descendants(matching: .any)["card.asks"].waitForExistence(timeout: 20), "the card")
        send(app, "What if there were 3 mol of O2 instead of 2 mol?")
        app.scrollViews.firstMatch.swipeDown()
        let peek = app.buttons["merc.peek"]
        XCTAssertTrue(peek.waitForExistence(timeout: 15), "he never peeked: \(log(app))")
        XCTAssertTrue(app.buttons["Merc asked a question"].exists)
        Thread.sleep(forTimeInterval: 0.6)
        shot("chat-peek")
        peek.tap()
        XCTAssertTrue(peek.waitForNonExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        let option = app.buttons.matching(identifier: "card.option.A").allElementsBoundByIndex.last!
        XCTAssertTrue(option.isHittable, "the first option")
        shot("chat-peek-tapped")
    }

    /// The lens only while the relay checks, and the seal only on what passed.
    @MainActor
    func testPracticeChecksThenSeals() {
        let app = launch()
        askAndShow(app)
        waitForMove("specialDelivery", app)
        app.buttons["card.option.B"].tap()
        let practice = app.buttons["Your turn: one like it"]
        XCTAssertTrue(practice.waitForExistence(timeout: 10))
        practice.tap()
        answer(app, "B, O 2")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(logs(app).contains("checking:"), "nobody checked this one: \(logs(app))")
        XCTAssertFalse(logs(app).contains("seal:"), "nobody checked this one: \(logs(app))")
        shot("practice-unchecked")
        app.buttons.matching(NSPredicate(format: "label == 'Try another'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'hecking'")).firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        shot("practice-checking")
        XCTAssertTrue(logs(app).contains("checking:"), logs(app))
        answer(app, "B, 6 mol")
        XCTAssertTrue(app.staticTexts["Checked"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(logs(app).contains("seal:"), logs(app))
        shot("practice-sealed")
    }

    /// Every log on screen: the chat's under the sheet, and the sheet's.
    @MainActor
    private func logs(_ app: XCUIApplication) -> String {
        app.descendants(matching: .any).matching(identifier: "merc.motion.log").allElementsBoundByIndex
            .compactMap { $0.value as? String }.joined(separator: " | ")
    }

    @MainActor
    private func answer(_ app: XCUIApplication, _ label: String) {
        let option = app.buttons[label]
        XCTAssertTrue(option.waitForExistence(timeout: 10), label)
        option.tap()
        app.buttons["Check my answer"].tap()
    }
}
