import XCTest

/// R2 fixes pass 2, "done when": an explanation nobody checked says
/// "AI-written, not checked" and a checked one says "Checked", each beside
/// "Report a problem"; and "Merc is checking his work…" shows only while the
/// server says so. The real app and its real `APIClient`, answered on the
/// device (`-StubRelay`, StubRelay.swift): no server, no model.
final class ExplanationLabelUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch() -> XCUIApplication {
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
        app.launch()
        return app
    }

    @MainActor
    private func text(_ app: XCUIApplication, _ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    @MainActor
    private func button(_ app: XCUIApplication, _ part: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    @MainActor
    private func tap(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 15) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), what)
        element.tap()
    }

    @MainActor
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Section 5 item 6: an answer can be reported without knowing about the
    /// long press.
    @MainActor
    func testAnAnswerHasAVisibleReportFlag() {
        let app = launch()
        ask(app)
        let flag = app.descendants(matching: .any)["answer.report"].firstMatch
        XCTAssertTrue(flag.waitForExistence(timeout: 20), "the flag beside the answer")
        if !flag.isHittable { app.swipeDown() }
        XCTAssertGreaterThanOrEqual(flag.frame.width, 44)
        XCTAssertGreaterThanOrEqual(flag.frame.height, 44)
        shot("answer-report-flag")
        tap(flag, "the flag")
        XCTAssertTrue(app.buttons["Wrong or misleading"].firstMatch.waitForExistence(timeout: 5))
        shot("answer-report-reasons")
    }

    /// An item of the card's "More help" menu.
    @MainActor
    private func help(_ app: XCUIApplication, _ item: String) {
        tap(app.buttons["card.more"], "More help")
        tap(app.buttons[item], item)
    }

    /// Ask the stub's one question; its card is open.
    @MainActor
    private func ask(_ app: XCUIApplication) {
        tap(app.tabBars.buttons["Ask"], "the Ask tab", timeout: 30)
        let field = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == 'Message' AND (elementType == %d OR elementType == %d)",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
        tap(field, "the composer")
        field.typeText("If 5 mol H2 react with 2 mol O2, how much water forms?")
        tap(button(app, "Send"), "Send")
        // The commit line comes first; the answer waits behind it.
        tap(app.buttons["commit.no_idea"], "the commit line")
        XCTAssertTrue(text(app, "Merc asks: If you added").waitForExistence(timeout: 20), "the card")
    }

    @MainActor
    func testPracticeExplanationSaysWhetherItWasChecked() {
        let app = launch()
        ask(app)
        // From the open card: nothing behind the sheet has a label yet.
        XCTAssertFalse(app.staticTexts["AI-written, not checked"].exists)
        help(app, "Practice this")

        // Nobody checked this one's explanation.
        // An option's label is its spoken form.
        tap(button(app, ", O 2"), "the first problem", timeout: 20)
        XCTAssertFalse(text(app, "Merc is checking his work").exists, "no check runs for this one")
        tap(app.buttons["Check my answer"], "Check my answer")
        XCTAssertTrue(app.staticTexts["AI-written, not checked"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Checked"].exists)
        XCTAssertTrue(app.buttons["Report a problem"].firstMatch.exists)
        shot("practice-unchecked")

        // The next one's was; the screen says so while it happens.
        tap(app.buttons["Try another"], "Try another")
        XCTAssertTrue(text(app, "Merc is checking his work").waitForExistence(timeout: 10))
        shot("practice-checking")
        XCTAssertTrue(text(app, "Merc is checking his work").waitForNonExistence(timeout: 15))
        tap(button(app, "6 mol"), "the second problem")
        tap(app.buttons["Check my answer"], "Check my answer")
        XCTAssertTrue(app.staticTexts["Checked"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["AI-written, not checked"].exists)
        XCTAssertTrue(app.buttons["Report a problem"].firstMatch.exists)
        shot("practice-checked")
    }

    @MainActor
    func testCardStepsHelpAndLabels() {
        let app = launch()
        ask(app)
        shot("card-open")
        // Help comes into the card; no student bubble asks for it.
        help(app, "Explain simply")
        XCTAssertTrue(text(app, "Think of a recipe").waitForExistence(timeout: 10))
        XCTAssertFalse(text(app, "Explain it more simply").exists)
        XCTAssertTrue(app.staticTexts["AI-written, not checked"].exists)
        shot("card-help")
        // A miss: one line, then the second question.
        tap(button(app, "It would increase"), "a wrong choice")
        XCTAssertTrue(text(app, "How many moles of water does 1 mol").waitForExistence(timeout: 10))
        XCTAssertTrue(text(app, "if there were oxygen left over").exists)
        shot("card-step-two")
        // The steps give it away: Merc explained this one.
        help(app, "Show steps")
        XCTAssertTrue(text(app, "Merc explained this one").waitForExistence(timeout: 10))
        XCTAssertTrue(button(app, "Correct").exists || text(app, "Correct").exists)
        XCTAssertFalse(text(app, "Save topics for practice").exists, "nothing pushes the steps away")
        shot("card-explained-by-merc")
    }

    @MainActor
    func testCardRightAtOnceShowsWhyAndItsLabel() {
        let app = launch()
        ask(app)
        tap(button(app, "would stay the same"), "the right choice")
        XCTAssertTrue(app.staticTexts["AI-written, not checked"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Report a problem"].firstMatch.exists)
        // The card says it; no bubble above repeats it.
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Oxygen runs out first'")).count, 1)
        shot("card-right")
    }
}
