import DesignSystem
import Testing
@testable import ChatFeature

/// What the white complete page shows for each kind of completion. The rules
/// are the same on every platform; the page itself is drawn on iPhone only
/// (`WhiteLessonPageTests`).
@Suite("The white lesson's rules")
@MainActor
struct WhiteLessonTests {
    private func parts(before: Int = 1, done: Int = 2, basics: Bool = false, isCalm: Bool = false,
                       hasGame: Bool = true, hasShare: Bool = true) -> LessonCompleteOverlay.Parts {
        LessonCompleteOverlay(
            lessonTitle: "The alignment problem", unitLabel: "UNIT 05", lessonNumber: 1, reduceMotion: false,
            onNext: {}, onBackToLessons: {}, onDismiss: {},
            basicsWrapUp: basics ? BasicsWrapUp(tryThisToday: "Ask one question.") : nil,
            share: hasShare ? UnitShare(before: before, done: done, total: 4) : nil,
            practiceGame: hasGame ? PracticeGameOffer(title: "Play", detail: "A game") {} : nil,
            isCalm: isCalm
        ).parts
    }

    @Test("A lesson done for the first time has all of it")
    func firstTime() {
        #expect(parts() == .init(hasRing: true, hasConfetti: true, hasCount: true, hasGame: true))
        #expect(parts(hasGame: false).hasGame == false)
    }

    @Test("Basics is calm: no ring, confetti, count or game")
    func basics() {
        #expect(parts(basics: true) == .init(hasRing: false, hasConfetti: false, hasCount: false, hasGame: false))
    }

    @Test("After help lines there is no ring, confetti or game, and the words stay")
    func calm() {
        #expect(parts(isCalm: true) == .init(hasRing: false, hasConfetti: false, hasCount: true, hasGame: false))
    }

    @Test("Which threads end calmly, and which offer no game")
    func helpInTheThread() {
        typealias View = CurriculumLessonView
        let plain = [ChatMessage(role: .user, content: "done"), ChatMessage(role: .assistant, content: "Good thinking.")]
        #expect(!View.endsCalmly(plain) && View.offersGame(after: plain))

        // The server's own word for it, and any reply after it.
        var flagged = ChatMessage(role: .assistant, content: "I'm glad you told me.")
        flagged.needsSupport = true
        #expect(View.endsCalmly([flagged] + plain) && !View.offersGame(after: [flagged] + plain))

        // Help lines in the words alone keep the game away.
        let lines = [ChatMessage(role: .assistant, content: "Call or text 988, or text HOME to 741741.")] + plain
        #expect(!View.offersGame(after: lines))
        // A student who types the number isn't a reply that gave it.
        #expect(View.offersGame(after: [ChatMessage(role: .user, content: "26 x 38 is 988")] + plain))
    }

    @Test("A lesson done before keeps its ring and throws nothing")
    func again() {
        let shown = parts(before: 2, done: 2)
        #expect(shown.hasRing && !shown.hasConfetti)
    }

    @Test("Without a share there is no ring, count or confetti")
    func noShare() {
        let shown = parts(hasShare: false)
        #expect(!shown.hasRing && !shown.hasConfetti && !shown.hasCount)
    }

    @Test("The defaults of a call that passes none of it: no ring and no game")
    func defaults() {
        let shown = LessonCompleteOverlay(lessonTitle: "T", reduceMotion: true, onNext: {}, onBackToLessons: {}, onDismiss: {}).parts
        #expect(shown == .init(hasRing: false, hasConfetti: false, hasCount: false, hasGame: false))
    }

    @Test("The ring's share: what was recorded, or under -ForceCelebrate what this lesson would add")
    func share() {
        typealias View = CurriculumLessonView
        #expect(View.unitShare(before: 2, now: 3, total: 4, isRecorded: true) == UnitShare(before: 2, done: 3, total: 4))
        #expect(View.unitShare(before: 3, now: 3, total: 4, isRecorded: true)?.hasGrown == false)
        #expect(View.unitShare(before: 0, now: 0, total: 4, isRecorded: false) == UnitShare(before: 0, done: 1, total: 4))
        #expect(View.unitShare(before: 4, now: 4, total: 4, isRecorded: false) == UnitShare(before: 4, done: 4, total: 4))
        #expect(View.unitShare(before: 0, now: 0, total: 0, isRecorded: true) == nil)
    }

    @Test("The way back to the last reply is there, except over what the lesson unlocked")
    func dismiss() {
        #expect(LessonCompleteOverlay.offersDismiss(holdsAccessory: false))
        #expect(!LessonCompleteOverlay.offersDismiss(holdsAccessory: true))
    }
}
