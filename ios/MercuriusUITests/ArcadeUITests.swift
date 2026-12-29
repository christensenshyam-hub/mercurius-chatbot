import XCTest

/// The Arcade in the real web view: every game played to its end by tapping,
/// from the learning path and from a lesson, and back. Two lessons count as
/// done, so Catch Merc, Prompt Builder, Token Rush and Battle Merc ask about
/// the third (`u1_l3` in ios/games/arcade/source/questions.json).
final class ArcadeUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-UITests", "YES", "-hasSeenOnboarding", "YES", "-consentVersion", "1",
            "-hasSeenChatInputHint", "YES", "-seenAllModeDescriptions", "YES",
            "-CurriculumTrack", "deepDive", "-EnterShellCurriculum", "YES",
            "-SeedCompleted", "u1_l1,u1_l2", "-LessonReplay", "YES",
        ] + extra
        app.launch()
        return app
    }

    @MainActor private func button(_ app: XCUIApplication, _ start: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    @MainActor private func tap(_ app: XCUIApplication, _ start: String, timeout: TimeInterval = 20) {
        let element = button(app, start)
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\"\(start)\" never appeared")
        element.tap()
    }

    @MainActor private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Opens the Arcade from the path and plays each game's full-score run.
    @MainActor private func play(_ runs: [(game: String, taps: [String], score: String)]) {
        let app = launch()
        XCTAssertTrue(app.buttons["path.arcade"].waitForExistence(timeout: 20))
        shot(app, "0-path")
        app.buttons["path.arcade"].tap()
        XCTAssertTrue(button(app, runs[0].game).waitForExistence(timeout: 20), "the menu never appeared")
        shot(app, "1-menu")
        for run in runs {
            tap(app, run.game)
            for (index, label) in run.taps.enumerated() {
                let choice = button(app, label)
                XCTAssertTrue(choice.waitForExistence(timeout: 20), "\(run.game): \"\(label)\" never appeared")
                if index == 0 || index == 1 { shot(app, "2-\(run.game.lowercased().replacingOccurrences(of: " ", with: "-"))-\(index)") }
                choice.tap()
            }
            XCTAssertTrue(button(app, "Play again").waitForExistence(timeout: 20), "\(run.game) never finished")
            let score = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", run.score)).firstMatch
            XCTAssertTrue(score.waitForExistence(timeout: 5), "\(run.game): no \(run.score)")
            XCTAssertTrue(app.buttons["arcade.done"].isHittable)
            shot(app, "3-\(run.game.lowercased().replacingOccurrences(of: " ", with: "-"))-end")
            tap(app, "Back to arcade")
            XCTAssertTrue(button(app, run.game).waitForExistence(timeout: 10))
        }
        shot(app, "4-menu-played")
        app.buttons["arcade.done"].tap()
        XCTAssertTrue(app.buttons["path.arcade"].waitForExistence(timeout: 10), "not back on the path")
    }

    @MainActor func testCatchMercAndPromptBuilder() {
        play([("Catch Merc", ["10-second sprint", "Jump up to Frozen", "Jump up to Words", "Jump down to Magical", "Jump down to Rooms"], "40 XP"),
              ("Prompt Builder", ["Quiz me", "on hallucination.", "Let me try first.", "wrong"], "40 of 40 XP")])
    }

    @MainActor func testBiasBusterAndTokenRush() {
        play([("Bias Buster", ["Dodge", "Catch", "Dodge", "Catch"], "40 of 40 XP"),
              ("Token Rush", ["wrong", "likely", "cases", "unverified"], "40 of 40 XP")])
    }

    @MainActor func testPrivacyPatrolAndFactDetective() {
        play([("Privacy Patrol", ["Lock this", "Post this", "Post this", "Lock this"], "40 of 40 XP"),
              ("Fact Detective", ["Group chat", "Old flyer", "City rates", "Weigh the evidence", "City rates", "Contradicted"], "30 of 30 XP")])
    }

    @MainActor func testEthicsAdventureAndBattleMerc() {
        play([("Ethics Adventure", ["Ask Kai about an AI intro", "Make a separate live intro", "Say the intro is AI-generated"], "30 of 30 XP"),
              ("Battle Merc", ["A hallucination", "wrong", "likely"], "30 of 30 XP")])
    }

    // The other routes: clocks run out, wrong answers, replays, no clock.

    @MainActor private func open(_ game: String) -> XCUIApplication {
        let app = launch()
        tapArcade(app)
        tap(app, game)
        return app
    }

    @MainActor private func expect(_ app: XCUIApplication, _ start: String, _ why: String, timeout: TimeInterval = 20) {
        XCTAssertTrue(button(app, start).waitForExistence(timeout: timeout), why)
    }

    /// Catch Merc: the clock runs out and a clue comes instead of a loss, no
    /// clock in practice, replay, and the other mode.
    @MainActor func testCatchMercClockPracticeAndReplay() {
        let app = open("Catch Merc")
        tap(app, "Untimed practice")
        expect(app, "Jump up to Frozen", "practice never started")
        Thread.sleep(forTimeInterval: 11.5)
        shot(app, "e-practice-after-11s")
        for jump in ["Jump up to Frozen", "Jump down to Magical", "Jump down to Rooms"] { tap(app, jump) }
        expect(app, "Change mode", "practice never finished")
        shot(app, "f-practice-end")
        tap(app, "Play again")
        expect(app, "Jump", "no replay")
        tap(app, "Pause")
        tap(app, "Restart run")
        // Catch Merc restarts at its own mode picker.
        tap(app, "10-second sprint")
        expect(app, "Jump", "the sprint never started")
        Thread.sleep(forTimeInterval: 11.5)
        shot(app, "g-sprint-after-11s")
        XCTAssertTrue(button(app, "Jump").exists, "the clock ended the run")
    }

    /// Time running out in Battle Merc and Token Rush, and a finish with no
    /// points at all.
    @MainActor func testBuzzerAndTokenClock() {
        let app = open("Battle Merc")
        expect(app, "Play again", "never finished", timeout: 50)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "0 of 30 XP")).firstMatch.exists)
        shot(app, "h-lost-on-the-buzzer")
        tap(app, "Back to arcade")
        tap(app, "Token Rush")
        expect(app, "wrong", "no first sentence")
        Thread.sleep(forTimeInterval: 8.5)
        shot(app, "i-token-clue")
        tap(app, "wrong")
        expect(app, "likely", "the clue didn't lead on")
    }

    /// A wrong answer says why, then the game goes on.
    @MainActor func testWrongAnswers() {
        let app = open("Bias Buster")
        tap(app, "Catch")
        Thread.sleep(forTimeInterval: 1.2)
        shot(app, "j-bias-wrong")
        expect(app, "Dodge", "Bias Buster stopped")
        tap(app, "Pause")
        tap(app, "Back to arcade")
        tap(app, "Privacy Patrol")
        tap(app, "Post this")
        Thread.sleep(forTimeInterval: 1.2)
        shot(app, "k-privacy-wrong")
        expect(app, "Lock this", "Privacy Patrol stopped")
        tap(app, "Pause")
        tap(app, "Back to arcade")
        tap(app, "Battle Merc")
        for wrong in ["A network timeout", "frozen"] { tap(app, wrong) }
        Thread.sleep(forTimeInterval: 1.2)
        shot(app, "l-battle-wrong")
        expect(app, "Play again", "Battle Merc never finished", timeout: 50)
    }

    /// Fact Detective: another case and back, then a weak source before the
    /// right one. Ethics Adventure: Kai says yes, then no, then your own voice.
    @MainActor func testOtherCasesAndChoices() {
        let app = open("Fact Detective")
        tap(app, "Next case")
        expect(app, "Practice log", "the case didn't change")
        tap(app, "Previous case")
        for file in ["Group chat", "Old flyer", "City rates", "Weigh the evidence", "Group chat"] { tap(app, file) }
        Thread.sleep(forTimeInterval: 1)
        shot(app, "m-weak-source")
        XCTAssertFalse(button(app, "Contradicted").exists, "a weak source went through")
        tap(app, "City rates")
        tap(app, "Contradicted")
        expect(app, "Play again", "the case never closed")
        shot(app, "n-case-after-a-retry")
        tap(app, "Back to arcade")
        tap(app, "Ethics Adventure")
        for choice in ["Ask Kai about an AI intro", "Make a separate live intro", "Say the intro is AI-generated", "Play again",
                       "Ask Kai about an AI intro", "Record the intro myself"] { tap(app, choice) }
        shot(app, "o-kai-declined")
        tap(app, "Pause")
        tap(app, "Restart run")
        tap(app, "Use my own voice")
        expect(app, "Ask a bilingual editor", "your own voice led nowhere")
        shot(app, "p-own-voice")
    }

    /// A lesson opens its own game, and is where it was after it: the intro
    /// first, then once it is running.
    @MainActor func testFromALessonAndBack() {
        let app = launch(["-OpenLesson", "u1_l3"])
        let play = app.buttons["lesson.practiceGame"]
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        shot(app, "a-lesson")
        play.tap()
        XCTAssertTrue(app.buttons["10-second sprint"].waitForExistence(timeout: 20), "not at Catch Merc")
        shot(app, "b-catch-merc")
        app.buttons["arcade.done"].tap()
        tap(app, "Continue. Start the lesson.")
        XCTAssertTrue(app.buttons["Done. Exit lesson."].waitForExistence(timeout: 10))
        play.tap()
        XCTAssertTrue(app.buttons["Untimed practice"].waitForExistence(timeout: 20))
        app.buttons["arcade.done"].tap()
        XCTAssertTrue(app.buttons["Done. Exit lesson."].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Continue. Start the lesson."].exists, "the lesson started over")
    }

    /// From a lesson's game, Back to arcade leads to one menu, the app's, and
    /// Done from there to the lesson as it was.
    @MainActor func testOneMenuOnTheWayBackToALesson() {
        let app = launch(["-OpenLesson", "u1_l3"])
        let play = app.buttons["lesson.practiceGame"]
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        play.tap()
        tap(app, "Untimed practice")
        tap(app, "Pause")
        tap(app, "Back to arcade")
        expect(app, "Catch Merc", "no menu")
        XCTAssertTrue(app.staticTexts["Pick a game to play."].exists)
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout: 5), "the page stayed behind the menu")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Catch Merc")).count, 1, "two menus")
        shot(app, "q-one-menu")
        app.buttons["arcade.done"].tap()
        XCTAssertTrue(app.buttons["Continue. Start the lesson."].waitForExistence(timeout: 10), "not back at the lesson")
        XCTAssertTrue(play.exists)
    }

    /// One Done for the whole visit, in reach on the menu, in a game and after
    /// it.
    @MainActor func testMenuAndGameKeepOneDone() {
        let app = launch()
        tapArcade(app)
        let done = app.buttons.matching(identifier: "arcade.done")
        XCTAssertEqual(done.count, 1)
        XCTAssertTrue(done.firstMatch.isHittable)
        tap(app, "Privacy Patrol")
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 20))
        XCTAssertEqual(done.count, 1)
        XCTAssertTrue(done.firstMatch.isHittable)
        tap(app, "Pause")
        tap(app, "Back to arcade")
        expect(app, "Privacy Patrol", "no menu after the game")
        XCTAssertEqual(done.count, 1)
        XCTAssertTrue(done.firstMatch.isHittable)
        done.firstMatch.tap()
        XCTAssertTrue(app.buttons["path.arcade"].waitForExistence(timeout: 10), "not back on the path")
    }

    /// Leaving the app holds the run until Resume, and the sound choices stay
    /// for the next visit.
    @MainActor func testAwayPausesAndSoundChoicesAreKept() {
        let app = launch()
        tapArcade(app)
        tap(app, "Privacy Patrol")
        XCTAssertTrue(button(app, "Lock this").waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state != .runningForeground)
        app.activate()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 10), "the run went on without the student")
        shot(app, "c-paused")
        app.buttons["Resume"].tap()
        XCTAssertTrue(button(app, "Lock this").waitForExistence(timeout: 10))
        tap(app, "Pause")
        tap(app, "Turn music off")
        XCTAssertTrue(app.buttons["Turn music on"].waitForExistence(timeout: 5))
        app.buttons["arcade.done"].tap()
        tapArcade(app)
        tap(app, "Privacy Patrol")
        tap(app, "Pause")
        XCTAssertTrue(app.buttons["Turn music on"].waitForExistence(timeout: 10), "the music choice was lost")
        // Leave it as the next test expects to find it.
        app.buttons["Turn music on"].tap()
        XCTAssertTrue(app.buttons["Turn music off"].waitForExistence(timeout: 5))
    }

    /// The path stays where the student had scrolled it, and a pinch on the
    /// page doesn't push its controls off the screen.
    @MainActor func testKeepsThePlaceOnThePathAndIgnoresAPinch() {
        let app = launch()
        XCTAssertTrue(app.buttons["path.arcade"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1.5)
        app.swipeUp()
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1.5)
        // Any open lesson in full view, between the pinned rows and the tab bar.
        // (A locked one is no button, so the middle alone can hold none.)
        let top = app.frame.height * 0.24, bottom = app.tabBars.firstMatch.frame.minY
        let stop = app.buttons.allElementsBoundByIndex.first { $0.frame.minY > top && $0.frame.maxY < bottom && !$0.label.isEmpty }
        guard let label = stop?.label, let before = stop?.frame else { return XCTFail("no lesson in view") }
        tapArcade(app)
        // In a game: its Pause button is there whatever the fingers land on.
        tap(app, "Privacy Patrol")
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10))
        let pause = app.buttons["Pause"].frame
        app.webViews.firstMatch.pinch(withScale: 2.5, velocity: 3)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons["Pause"].exists, "Pause left the screen")
        XCTAssertEqual(app.buttons["Pause"].frame.width, pause.width, accuracy: 1, "the page zoomed")
        XCTAssertEqual(app.buttons["Pause"].frame.minX, pause.minX, accuracy: 1, "the page moved")
        app.buttons["arcade.done"].tap()
        XCTAssertTrue(app.buttons["path.arcade"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        let after = app.buttons[label].firstMatch
        XCTAssertTrue(after.exists, "\(label) scrolled away")
        XCTAssertEqual(after.frame.minY, before.minY, accuracy: 2, "the path moved")
    }

    @MainActor private func tapArcade(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["path.arcade"].waitForExistence(timeout: 20))
        app.buttons["path.arcade"].tap()
        XCTAssertTrue(button(app, "Catch Merc").waitForExistence(timeout: 20), "the menu never appeared")
    }
}
