import XCTest

/// R2 fixes section 6, "done when": on a 393 x 852 screen the chemistry
/// question's "Merc asks" card arrives with its header and first option in
/// view, without a scroll, and is at most 340 pt tall; and the chat reads at
/// the default and the largest text sizes. The real app, answered on the
/// device (`-StubRelay`, StubRelay.swift): no server, no model.
final class CardFitsUITests: XCTestCase {

    private static let largest = "UICTContentSizeCategoryAccessibilityXXXL"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(fullest: Bool, size: String? = nil, stub: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-UITests", "YES",
            "-hasSeenOnboarding", "YES",
            "-consentVersion", "1",
            "-hasSeenChatInputHint", "YES",
            "-seenAllModeDescriptions", "YES",
            "-EphemeralSession", "YES",
            "-Coach", "YES",
            "-StubRelay"
        ]
        if fullest { app.launchArguments.append("-StubFullestCard") }
        if let stub { app.launchArguments.append(stub) }
        if let size { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()
        return app
    }

    @MainActor
    private func field(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "label == 'Message' AND (elementType == %d OR elementType == %d)",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor
    private func text(_ app: XCUIApplication, _ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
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
        let tab = app.tabBars.buttons["Ask"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "the Ask tab")
        tab.tap()
        XCTAssertTrue(field(app).waitForExistence(timeout: 15), "the composer")
        field(app).tap()
        field(app).typeText(words)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Send'")).firstMatch.tap()
    }

    /// "Before I show you: where are you on this?" comes first on a new
    /// problem; the answer and its card wait behind it.
    @MainActor
    private func showAnswer(_ app: XCUIApplication) {
        let noIdea = app.buttons["commit.no_idea"]
        XCTAssertTrue(noIdea.waitForExistence(timeout: 10), "the commit line")
        noIdea.tap()
    }

    @MainActor
    private func ask(_ app: XCUIApplication, coming: String? = nil) {
        send(app, "If 5 mol of H2 react with 2 mol of O2, how much water forms?")
        showAnswer(app)
        if let coming {
            XCTAssertTrue(element(app, "card.skeleton").waitForExistence(timeout: 10), "a card is coming")
            shot(coming)
        }
        XCTAssertTrue(element(app, "card.asks").waitForExistence(timeout: 20), "the card")
        // The one small scroll that shows its first option.
        Thread.sleep(forTimeInterval: 1)
    }

    /// Between the top of the screen and the row over the composer.
    @MainActor
    private func assertInView(_ element: XCUIElement, _ app: XCUIApplication, _ what: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        let foot = self.element(app, "chat.aiLabel").frame.minY
        XCTAssertTrue(element.exists, what, file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.minY, 59, "\(what) top", file: file, line: line)
        XCTAssertLessThanOrEqual(element.frame.maxY, foot, "\(what) bottom", file: file, line: line)
    }

    @MainActor
    private func checkCard(fullest: Bool, name: String) {
        let app = launch(fullest: fullest)
        XCTAssertEqual(app.windows.firstMatch.frame.size, CGSize(width: 393, height: 852), "the reference screen")
        ask(app)
        shot("\(name)-arrived")
        // The keyboard makes room for the reply once the question is sent.
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let card = element(app, "card.asks")
        XCTContext.runActivity(named: "card \(name): \(card.frame.height) pt tall, \(card.frame.width) wide") { _ in }
        print("CARD-HEIGHT \(name) \(card.frame.height) width \(card.frame.width)")
        XCTAssertLessThanOrEqual(card.frame.height, 340)
        assertInView(text(app, "Merc asks: If you added"), app, "the question")
        let first = app.buttons["card.option.A"]
        assertInView(first, app, "the first option")
        for letter in ["A", "B", "C"] {
            XCTAssertGreaterThanOrEqual(app.buttons["card.option.\(letter)"].frame.height, 43.9)
        }
        XCTAssertTrue(first.label.hasPrefix("A, "), first.label)
        XCTAssertGreaterThanOrEqual(app.buttons["card.unsure"].frame.height, 43.9)
        XCTAssertGreaterThanOrEqual(app.buttons["card.more"].frame.height, 43.9)
        XCTAssertFalse(app.buttons["Move on"].exists)
        XCTAssertFalse(text(app, "Jump to latest").exists)
        XCTAssertTrue(field(app).isHittable, "the composer")
    }

    @MainActor
    func testRecordedCardFitsWithoutAScroll() { checkCard(fullest: false, name: "recorded") }

    @MainActor
    func testFullestCardFitsUnderALongAnswer() { checkCard(fullest: true, name: "fullest") }

    /// A scrolled-away student isn't moved; the pill says what arrived.
    @MainActor
    func testScrolledAwayGetsAPill() {
        let app = launch(fullest: true)
        ask(app)
        // Ask again, and read the first answer while the reply comes.
        field(app).tap()
        field(app).typeText("What if there were 3 mol of O2 instead of 2 mol?")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Send'")).firstMatch.tap()
        // A follow-up in the thread gets no commit line (`AttemptDetector`).
        let list = app.scrollViews.firstMatch
        list.swipeDown()
        let pill = app.buttons["Merc asked a question"]
        XCTAssertTrue(pill.waitForExistence(timeout: 15), "the pill")
        shot("pill")
        pill.tap()
        XCTAssertTrue(pill.waitForNonExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        shot("pill-tapped")
        assertInView(app.buttons.matching(identifier: "card.option.A").allElementsBoundByIndex.last!, app, "the first option")
    }

    /// The help card comes before the reply's first word (the server's early
    /// frame), and the reply is longer than what is left of the screen.
    @MainActor
    private func checkSupport(_ size: String?, _ name: String) {
        let app = launch(fullest: false, size: size, stub: "-StubSupport")
        send(app, "I don't feel safe today")
        XCTAssertTrue(element(app, "crisis.card").waitForExistence(timeout: 10), "the help card")
        XCTAssertFalse(text(app, "tell me who you could talk to today").exists, "the reply is still coming")
        shot("\(name)-0-early")
        XCTAssertTrue(text(app, "tell me who you could talk to today").waitForExistence(timeout: 20), "the whole reply")
        Thread.sleep(forTimeInterval: 1)
        shot("\(name)-1-end")
        let call = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Call 988'")).firstMatch
        assertInView(element(app, "crisis.card"), app, "the help card")
        // At the largest size one number is taller than what is left.
        XCTAssertLessThan(call.frame.minY + 44, element(app, "chat.aiLabel").frame.minY, "Call 988")
        if size == nil { assertInView(call, app, "Call 988") }
        // Read before the keyboard, whose own scroll views come first then.
        let listTop = app.scrollViews.firstMatch.frame.minY
        field(app).tap()
        field(app).typeText("ok")
        Thread.sleep(forTimeInterval: 1)
        shot("\(name)-2-keyboard")
        if size == nil { return assertInView(element(app, "crisis.card"), app, "the help card over the keyboard") }
        // Its heading alone fills what the keyboard leaves: it starts at the top.
        XCTAssertEqual(element(app, "crisis.card").frame.minY, listTop, accuracy: 24, "the help card's top")
    }

    @MainActor
    func testHelpCardStaysWhileTheReplyIsWritten() { checkSupport(nil, "support") }

    @MainActor
    func testHelpCardStaysAtTheLargestTextSize() { checkSupport(Self.largest, "support-largest") }

    /// Typing an answer keeps the question over the keyboard.
    @MainActor
    func testTypingAnAnswerKeepsTheQuestionInView() {
        let app = launch(fullest: true)
        ask(app)
        field(app).tap()
        field(app).typeText("stays the same")
        XCTAssertTrue(text(app, "Replying to Merc").waitForExistence(timeout: 5), "it goes to Merc's question")
        Thread.sleep(forTimeInterval: 1)
        shot("typing-an-answer")
        XCTAssertLessThan(app.keyboards.firstMatch.frame.minY, 700, "the keyboard is up")
        assertInView(text(app, "Merc asks: If you added"), app, "the question")
    }

    /// Help asked for after a scroll to "More help" comes into view.
    @MainActor
    func testHelpAfterAScrollComesIntoView() {
        let app = launch(fullest: true)
        ask(app)
        let list = app.scrollViews.firstMatch
        let more = app.buttons["card.more"]
        let foot = element(app, "chat.aiLabel").frame.minY
        for _ in 0..<8 where more.frame.maxY > foot {
            let from = list.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.7))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -50)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        shot("help-0-scrolled")
        more.tap()
        app.buttons["Explain simply"].tap()
        let help = text(app, "Think of a recipe")
        XCTAssertTrue(help.waitForExistence(timeout: 10), "the help")
        Thread.sleep(forTimeInterval: 1)
        shot("help-1-explained")
        assertInView(help, app, "the help")
        more.tap()
        app.buttons["Show steps"].tap()
        XCTAssertTrue(element(app, "card.asked").waitForExistence(timeout: 10), "the card is over")
        Thread.sleep(forTimeInterval: 1)
        shot("help-2-steps")
        // A label is the spoken form of the line.
        assertInView(text(app, "2 mol O 2 needs 4 mol H 2"), app, "the steps")
    }

    /// A long message, a failed reply, Retry: the new reply's first line shows.
    @MainActor
    func testRetryAfterALongMessageShowsTheReply() {
        let app = launch(fullest: false, stub: "-StubFailsFirst")
        let part = "A tank holds 5 mol of hydrogen gas and 2 mol of oxygen gas, and a spark starts the reaction between them. "
        send(app, String(repeating: part, count: 7) + "How much water forms?")
        let retry = app.buttons["Retry sending the last message"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15), "Retry")
        Thread.sleep(forTimeInterval: 1)
        shot("retry-0-failed")
        retry.tap()
        XCTAssertTrue(element(app, "card.asks").waitForExistence(timeout: 20), "the card")
        Thread.sleep(forTimeInterval: 1)
        shot("retry-1-replied")
        assertInView(text(app, "2 mol O₂ is used up first"), app, "the reply")
    }

    @MainActor
    private func walk(_ size: String?, _ name: String) {
        let app = launch(fullest: true, size: size)
        ask(app, coming: "\(name)-0-coming")
        shot("\(name)-1-card")
        XCTAssertTrue(field(app).isHittable, "the composer is reachable")
        app.buttons["card.option.A"].tap()
        XCTAssertTrue(text(app, "How many moles of water does 1 mol").waitForExistence(timeout: 10), "the second question")
        Thread.sleep(forTimeInterval: 1)
        shot("\(name)-2-second-question")
        XCTAssertTrue(text(app, "You picked: More water would form").exists, "what the line is about")
        let step = element(app, "card.asks").frame
        print("CARD-HEIGHT \(name) step two \(step.height) width \(step.width)")
        if size == nil {
            assertInView(text(app, "Merc asks: How many moles"), app, "the second question")
            assertInView(app.buttons["card.option.A"], app, "its first option")
        }
        XCTAssertFalse(text(app, "You said: More water would form").exists, "the card shows the choice; no bubble repeats it")
        let list = app.scrollViews.firstMatch
        let right = app.buttons["card.option.B"]
        var swipes = 0
        while !right.isHittable, swipes < 6 { list.swipeUp(velocity: .slow); swipes += 1 }
        shot("\(name)-3-options")
        right.tap()
        XCTAssertTrue(element(app, "card.asked").waitForExistence(timeout: 10), "the card is over")
        Thread.sleep(forTimeInterval: 1)
        shot("\(name)-4-result")
        XCTAssertEqual(right.value as? String, "Your answer, Correct")
        list.swipeUp()
        shot("\(name)-5-end")
        list.swipeDown()
        list.swipeDown()
        shot("\(name)-6-top")
        XCTAssertTrue(field(app).isHittable, "the composer is reachable")
        // Sending put the keyboard away; typing brings it back. (After a tap
        // alone the simulator leaves its keyboard below the screen, `exists`
        // and all: the frame says whether it is up.)
        field(app).tap()
        field(app).typeText("W")
        Thread.sleep(forTimeInterval: 1)
        shot("\(name)-7-keyboard")
        let keyboard = app.keyboards.firstMatch.frame
        XCTAssertLessThan(keyboard.minY, 700, "the keyboard is up")
        XCTAssertLessThanOrEqual(field(app).frame.maxY, keyboard.minY, "the composer is over it")
        XCTAssertTrue(field(app).isHittable, "the composer is reachable")
    }

    @MainActor
    func testChatAtTheDefaultTextSize() { walk(nil, "default") }

    @MainActor
    func testChatAtTheLargestTextSize() { walk(Self.largest, "largest") }
}
