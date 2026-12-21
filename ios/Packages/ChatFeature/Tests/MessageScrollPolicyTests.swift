import Testing
import CoreGraphics
import Foundation
import NetworkingKit
@testable import ChatFeature

// AUD-09: how the message list scrolls as replies arrive and stream, and
// AUD-08: when the lesson coach card makes room while the student types.

/// A list layout: `offset` is how far the student has scrolled down.
private func layout(offset: CGFloat = 0, content: CGFloat, viewport: CGFloat = 600,
                    latestTop: CGFloat = .infinity) -> MessageListGeometry {
    MessageListGeometry(contentMinY: -offset, contentHeight: content,
                        viewportHeight: viewport, latestMessageMinY: latestTop)
}

/// A policy that has seen `geometry` as its latest layout.
private func policy(at geometry: MessageListGeometry) -> MessageScrollPolicy {
    var policy = MessageScrollPolicy()
    _ = policy.geometryChanged(geometry)
    if geometry.latestMessageMinY.isFinite { policy.latestMessageMoved(minY: geometry.latestMessageMinY) }
    return policy
}

@Suite("MessageListGeometry")
struct MessageListGeometryTests {

    @Test("Distance from the bottom is what is left below the reading area")
    func distance() {
        #expect(layout(offset: 0, content: 1_000).distanceFromBottom == 400)
        #expect(layout(offset: 400, content: 1_000).distanceFromBottom == 0)
        #expect(layout(offset: 380, content: 1_000).isAtBottom, "within the tolerance")
        #expect(!layout(offset: 300, content: 1_000).isAtBottom)
    }

    @Test("A thread shorter than the reading area is at its top and its bottom")
    func shortThread() {
        let short = layout(content: 300)
        #expect(short.distanceFromBottom == 0)
        #expect(short.isAtBottom && short.isAtTop)
    }
}

@Suite("MessageScrollPolicy (AUD-09)")
struct MessageScrollPolicyTests {

    @Test("A new reply placeholder glides to the bottom; a loaded thread jumps there")
    func newLatestMessage() {
        var policy = MessageScrollPolicy()
        let result1 = policy.latestMessageChanged(isNewReply: true)
        #expect(result1 == .scrollToBottom(animated: true))
        let result2 = policy.latestMessageChanged(isNewReply: false)
        #expect(result2 == .scrollToBottom(animated: false))
        #expect(policy.isFollowing)
    }

    @Test("A reply that fits the reading area is followed to its end and never held")
    func shortReplyIsFollowed() {
        var policy = policy(at: layout(offset: 400, content: 1_000, latestTop: 380))
        _ = policy.latestMessageChanged(isNewReply: true)
        policy.latestMessageMoved(minY: 380)
        for top in stride(from: CGFloat(380), through: 120, by: -40) {
            policy.latestMessageMoved(minY: top)
            let result3 = policy.latestMessageGrew()
            #expect(result3 == .scrollToBottom(animated: false))
        }
        #expect(!policy.didHoldCurrentReply)
    }

    @Test("A long reply is held at its first line once its top reaches the top of the reading area")
    func longReplyOpensAtItsTop() {
        var policy = policy(at: layout(offset: 400, content: 1_000))
        _ = policy.latestMessageChanged(isNewReply: true)
        policy.latestMessageMoved(minY: 200)
        let result4 = policy.latestMessageGrew()
        #expect(result4 == .scrollToBottom(animated: false))

        // Following has lifted the reply until its top is about two lines
        // from the top: hold it there, once.
        policy.latestMessageMoved(minY: MessageScrollPolicy.holdThreshold - 10)
        let result5 = policy.latestMessageGrew()
        #expect(result5 == .showLatestMessageTop)
        #expect(!policy.isFollowing)

        // The rest of the reply streams in below without moving the text.
        policy.latestMessageMoved(minY: 0)
        let result6 = policy.latestMessageGrew()
        #expect(result6 == .none)
        let result7 = policy.latestMessageGrew()
        #expect(result7 == .none)
    }

    @Test("A reply that starts at the top of the list is held at once (a lesson opener with no coach card)")
    func openerAtTopIsHeldAtOnce() {
        var policy = policy(at: layout(content: 120))
        _ = policy.latestMessageChanged(isNewReply: true)
        policy.latestMessageMoved(minY: 12)
        let result8 = policy.latestMessageGrew()
        #expect(result8 == .showLatestMessageTop)
    }

    @Test("A reply held while the thread still fits stays held as it grows past the screen")
    func holdSurvivesShortThread() {
        var policy = policy(at: layout(content: 200))
        _ = policy.latestMessageChanged(isNewReply: true)
        policy.latestMessageMoved(minY: 12)
        let held = policy.latestMessageGrew()
        #expect(held == .showLatestMessageTop)

        // Still shorter than the screen: trivially "at the bottom".
        _ = policy.geometryChanged(layout(content: 450, latestTop: 12))
        #expect(!policy.isFollowing)
        // Now longer than the screen, and the student hasn't moved.
        _ = policy.geometryChanged(layout(content: 900, latestTop: 12))
        let next = policy.latestMessageGrew()
        #expect(next == .none, "the reply keeps its first line at the top")
        #expect(policy.showsJumpPill)
    }

    @Test("A previous message's position never stands in for the new reply's")
    func staleLatestPositionIgnored() {
        var policy = policy(at: layout(offset: 400, content: 1_000, latestTop: 0))
        _ = policy.latestMessageChanged(isNewReply: true)
        #expect(policy.geometry.latestMessageMinY == .infinity)
        let result9 = policy.latestMessageGrew()
        #expect(result9 == .scrollToBottom(animated: false),
                "the old reply's top (0) must not hold the new one")
    }

    @Test("Scrolling up mid-stream stops the following — no yank back on the next delta")
    func scrollingUpStopsFollowing() {
        var policy = policy(at: layout(offset: 400, content: 1_000))
        _ = policy.latestMessageChanged(isNewReply: true)
        policy.latestMessageMoved(minY: 300)
        _ = policy.geometryChanged(layout(offset: 400, content: 1_000, latestTop: 300))

        // The student drags up 80 pt; the content did not get shorter.
        let result10 = policy.geometryChanged(layout(offset: 320, content: 1_000))
        #expect(result10 == .none)
        #expect(!policy.isFollowing)
        let result11 = policy.latestMessageGrew()
        #expect(result11 == .none)
    }

    @Test("New text below is not mistaken for the student scrolling")
    func growthIsNotAScroll() {
        var policy = policy(at: layout(offset: 400, content: 1_000))
        _ = policy.latestMessageChanged(isNewReply: true)
        // The content grew; its top didn't move.
        _ = policy.geometryChanged(layout(offset: 400, content: 1_040))
        #expect(policy.isFollowing)
    }

    @Test("Letting go at the end resumes following, without holding the same reply again")
    func returningResumes() {
        var policy = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = policy.geometryChanged(layout(offset: 400, content: 1_000))
        _ = policy.latestMessageChanged(isNewReply: true)
        policy.latestMessageMoved(minY: 20)
        let held = policy.latestMessageGrew()
        #expect(held == .showLatestMessageTop)

        // The student reads down to the end while it still streams.
        policy.studentScrolling(true)
        _ = policy.geometryChanged(layout(offset: 900, content: 1_500))
        policy.studentScrolling(false)
        #expect(policy.isFollowing)
        policy.latestMessageMoved(minY: -500)
        let next = policy.latestMessageGrew()
        #expect(next == .scrollToBottom(animated: false))
    }

    @Test("A hold that leaves the end just inside the tolerance stays a hold")
    func holdNearTheEndStays() {
        for reported in [false, true] {
            var policy = MessageScrollPolicy(knowsStudentScrolling: reported)
            _ = policy.geometryChanged(layout(offset: 105, content: 650, viewport: 532))
            _ = policy.latestMessageChanged(isNewReply: true)
            policy.latestMessageMoved(minY: 51)
            let held = policy.latestMessageGrew()
            #expect(held == .showLatestMessageTop)
            // Holding moved the reply's top up 51 pt; the end is now 29 pt
            // below the screen — "at the bottom", but not the student's doing.
            _ = policy.geometryChanged(layout(offset: 156, content: 717, viewport: 532, latestTop: 0))
            #expect(!policy.isFollowing, "reported: \(reported)")
            let next = policy.latestMessageGrew()
            #expect(next == .none)
        }
    }

    @Test("Without scroll phases (iOS 17), reaching the end alone doesn't resume following; the pill does")
    func iOS17ResumesByPill() {
        var policy = policy(at: layout(offset: 400, content: 1_000))
        _ = policy.geometryChanged(layout(offset: 300, content: 1_000))
        #expect(!policy.isFollowing)
        _ = policy.geometryChanged(layout(offset: 400, content: 1_000))
        #expect(!policy.isFollowing)
        let jump = policy.jumpToLatest()
        #expect(jump == .scrollToBottom(animated: true))
        #expect(policy.isFollowing)
    }

    @Test("The next reply gets its own hold")
    func eachReplyHeldOnce() {
        var policy = policy(at: layout(offset: 400, content: 1_000))
        _ = policy.latestMessageChanged(isNewReply: true)
        policy.latestMessageMoved(minY: 20)
        let result14 = policy.latestMessageGrew()
        #expect(result14 == .showLatestMessageTop)

        _ = policy.latestMessageChanged(isNewReply: true)
        #expect(!policy.didHoldCurrentReply)
        policy.latestMessageMoved(minY: 20)
        let result15 = policy.latestMessageGrew()
        #expect(result15 == .showLatestMessageTop)
    }

    @Test("Where the platform reports the student's scrolling, a lazy stack's own offset jumps change nothing")
    func reportedScrollingIgnoresOffsetJitter() {
        var policy = policy(at: layout(offset: 1_700, content: 2_000, viewport: 300))
        policy.studentScrolling(false)
        #expect(policy.isFollowing)
        // The stack re-measured rows above: offset and height jump on their own.
        _ = policy.geometryChanged(layout(offset: 1_590, content: 1_950, viewport: 300))
        #expect(policy.isFollowing, "not the student")
    }

    @Test("A reported drag stops following; letting go at the end resumes it, elsewhere not")
    func reportedScrolling() {
        var policy = policy(at: layout(offset: 700, content: 1_000, viewport: 300))
        policy.studentScrolling(true)
        #expect(!policy.isFollowing)
        let during = policy.latestMessageGrew()
        #expect(during == .none)

        _ = policy.geometryChanged(layout(offset: 400, content: 1_000, viewport: 300))
        policy.studentScrolling(false)
        #expect(!policy.isFollowing, "let go mid-thread")

        policy.studentScrolling(true)
        _ = policy.geometryChanged(layout(offset: 700, content: 1_000, viewport: 300))
        policy.studentScrolling(false)
        #expect(policy.isFollowing, "let go at the end")
    }

    @Test("The keyboard rising keeps a student at the bottom at the bottom")
    func keyboardKeepsBottom() {
        var policy = policy(at: layout(offset: 400, content: 1_000))
        let result16 = policy.geometryChanged(layout(offset: 400, content: 1_000, viewport: 300))
        #expect(result16
                == .scrollToBottom(animated: false))
        #expect(policy.isFollowing, "a reading-area change is not the student scrolling")
    }

    @Test("The keyboard leaves a student who scrolled up where they are")
    func keyboardLeavesReaderAlone() {
        var policy = policy(at: layout(offset: 100, content: 1_000))
        let result17 = policy.geometryChanged(layout(offset: 100, content: 1_000, viewport: 300))
        #expect(result17 == .none)
    }

    @Test("A footer appearing is shown only to a student following the end")
    func footerFollowsOnlyWhenFollowing() {
        var following = policy(at: layout(offset: 400, content: 1_000))
        #expect(following.footerChanged() == .scrollToBottom(animated: true))

        _ = following.geometryChanged(layout(offset: 100, content: 1_000))
        #expect(following.footerChanged() == .none)
    }

    @Test("A failure line alone opens at its first line; one that fits still lands at the end")
    func bareFailureOpensAtItsTop() {
        let following = policy(at: layout(offset: 400, content: 1_000))
        // `showLatestMessageTop` scrolls the row's top to the top of the
        // reading area, which stops at the end of the thread: a short
        // failure lands where the bottom would, Retry in view; one taller
        // than the reading area (an SE at AX5) shows its first sentence.
        #expect(following.footerChanged(latestIsBareFailure: true) == .showLatestMessageTop)
        #expect(following.footerChanged(latestIsBareFailure: false) == .scrollToBottom(animated: true))

        var reading = policy(at: layout(offset: 400, content: 1_000))
        _ = reading.geometryChanged(layout(offset: 100, content: 1_000))
        #expect(reading.footerChanged(latestIsBareFailure: true) == .none,
                "a student who scrolled up to re-read stays where they are")
    }

    @Test("Jump to latest goes to the bottom and resumes following")
    func jumpToLatest() {
        var policy = policy(at: layout(offset: 400, content: 1_000))
        _ = policy.geometryChanged(layout(offset: 100, content: 1_000))
        #expect(!policy.isFollowing)
        let result18 = policy.jumpToLatest()
        #expect(result18 == .scrollToBottom(animated: true))
        #expect(policy.isFollowing)
    }

    @Test("The pill shows only when the end is well out of view and there is room for it")
    func pillVisibility() {
        #expect(!policy(at: layout(offset: 400, content: 1_000)).showsJumpPill, "at the bottom")
        #expect(!policy(at: layout(offset: 300, content: 1_000)).showsJumpPill, "only 100 pt away")
        #expect(policy(at: layout(offset: 200, content: 1_000)).showsJumpPill)
        #expect(!policy(at: layout(offset: 200, content: 1_000, viewport: 150)).showsJumpPill,
                "an SE at AX3 with the keyboard up has no room for it")
        #expect(policy(at: layout(offset: 200, content: 1_000, viewport: 272)).showsJumpPill,
                "an SE at the default size with the keyboard up does")
        #expect(!MessageScrollPolicy().showsJumpPill, "nothing laid out yet")
    }

    @Test("The pill's own strip can't make it hide itself again")
    func pillStripDoesNotFlicker() {
        // 200 pt to share: the pill shows, and its ~52 pt strip leaves the
        // list 148 pt. Judged on the list alone it would hide again (below
        // the 180 pt minimum), bring the 200 pt back, show, and so on.
        var area = layout(offset: 200, content: 1_000, viewport: 148)
        area.readingAreaHeight = 200
        #expect(policy(at: area).showsJumpPill)

        // The strip only moves the end further away: once the student is
        // within `pillDistance` with the strip in place, it goes, and taking
        // the strip out brings the end closer still.
        var near = layout(offset: 800, content: 1_000, viewport: 148)
        near.readingAreaHeight = 200
        #expect(!policy(at: near).showsJumpPill)
        var nearWithoutStrip = layout(offset: 800, content: 1_000, viewport: 200)
        nearWithoutStrip.readingAreaHeight = 200
        #expect(!policy(at: nearWithoutStrip).showsJumpPill)

        // A small area stays pill-free however it's measured.
        var small = layout(offset: 200, content: 1_000, viewport: 150)
        small.readingAreaHeight = 150
        #expect(!policy(at: small).showsJumpPill)
    }

    @Test("Showing or hiding the pill's strip doesn't move a student who isn't at the end")
    func pillStripResizeLeavesReaderAlone() {
        var policy = policy(at: layout(offset: 200, content: 1_000, viewport: 600))
        #expect(policy.geometryChanged(layout(offset: 200, content: 1_000, viewport: 548)) == .none)
        #expect(policy.geometryChanged(layout(offset: 200, content: 1_000, viewport: 600)) == .none)
    }
}

@Suite("CoachCardPresence (AUD-08)")
struct CoachCardPresenceTests {

    @Test("Focusing the composer takes the card out when it is on screen")
    func hidesWhenOnScreen() {
        var presence = CoachCardPresence()
        let toBottom = presence.composerFocusChanged(
            focused: true, coachOnScreen: true, geometry: layout(content: 500))
        #expect(presence.isHiddenForTyping)
        #expect(toBottom, "a short thread is at its bottom: keep the end in view")
    }

    @Test("A card already scrolled away stays — taking it out would move the text being read")
    func staysWhenOffScreen() {
        var presence = CoachCardPresence()
        let toBottom = presence.composerFocusChanged(
            focused: true, coachOnScreen: false, geometry: layout(offset: 300, content: 1_200))
        #expect(!presence.isHiddenForTyping)
        #expect(!toBottom)
    }

    @Test("It comes back when the keyboard goes, at the top or the bottom")
    func returnsAtTopOrBottom() {
        var atBottom = CoachCardPresence()
        _ = atBottom.composerFocusChanged(focused: true, coachOnScreen: true, geometry: layout(content: 500))
        let result19 = atBottom.composerFocusChanged(focused: false, coachOnScreen: false,
                                              geometry: layout(offset: 600, content: 1_200))
        #expect(result19)
        #expect(!atBottom.isHiddenForTyping)

        var atTop = CoachCardPresence()
        _ = atTop.composerFocusChanged(focused: true, coachOnScreen: true, geometry: layout(content: 500))
        let result20 = atTop.composerFocusChanged(focused: false, coachOnScreen: false,
                                            geometry: layout(offset: 0, content: 1_200))
        #expect(!result20)
        #expect(!atTop.isHiddenForTyping)
    }

    @Test("Mid-thread it waits until the student reaches the top or the bottom")
    func waitsMidThread() {
        var presence = CoachCardPresence()
        _ = presence.composerFocusChanged(focused: true, coachOnScreen: true, geometry: layout(content: 500))
        _ = presence.composerFocusChanged(focused: false, coachOnScreen: false,
                                          geometry: layout(offset: 300, content: 1_200))
        #expect(presence.isHiddenForTyping)

        let result21 = presence.geometryChanged(composerFocused: false, geometry: layout(offset: 250, content: 1_200))
        #expect(!result21)
        #expect(presence.isHiddenForTyping)
        let result22 = presence.geometryChanged(composerFocused: false, geometry: layout(offset: 600, content: 1_200))
        #expect(result22)
        #expect(!presence.isHiddenForTyping)
    }

    @Test("On screen is worked out from the scroll offset, not a remembered frame")
    func onScreenFromOffset() {
        // The card is the first row: 12 pt of padding, then 136 pt of card.
        #expect(CoachCardPresence.isOnScreen(coachHeight: 136, topInset: 12, geometry: layout(content: 900)))
        #expect(CoachCardPresence.isOnScreen(coachHeight: 136, topInset: 12,
                                             geometry: layout(offset: 140, content: 900)))
        #expect(!CoachCardPresence.isOnScreen(coachHeight: 136, topInset: 12,
                                              geometry: layout(offset: 156, content: 900)),
                "the SE case: scrolled 156 pt, the card ended 8 pt above the top")
        #expect(!CoachCardPresence.isOnScreen(coachHeight: 0, topInset: 12, geometry: layout(content: 900)),
                "not measured yet")
    }

    @Test("Never back while the student is still typing")
    func notWhileTyping() {
        var presence = CoachCardPresence()
        _ = presence.composerFocusChanged(focused: true, coachOnScreen: true, geometry: layout(content: 500))
        let result23 = presence.geometryChanged(composerFocused: true, geometry: layout(content: 500))
        #expect(!result23)
        #expect(presence.isHiddenForTyping)
    }
}

@Suite("Lesson header copy (AUD-51)")
struct LessonHeaderCopyTests {

    @Test("The eyebrow places the lesson in its unit instead of an unlabelled 0/4")
    func eyebrowSaysWhichLesson() {
        #expect(CurriculumLessonView.eyebrow(unitLabel: "UNIT 01", lessonNumber: 2, totalInUnit: 4)
                == "UNIT 01 · LESSON 2 OF 4")
        #expect(CurriculumLessonView.eyebrow(unitLabel: "UNIT 01", lessonNumber: 2, totalInUnit: 0)
                == "UNIT 01 · LESSON 2")
    }

    @Test("The title gets two lines in the header, and moves to the thread at accessibility sizes")
    func titleIsAlwaysSomewhere() {
        // One line truncated every title at the default size.
        #expect(LessonHeaderBar.titleLineLimit == 2)
        #expect(LessonHeaderBar.showsTitle(at: .large))
        #expect(LessonHeaderBar.showsTitle(at: .xxxLarge))
        // There the header keeps its room for the lesson (AUD-08) and the
        // lesson view hands the title to the thread's first row instead.
        #expect(!LessonHeaderBar.showsTitle(at: .accessibility1))
        #expect(!LessonHeaderBar.showsTitle(at: .accessibility5))
    }
}

@Suite("Lesson replay fixture")
struct LessonReplayFixtureTests {

    @Test("The recorded replies parse cleanly, each first reply check a well-formed [Q]")
    func recordedRepliesParse() {
        #expect(LessonReplay.replies.count == 3)
        for reply in LessonReplay.replies.prefix(2) {
            let quizzes = BlockParser.parse(reply).compactMap { block -> QuizBlock? in
                if case .quiz(let quiz) = block { return quiz }
                return nil
            }
            #expect(quizzes.count == 1)
            #expect(quizzes.first?.isWellFormed == true)
        }
    }
}

@Suite("The end of the thread (AUD-09, AUD-29)")
@MainActor
struct ThreadEndTests {

    @Test("A reply that failed before any text is a failure line alone")
    func bareFailure() {
        #expect(MessageListView.isBareFailure(
            ChatMessage(role: .assistant, content: "", status: .failed(reason: "This network may be blocking Mercurius."))))
        #expect(MessageListView.isBareFailure(
            ChatMessage(role: .assistant, content: "  \n", status: .failed(reason: "Network error. Try again."))))
    }

    @Test("A cut-off reply, a reply still streaming, a settled reply and the student's turn are not")
    func notBareFailure() {
        #expect(!MessageListView.isBareFailure(
            ChatMessage(role: .assistant, content: "Half a reply", status: .failed(reason: "Network error. Try again."))))
        #expect(!MessageListView.isBareFailure(ChatMessage(role: .assistant, content: "", status: .streaming)))
        #expect(!MessageListView.isBareFailure(ChatMessage(role: .assistant, content: "Done.")))
        #expect(!MessageListView.isBareFailure(ChatMessage(role: .user, content: "")))
        #expect(!MessageListView.isBareFailure(nil))
    }
}

// Spec R2 scroll fixes: a "Merc asks" card changing at the end of the thread
// left the list scrolled past its end (blank), and the card moving under
// Merc's follow-up shifted the text being read; programmatic scrolls ran
// under the student's finger, and Jump to latest could land short.
@Suite("MessageScrollPolicy: the end of the thread moving (Spec R2)")
struct MessageScrollPolicyEndMovesTests {

    @Test("Past the end is measured: the blank strip a shrink leaves under the content")
    func overscrollMeasured() {
        #expect(layout(offset: 400, content: 1_000).overscrollPastEnd == 0, "at the end")
        #expect(layout(offset: 100, content: 1_000).overscrollPastEnd == 0, "mid-thread")
        #expect(layout(offset: 400, content: 700).overscrollPastEnd == 300,
                "the content got 300 pt shorter under the offset")
        #expect(layout(offset: 50, content: 300).overscrollPastEnd == 50,
                "a thread that fits rests at its top")
        #expect(layout(offset: -40, content: 1_000).overscrollPastEnd == 0, "a pull at the top")
        #expect(layout(offset: 400, content: 700).isAtBottom,
                "past the end still reads as at the bottom, so the pill can't rescue it")
    }

    @Test("Content shrinking under a student at the end puts them back at the end (blank list after a card reply)")
    func shrinkPastEndReturnsToEnd() {
        for reported in [false, true] {
            var policy = MessageScrollPolicy(knowsStudentScrolling: reported)
            _ = policy.geometryChanged(layout(offset: 400, content: 1_000))
            // A wrong answer: the card at the end loses its choices.
            let result = policy.geometryChanged(layout(offset: 400, content: 760))
            #expect(result == .scrollToBottom(animated: false), "reported: \(reported)")
        }
    }

    @Test("A shrink corrects even a student who isn't followed (a held reply)")
    func shrinkPastEndCorrectsWhenNotFollowing() {
        var policy = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = policy.geometryChanged(layout(offset: 400, content: 1_000))
        _ = policy.latestMessageChanged(isNewReply: true)
        policy.latestMessageMoved(minY: 20)
        #expect(policy.latestMessageGrew() == .showLatestMessageTop)
        #expect(!policy.isFollowing)
        #expect(policy.geometryChanged(layout(offset: 400, content: 600)) == .scrollToBottom(animated: false))
        #expect(!policy.isFollowing, "the correction doesn't resume following")
    }

    @Test("A shrink that leaves the end in view, or happens mid-drag, moves nothing")
    func shrinkLeftAlone() {
        var reading = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = reading.geometryChanged(layout(offset: 100, content: 1_000))
        #expect(reading.geometryChanged(layout(offset: 100, content: 800)) == .none, "mid-thread")

        var dragging = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = dragging.geometryChanged(layout(offset: 400, content: 1_000))
        dragging.studentScrolling(true)
        #expect(dragging.geometryChanged(layout(offset: 400, content: 800)) == .none,
                "never fight the student's finger")

        // A rubber-band past the end without the content shrinking is the
        // student's own bounce, never corrected.
        var bouncing = MessageScrollPolicy()
        _ = bouncing.geometryChanged(layout(offset: 400, content: 1_000))
        #expect(bouncing.geometryChanged(layout(offset: 460, content: 1_000)) == .none)
    }

    @Test("A reading-area change never scrolls under the student's finger")
    func viewportChangeMidDrag() {
        var policy = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = policy.geometryChanged(layout(offset: 400, content: 1_000))
        policy.studentScrolling(true)
        #expect(policy.geometryChanged(layout(offset: 400, content: 1_000, viewport: 548)) == .none)
    }

    @Test("A reading-area change that leaves the end where it was scrolls nothing")
    func viewportChangeEndKept() {
        // The pill's strip went and the list kept its end in place itself.
        var kept = policy(at: layout(offset: 452, content: 1_000, viewport: 548))
        #expect(kept.geometryChanged(layout(offset: 400, content: 1_000, viewport: 600)) == .none)
        // The same change under an offset that stayed put leaves a blank
        // strip at the bottom: back to the end.
        var blank = policy(at: layout(offset: 452, content: 1_000, viewport: 548))
        #expect(blank.geometryChanged(layout(offset: 452, content: 1_000, viewport: 600))
                == .scrollToBottom(animated: false))
    }

    @Test("A card that followed the exchange keeps a held reply at its first line")
    func cardMoveKeepsHold() {
        var policy = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = policy.geometryChanged(layout(offset: 400, content: 1_000))
        _ = policy.latestMessageChanged(isNewReply: true)
        policy.latestMessageMoved(minY: 20)
        #expect(policy.latestMessageGrew() == .showLatestMessageTop)
        // answer_done: the card left from above the reply and went under it.
        #expect(policy.cardFollowedExchange() == .showLatestMessageTop)
        #expect(!policy.isFollowing)
    }

    @Test("A followed reply pushed up by the card is held at its first line; one still in view stays followed")
    func cardMoveForFollower() {
        var pushed = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = pushed.geometryChanged(layout(offset: 400, content: 1_000))
        _ = pushed.latestMessageChanged(isNewReply: true)
        pushed.latestMessageMoved(minY: 300)
        #expect(pushed.latestMessageGrew() == .scrollToBottom(animated: false))
        #expect(pushed.cardFollowedExchange() == .none, "waits for the new layout")
        // The card (400 pt) moved from above the reply to below it.
        #expect(pushed.latestMessageMoved(minY: -100) == .showLatestMessageTop)
        #expect(!pushed.isFollowing)
        #expect(pushed.didHoldCurrentReply)
        #expect(pushed.latestMessageGrew() == .none)

        var inView = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = inView.geometryChanged(layout(offset: 400, content: 1_000))
        _ = inView.latestMessageChanged(isNewReply: true)
        inView.latestMessageMoved(minY: 400)
        _ = inView.latestMessageGrew()
        #expect(inView.cardFollowedExchange() == .none)
        #expect(inView.latestMessageMoved(minY: 320) == .none, "a small card: the reply is still in view")
        #expect(inView.isFollowing)
        #expect(inView.latestMessageMoved(minY: 10) == .none, "checked once, on the move's own layout")
    }

    @Test("A move reported after its own layout (the reply's top already past it) holds nothing")
    func cardMoveLayoutFirst() {
        var policy = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = policy.geometryChanged(layout(offset: 400, content: 1_000))
        _ = policy.latestMessageChanged(isNewReply: true)
        policy.latestMessageMoved(minY: 300)
        _ = policy.latestMessageGrew()
        // Stale or not, a top already past the threshold can't tell whether
        // this move pushed it there: the student stays where they are.
        policy.latestMessageMoved(minY: -100)
        #expect(policy.cardFollowedExchange() == .none)
        #expect(policy.isFollowing)
        #expect(policy.latestMessageMoved(minY: -150) == .none)
    }

    @Test("A long reply read to its end after Jump to latest isn't pulled back to its first line when the card moves")
    func cardMoveAfterJumpLeavesLongReplyAlone() {
        var policy = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = policy.geometryChanged(layout(offset: 400, content: 1_000))
        _ = policy.latestMessageChanged(isNewReply: true)
        policy.latestMessageMoved(minY: 20)
        #expect(policy.latestMessageGrew() == .showLatestMessageTop, "the long reply is held")
        #expect(policy.jumpToLatest() == .scrollToBottom(animated: true))
        _ = policy.geometryChanged(layout(offset: 1_400, content: 2_000))
        // Following its end: the reply's top is far above the reading area.
        policy.latestMessageMoved(minY: -800)
        #expect(policy.latestMessageGrew() == .scrollToBottom(animated: false))
        // The reply finished and the card moved under it.
        #expect(policy.cardFollowedExchange() == .none)
        #expect(policy.isFollowing)
        #expect(policy.latestMessageMoved(minY: -1_150) == .none)
        #expect(policy.isFollowing, "still at the end, with the card under the reply")
    }

    @Test("A long followed reply that was never held isn't held by the card's move")
    func cardMoveLongFollowedReplyNeverHeld() {
        // Following resumed at the end of a long reply that hadn't been
        // held yet (its top crossed the threshold between deltas).
        var policy = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = policy.geometryChanged(layout(offset: 1_400, content: 2_000))
        policy.latestMessageMoved(minY: -600)
        #expect(policy.cardFollowedExchange() == .none)
        #expect(policy.latestMessageMoved(minY: -950) == .none)
        #expect(policy.isFollowing)
    }

    @Test("A card that followed the exchange leaves a student who scrolled away where they are")
    func cardMoveLeavesReaderAlone() {
        var policy = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = policy.geometryChanged(layout(offset: 400, content: 1_000))
        _ = policy.latestMessageChanged(isNewReply: true)
        policy.latestMessageMoved(minY: 20)
        #expect(policy.latestMessageGrew() == .showLatestMessageTop)
        policy.studentScrolling(true)
        _ = policy.geometryChanged(layout(offset: 100, content: 1_000))
        policy.studentScrolling(false)
        #expect(policy.cardFollowedExchange() == .none)
        #expect(policy.latestMessageMoved(minY: -300) == .none)
    }

    @Test("iOS 17: the shrink correction's own scroll isn't read as the student scrolling up")
    func shrinkCorrectionNotAStudentScroll() {
        var policy = MessageScrollPolicy()
        _ = policy.geometryChanged(layout(offset: 400, content: 1_000))
        #expect(policy.isFollowing)
        #expect(policy.geometryChanged(layout(offset: 400, content: 760)) == .scrollToBottom(animated: false))
        // The correction's layout: the content moved down to its end.
        #expect(policy.geometryChanged(layout(offset: 160, content: 760)) == .none)
        #expect(policy.isFollowing, "the correction is the policy's own move")
        // A real scroll up after it still stops the following.
        _ = policy.geometryChanged(layout(offset: 60, content: 760))
        #expect(!policy.isFollowing)
    }

    @Test("iOS 17: scrolling down through a held reply ends the hold, so the card's move leaves the student there")
    func iOS17ScrollDownEndsHold() {
        var policy = MessageScrollPolicy()
        _ = policy.geometryChanged(layout(offset: 400, content: 1_000))
        _ = policy.latestMessageChanged(isNewReply: true)
        _ = policy.geometryChanged(layout(offset: 400, content: 1_000))   // the glide's layout
        policy.latestMessageMoved(minY: 20)
        #expect(policy.latestMessageGrew() == .showLatestMessageTop)
        #expect(policy.isHoldingReply)
        _ = policy.geometryChanged(layout(offset: 420, content: 1_000))   // the hold's own scroll
        #expect(policy.isHoldingReply, "the hold's own scroll keeps it")
        _ = policy.geometryChanged(layout(offset: 420, content: 1_400))   // the reply streams below
        #expect(policy.isHoldingReply)
        _ = policy.geometryChanged(layout(offset: 700, content: 1_400))   // the student reads on, down
        #expect(!policy.isHoldingReply)
        #expect(policy.cardFollowedExchange() == .none, "no yank back to the first line")
    }

    @Test("Jump to latest settles at the end once a lazy stack has re-measured")
    func jumpSettles() {
        var policy = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = policy.geometryChanged(layout(offset: 100, content: 2_000))
        policy.studentScrolling(true)
        policy.studentScrolling(false)
        #expect(policy.jumpToLatest() == .scrollToBottom(animated: true))
        // The rows above were only estimated: the scroll landed mid-answer.
        _ = policy.geometryChanged(layout(offset: 1_100, content: 2_300))
        #expect(policy.settleAtBottom() == .scrollToBottom(animated: false))
        _ = policy.geometryChanged(layout(offset: 1_700, content: 2_300))
        #expect(policy.settleAtBottom() == .none, "at the end: done")

        _ = policy.geometryChanged(layout(offset: 1_100, content: 2_300))
        policy.studentScrolling(true)
        #expect(policy.settleAtBottom() == .none, "the student took over")
    }
}

// Replays of what the simulator logged (iPhone 16, mock server) when a
// "Merc asks" choice was tapped on a two-message thread (question + answer
// with its card): the coach intro collapses and the student's turn and
// Merc's placeholder arrive in one update, under an offset that stays put.
@Suite("MessageScrollPolicy: a card choice on a two-message thread (Spec R2)")
struct CardChoiceSequenceTests {

    @Test("Lazy stack replay: the content shrank 1,031 → 584 pt under the offset; the list goes back to the end")
    func lazyReplay() {
        var policy = MessageScrollPolicy(knowsStudentScrolling: true)
        // At the end after Jump to latest, the card on screen.
        _ = policy.geometryChanged(layout(offset: 504, content: 1_031, viewport: 527))
        #expect(policy.latestMessageChanged(isNewReply: true) == .scrollToBottom(animated: true))
        // The same update: the intro collapsed and the stack re-estimated.
        #expect(policy.geometryChanged(layout(offset: 510, content: 850, viewport: 527))
                == .scrollToBottom(animated: false), "past the end by 187 pt")
        #expect(policy.geometryChanged(layout(offset: 510, content: 584, viewport: 527))
                == .scrollToBottom(animated: false), "past the end by 453 pt: a blank list")
        // The correction lands at the end; following goes on.
        #expect(policy.geometryChanged(layout(offset: 57, content: 584, viewport: 527)) == .none)
        #expect(policy.isFollowing)
        policy.latestMessageMoved(minY: 454)
        #expect(policy.latestMessageGrew() == .scrollToBottom(animated: false))
    }

    @Test("Eager stack replay: the collapse leaves 11 pt past the end, corrected; the follow-up is followed, then held when the card's move pushes its first line off")
    func eagerReplay() {
        var policy = MessageScrollPolicy(knowsStudentScrolling: true)
        _ = policy.geometryChanged(layout(offset: 491, content: 1_018, viewport: 527))   // at the end
        #expect(policy.latestMessageChanged(isNewReply: true) == .scrollToBottom(animated: true))
        #expect(policy.geometryChanged(layout(offset: 491, content: 1_007, viewport: 527))
                == .scrollToBottom(animated: false), "11 pt past the end")
        _ = policy.geometryChanged(layout(offset: 480, content: 1_007, viewport: 527))
        #expect(policy.isFollowing)

        // Merc's follow-up streams at the end and is followed.
        policy.latestMessageMoved(minY: 463)
        #expect(policy.latestMessageGrew() == .scrollToBottom(animated: false))
        _ = policy.geometryChanged(layout(offset: 561, content: 1_088, viewport: 527))
        policy.latestMessageMoved(minY: 381)
        #expect(policy.latestMessageGrew() == .scrollToBottom(animated: false))
        // It finished: the card moved from above it to under it, pushing its
        // first line from 381 to -172.
        #expect(policy.cardFollowedExchange() == .none)
        #expect(policy.latestMessageMoved(minY: -172) == .showLatestMessageTop)
        #expect(!policy.isFollowing)
    }
}

@Suite("MessageListView: which stack the thread uses")
struct ThreadStackChoiceTests {
    @Test("Eager where Merc asks cards are drawn, as in lessons; lazy only in a card-less chat (the Mac)")
    func stackChoice() {
        #expect(!MessageListView.threadIsLazy(lessonStyle: false, drawsCoachCards: true),
                "the Ask chat's tall answer + card rows broke a lazy stack's estimates")
        #expect(!MessageListView.threadIsLazy(lessonStyle: true, drawsCoachCards: false))
        #expect(!MessageListView.threadIsLazy(lessonStyle: true, drawsCoachCards: true))
        #expect(MessageListView.threadIsLazy(lessonStyle: false, drawsCoachCards: false))
    }
}

@Suite("LatestCardHost (Spec R2)")
struct LatestCardHostTests {
    private static let card = CoachCardState(
        status: .open,
        card: CoachCardPayload(cardId: "c1", turn: 0, kind: .singleChoice, prompt: "Which?",
                               choices: [CoachChoice(id: "a", label: "A"), CoachChoice(id: "b", label: "B")]),
        token: "t")

    @Test("Only a card that followed the exchange under the same latest message counts as a move")
    func moveDetection() {
        let answer = ChatMessage(role: .assistant, content: "Answer", coach: Self.card)
        let reply = ChatMessage(role: .user, content: "B",
                                coachReply: CoachReplyRef(cardId: "c1", turn: 0, choiceId: "b"))
        var followUp = ChatMessage(role: .assistant, content: "Right", status: .streaming)

        let arrived = LatestCardHost(messages: [answer])
        #expect(arrived.followedOwner == nil, "a card under its own answer hasn't moved")

        let streaming = LatestCardHost(messages: [answer, reply, followUp])
        #expect(streaming.followedOwner == nil)
        #expect(!streaming.cardMovedIn(from: arrived), "a new latest message is not a move")

        followUp.status = .idle
        let done = LatestCardHost(messages: [answer, reply, followUp])
        #expect(done.followedOwner == answer.id)
        #expect(done.cardMovedIn(from: streaming))
        #expect(!done.cardMovedIn(from: done))

        // A thread loaded with the card already under its last follow-up.
        #expect(!done.cardMovedIn(from: LatestCardHost(messages: [])))
    }
}
