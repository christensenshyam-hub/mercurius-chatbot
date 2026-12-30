import XCTest

/// R2 fixes §6: one chat in each mode keeps its tag, its plain preview and its
/// mode; and Clear saved topics can be undone. The first needs the mock relay
/// and is skipped when none with coaching listens on localhost:3000 (CI has
/// none): `ANTHROPIC_MOCK=1 COACH_ENABLED=1 PORT=3000 node server.js`.
final class ToolbarAndHistoryUITests: XCTestCase {
    private static let wait: TimeInterval = 20

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func needsRelay() throws {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var answered = false
        let request = URLRequest(url: URL(string: "http://localhost:3000/health")!, timeoutInterval: 2)
        URLSession.shared.dataTask(with: request) { _, response, _ in
            answered = response != nil
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 4)
        if !answered { throw XCTSkip("No mock relay on localhost:3000") }
    }

    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-UITests", "YES", "-UseLocalServer", "YES", "-EphemeralSession", "YES", "-Coach", "YES",
            "-hasSeenOnboarding", "YES", "-consentVersion", "1", "-hasSeenChatInputHint", "YES",
            "-seenAllModeDescriptions", "YES",
        ] + extra
        app.launch()
        return app
    }

    @MainActor private func shot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor private func any(_ app: XCUIApplication, _ format: String, _ value: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: format, value)).firstMatch
    }

    @MainActor private func tap(_ element: XCUIElement, _ what: String) {
        XCTAssertTrue(element.waitForExistence(timeout: Self.wait), "\(what) is missing")
        element.tap()
    }

    @MainActor private func send(_ text: String, in app: XCUIApplication) {
        let field = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == 'Message' AND (elementType == %d OR elementType == %d)",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
        tap(field, "The composer")
        field.typeText(text)
        let keys = app.keyboards.firstMatch.frame
        let button = app.buttons.matching(identifier: "Send").allElementsBoundByIndex.first { $0.frame.maxY <= keys.minY + 1 }
        tap(button ?? app.buttons["Send"].firstMatch, "Send")
        XCTAssertTrue(app.buttons["Stop replying"].firstMatch.waitForNonExistence(timeout: Self.wait), "The reply never ended")
    }

    /// The done-when: one chat in each mode, each tagged and reopened as it was.
    @MainActor
    func testEachChatKeepsItsMode() throws {
        try needsRelay()
        let app = launch()
        tap(app.tabBars.buttons["Ask"], "The Ask tab")
        let menu = any(app, "identifier == %@", "chat.modeMenu")
        let sheetTitle = app.staticTexts["How should this chat go?"]
        let modes = ["Answer first", "Guide me first", "Debate", "Discussion"]
        for (index, mode) in modes.enumerated() {
            // The two ways to be tutored are in the title's sheet; Debate and
            // Discussion start from New chat.
            if index > 0 {
                tap(app.buttons["New chat"].firstMatch, "New chat")
                if index == 1 { shot("new-chat-menu") }
                tap(app.buttons[index == 1 ? "Ask a question" : mode].firstMatch, "New chat: \(mode)")
            }
            if index < 2 {
                tap(menu, "The title")
                XCTAssertTrue(sheetTitle.waitForExistence(timeout: Self.wait), "The mode sheet did not open")
                if index == 0 {
                    XCTAssertTrue(app.buttons["Guide me first"].waitForExistence(timeout: Self.wait))
                    XCTAssertFalse(app.buttons["Debate"].exists, "Debate is in New chat")
                    shot("mode-sheet")
                }
                tap(app.buttons[mode].firstMatch, mode)
                XCTAssertTrue(sheetTitle.waitForNonExistence(timeout: Self.wait), "The mode sheet stayed up")
            }
            XCTAssertTrue(any(app, "label BEGINSWITH %@", "Mode: \(mode)").waitForExistence(timeout: Self.wait))
            send("Question \(index + 1): what is x^2 when x = 3?", in: app)
        }
        shot("chat-toolbar")
        tap(app.buttons["History"].firstMatch, "History")
        for (index, mode) in modes.enumerated() {
            let row = any(app, "label CONTAINS %@", " chat. Question \(index + 1)")
            XCTAssertTrue(row.waitForExistence(timeout: Self.wait), "No row for the \(mode) chat")
            XCTAssertTrue(row.label.hasPrefix(mode), "Question \(index + 1) is tagged '\(row.label)', not \(mode)")
            XCTAssertFalse(row.label.contains("**") || row.label.contains("^"), "Marks in the preview: \(row.label)")
        }
        shot("history")
        for (index, mode) in modes.enumerated() {
            if index > 0 { tap(app.buttons["History"].firstMatch, "History") }
            tap(any(app, "label CONTAINS %@", " chat. Question \(index + 1)"), "The \(mode) row")
            XCTAssertTrue(any(app, "label BEGINSWITH %@", "Mode: \(mode)").waitForExistence(timeout: Self.wait),
                          "The \(mode) chat did not reopen in its own mode")
        }
    }

    /// Clear saved topics says when the undo ends, and Undo brings them back.
    @MainActor
    func testClearSavedTopicsCanBeUndone() {
        let app = launch(["-SeedStudyTopic", "YES"])
        tap(app.tabBars.buttons["Ask"], "The Ask tab")
        tap(any(app, "identifier == %@", "chat.more"), "More")
        tap(app.buttons["Settings"].firstMatch, "Settings")
        let clear = app.buttons["settings.clearTopics"].firstMatch
        for _ in 0..<8 where !(clear.exists && clear.isHittable) { app.swipeUp() }
        tap(clear, "Clear saved topics")
        let alert = app.alerts["Clear saved topics?"]
        XCTAssertTrue(alert.waitForExistence(timeout: Self.wait))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "undo this right after")).firstMatch.exists)
        shot("clear-confirmation")
        alert.buttons["Clear"].tap()
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: Self.wait), "No Undo after clearing")
        XCTAssertFalse(clear.exists)
        shot("undo")
        undo.tap()
        XCTAssertTrue(clear.waitForExistence(timeout: Self.wait), "Undo did not bring the topics back")
        XCTAssertFalse(undo.exists)
    }
}
