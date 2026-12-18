import XCTest

/// The iPhone composer's Send and Attach photo buttons are real 44 pt tap
/// targets (Apple's minimum). Each glyph sits in a 44 pt box inside its
/// button's label; a frame outside the button used to size only the layout,
/// so the buttons themselves (and what a finger could hit) were 36 pt.
///
/// Typing needs no server, but the app is pointed at the local dev server
/// (`-UseLocalServer`, localhost:3000; run a mock one there) so nothing it
/// does at launch reaches production.
final class ComposerTapTargetUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSendAndAttachPhotoAreAtLeast44Points() {
        let app = XCUIApplication()
        app.launchArguments += [
            "-UseLocalServer", "YES",
            "-EphemeralSession", "YES",
            "-UITests", "YES",
            "-hasSeenOnboarding", "YES",
            "-consentVersion", "1",
            "-hasSeenChatInputHint", "YES",
            "-seenAllModeDescriptions", "YES",
        ]
        app.launch()

        // Home → free chat.
        let chatCTA = app.buttons["home.chat"]
        XCTAssertTrue(chatCTA.waitForExistence(timeout: 30), "App never reached Home")
        chatCTA.tap()

        // A vertical-axis TextField can surface as a text field or a text
        // view; wait for either (deciding before the chat screen is up
        // would lock in the wrong query).
        let field = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == 'Message' AND (elementType == %lu OR elementType == %lu)",
            XCUIElement.ElementType.textField.rawValue,
            XCUIElement.ElementType.textView.rawValue
        )).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "No composer in free chat")
        field.tap()
        field.typeText("hi")

        let send = app.buttons["Send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 5), "No Send button")
        XCTAssertTrue(send.isEnabled, "Send stayed disabled after typing")
        let attach = app.buttons["Attach photo"].firstMatch
        XCTAssertTrue(attach.waitForExistence(timeout: 5), "No Attach photo button")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "composer-tap-targets"
        shot.lifetime = .keepAlways
        add(shot)

        for (name, element) in [("Send", send), ("Attach photo", attach)] {
            let frame = element.frame
            print("TAP-TARGET \(name): \(frame.width) x \(frame.height) at \(frame.origin)")
            XCTAssertGreaterThanOrEqual(frame.width, 44, "\(name) is \(frame.width) pt wide")
            XCTAssertGreaterThanOrEqual(frame.height, 44, "\(name) is \(frame.height) pt tall")
        }
    }
}
