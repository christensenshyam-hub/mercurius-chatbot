import CoreGraphics

/// Where the message list stood at its last layout, in the list's own
/// coordinates: 0 is the top of the visible reading area.
struct MessageListGeometry: Equatable, Sendable {
    /// Top of the scrolled content: 0 at the top of the thread, negative once
    /// the student has scrolled down.
    var contentMinY: CGFloat = 0
    var contentHeight: CGFloat = 0
    /// Height of the visible reading area (it shrinks when the keyboard is up,
    /// and while the "Jump to latest" pill takes its strip below the list).
    var viewportHeight: CGFloat = 0
    /// Height of the whole area the list and the pill's strip share. It
    /// doesn't change when the pill comes or goes, so whether the pill fits
    /// is judged on it (judged on the shrunken list, the pill would hide
    /// itself again). 0 until measured; then the larger of the two counts.
    var readingAreaHeight: CGFloat = 0
    /// Top of the latest message's row. `.infinity` until that row has been
    /// laid out — a value from an earlier message must never stand in for it.
    var latestMessageMinY: CGFloat = .infinity

    /// How far the end of the thread sits below the reading area.
    var distanceFromBottom: CGFloat {
        max(0, contentHeight + contentMinY - viewportHeight)
    }

    /// How far the content sits above where it can rest at the end (it
    /// can't rest above its top, nor with its end above the bottom of the
    /// reading area). Above 0 the bottom of the reading area is blank: the
    /// content got shorter, or the reading area taller, under an offset that
    /// stayed put. `distanceFromBottom` reads 0 there.
    var overscrollPastEnd: CGFloat {
        let restingMinY = min(0, viewportHeight - contentHeight)
        return max(0, restingMinY - contentMinY)
    }

    var isAtBottom: Bool { distanceFromBottom <= MessageScrollPolicy.bottomTolerance }
    var isAtTop: Bool { contentMinY >= -MessageScrollPolicy.bottomTolerance }
}

/// How the message list scrolls as the thread changes (AUD-09). Pure, so the
/// rules are unit-tested; `MessageListView` feeds it layout and performs what
/// it returns.
///
/// - A new latest message (the student's send with Merc's placeholder, a
///   lesson opener, Retry, Explain more, a loaded thread) goes to the bottom,
///   so the student sees what they sent and that Merc is working.
/// - A streaming reply is followed only while the student is at the bottom.
///   Once the reply's own top reaches the top of the reading area it is held
///   there — once per reply — so a long reply opens at its first line, not
///   its last, and the rest streams in below.
/// - Scrolling up stops the following at once; coming back to the bottom
///   resumes it. Elsewhere, a "Jump to latest" pill offers the way down.
/// - When the reading area changes height (the keyboard), a student who was
///   at the bottom stays at the bottom.
/// - The list is never left scrolled past its end: when the content gets
///   shorter under the offset (a "Merc asks" card at the end folding or
///   losing its choices), it goes back to the end. Past the end reads as "at
///   the bottom", so the pill could never offer the way back.
/// - A card that follows the exchange (drawn under Merc's follow-up once it
///   finishes, `CoachCardPlacement`) leaves from above the reply: a reply
///   held at its first line stays there, and a followed one it pushes off
///   the top is held at its first line.
/// - Nothing here scrolls while the student's finger is on the list.
struct MessageScrollPolicy: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case none
        case scrollToBottom(animated: Bool)
        /// Put the top of the latest message at the top of the reading area.
        case showLatestMessageTop
    }

    /// How close to the end still counts as being at the bottom.
    static let bottomTolerance: CGFloat = 36
    /// A followed reply is held at its top once its top edge rises to within
    /// this distance of the top of the reading area (about two lines), so the
    /// hold moves the text the same way following did, never back.
    static let holdThreshold: CGFloat = 56
    /// How far from the end the student must be before the pill shows.
    static let pillDistance: CGFloat = 120
    /// Below this reading height (an SE at accessibility sizes with the
    /// keyboard up has about 150 pt) the pill would cover much of the text,
    /// so it stays away.
    static let pillMinimumViewport: CGFloat = 180

    /// Whether new text is followed to the bottom.
    private(set) var isFollowing = true
    /// The platform reports when the student scrolls (iOS 18+). Then that,
    /// not offset changes, says who moved the list — a lazy stack shifts its
    /// own offset as it measures rows it had only estimated, and our own
    /// scrolls move it too.
    private(set) var knowsStudentScrolling: Bool

    init(knowsStudentScrolling: Bool = false) {
        self.knowsStudentScrolling = knowsStudentScrolling
    }
    /// The current reply has already been held at its top.
    private(set) var didHoldCurrentReply = false
    /// The current reply is held at its first line and the student hasn't
    /// moved the list since.
    private(set) var isHoldingReply = false
    /// The student is dragging or flinging the list (reported, iOS 18+).
    private(set) var isStudentScrolling = false
    /// A card just followed the exchange under the followed reply, whose
    /// first line was still in view: the reply's next position says whether
    /// the move pushed it off the top.
    private var checksHoldAfterCardMove = false
    /// iOS 17 (no scroll phases): the policy just put the latest reply's
    /// first line at the top, so the next offset change is its own, not the
    /// student scrolling down through a held reply.
    private var expectsOwnHoldScroll = false
    private(set) var geometry = MessageListGeometry()

    /// A new message became the latest. `isNewReply`: it is Merc's empty
    /// placeholder for a reply about to stream (animate the move); otherwise
    /// a thread was loaded (jump).
    mutating func latestMessageChanged(isNewReply: Bool) -> Action {
        isFollowing = true
        didHoldCurrentReply = false
        isHoldingReply = false
        checksHoldAfterCardMove = false
        geometry.latestMessageMinY = .infinity
        return own(.scrollToBottom(animated: isNewReply))
    }

    /// The latest message's text changed (a streamed delta, or a reply that
    /// arrived whole). Uses the layout from before the change.
    mutating func latestMessageGrew() -> Action {
        guard isFollowing else { return .none }
        if !didHoldCurrentReply, geometry.latestMessageMinY <= Self.holdThreshold {
            didHoldCurrentReply = true
            isHoldingReply = true
            isFollowing = false
            return own(.showLatestMessageTop)
        }
        return own(.scrollToBottom(animated: false))
    }

    /// Something below the latest message appeared or went (the Retry or
    /// Explain more footer), or the latest reply failed. Someone following
    /// keeps seeing the end — except when the latest message is a failure
    /// line alone (the reply failed before any text): then it opens at its
    /// first line, as a reply does. Scrolling its top to the top of the
    /// reading area stops at the end of the thread, so a failure that fits
    /// lands exactly as the bottom would, Retry and all; one taller than the
    /// reading area (an SE at AX5) no longer opens mid-sentence at its end.
    func footerChanged(latestIsBareFailure: Bool = false) -> Action {
        guard isFollowing else { return .none }
        return latestIsBareFailure ? .showLatestMessageTop : .scrollToBottom(animated: true)
    }

    /// The student tapped "Jump to latest".
    mutating func jumpToLatest() -> Action {
        isFollowing = true
        isHoldingReply = false
        checksHoldAfterCardMove = false
        return own(.scrollToBottom(animated: true))
    }

    /// After a scroll to the bottom (Jump to latest, opening a thread): a
    /// lazy stack only estimates the rows it hasn't drawn, so one scroll can
    /// land short — mid-answer. Asked again on later layouts, this repeats
    /// the scroll (without animation) until the end is in view, unless the
    /// student took over.
    func settleAtBottom() -> Action {
        guard isFollowing, !isStudentScrolling else { return .none }
        if geometry.contentHeight > 0, geometry.isAtBottom, geometry.overscrollPastEnd <= 0.5 { return .none }
        return .scrollToBottom(animated: false)
    }

    /// A "Merc asks" card followed the exchange: it left from under the
    /// answer, above the student's reply and Merc's follow-up, and is now
    /// drawn under that follow-up (the latest message). The content's height
    /// didn't change, so its offset didn't either, and the follow-up moved up
    /// by the card's height. A reply held at its first line goes back there.
    /// A followed one is held at its first line only when this move is what
    /// pushes that line off the top: its top was still in view before the
    /// move (this runs before the move's layout, so `geometry` is the
    /// layout from before it), and the reply's next position
    /// (`latestMessageMoved`) is past the top. A long reply whose top was
    /// already above the reading area (the student followed it to its end)
    /// is left alone: they stay at the end, with the card under it.
    mutating func cardFollowedExchange() -> Action {
        if isHoldingReply { return own(.showLatestMessageTop) }
        guard isFollowing, !didHoldCurrentReply,
              geometry.latestMessageMinY > Self.holdThreshold else { return .none }
        checksHoldAfterCardMove = true
        return .none
    }

    /// A new layout of the list arrived.
    mutating func geometryChanged(_ new: MessageListGeometry) -> Action {
        let old = geometry
        geometry = new
        if old.viewportHeight > 0, abs(new.viewportHeight - old.viewportHeight) > 0.5 {
            // The reading area changed height — the keyboard rose or fell.
            // The content keeps its offset, so without help the end of the
            // thread (the question being answered) slides under the composer.
            // Not under the student's finger (a scroll then cancels the tap
            // or drag it lands in), and not when the end stayed where it was.
            guard old.isAtBottom, !isStudentScrolling else { return .none }
            let endStayed = new.distanceFromBottom <= old.distanceFromBottom + 0.5
                && new.overscrollPastEnd <= 0.5
            return endStayed ? .none : own(.scrollToBottom(animated: false))
        }
        if !isStudentScrolling, old.contentHeight > 0,
           new.contentHeight < old.contentHeight - 0.5, new.overscrollPastEnd > 0.5 {
            // The content got shorter under the offset and left a blank strip
            // (or a blank screen) below its end: back to the end. Following,
            // holding and the pill are untouched; the end is where the
            // student was.
            return own(.scrollToBottom(animated: false))
        }
        guard !knowsStudentScrolling, abs(new.contentMinY - old.contentMinY) > 0.5 else { return .none }
        if expectsOwnHoldScroll {
            // The hold's own scroll to the reply's first line (either way).
            expectsOwnHoldScroll = false
            return .none
        }
        // iOS 17 has no scroll phases, so infer a drag from the offset: the
        // content moved down without getting shorter means the student
        // scrolled up, and following now would yank them back. The offset
        // can't say who moved the list down to the end (holding a reply does
        // too), so there following resumes only on a new turn or the pill.
        // Coming back from past the end (the shrink correction above, or a
        // rubber-band settling) is not a scroll up: the student is at the
        // end, as before.
        if new.contentMinY > old.contentMinY, new.contentHeight >= old.contentHeight - 0.5,
           old.overscrollPastEnd <= 0.5 {
            isFollowing = false
            isHoldingReply = false
            checksHoldAfterCardMove = false
        } else if new.contentMinY < old.contentMinY {
            // Moved up: the student scrolling down through a held reply ends
            // the hold (a card that then follows the exchange mustn't pull
            // them back to its first line).
            isHoldingReply = false
        }
        return .none
    }

    /// An action the view will perform. Putting the latest reply's first
    /// line at the top is remembered so that, on iOS 17, its offset change
    /// isn't read as the student scrolling down through the hold.
    private mutating func own(_ action: Action) -> Action {
        if action == .showLatestMessageTop { expectsOwnHoldScroll = true }
        return action
    }

    /// The student started (`true`) or stopped (`false`) dragging or
    /// flinging the list — reported by the platform where it can (iOS 18+).
    /// A drag stops the following at once; letting go at the end of the
    /// thread resumes it.
    mutating func studentScrolling(_ scrolling: Bool) {
        knowsStudentScrolling = true
        isStudentScrolling = scrolling
        if scrolling {
            isHoldingReply = false
            checksHoldAfterCardMove = false
        }
        isFollowing = scrolling ? false : isAtEndOfLongThread(geometry)
    }

    /// At the end of a thread longer than the screen — scrolled there, or
    /// never left. A thread that still fits is trivially "at the bottom";
    /// that must not undo a hold.
    private func isAtEndOfLongThread(_ geometry: MessageListGeometry) -> Bool {
        geometry.isAtBottom && geometry.contentHeight > geometry.viewportHeight + 0.5
    }

    /// The latest message's row was laid out at `minY`.
    /// Returns what to do when a card that just followed the exchange
    /// pushed a followed reply's first line off the top (`cardFollowedExchange`).
    @discardableResult
    mutating func latestMessageMoved(minY: CGFloat) -> Action {
        geometry.latestMessageMinY = minY
        guard checksHoldAfterCardMove else { return .none }
        checksHoldAfterCardMove = false
        guard isFollowing, !didHoldCurrentReply, minY <= Self.holdThreshold else { return .none }
        isFollowing = false
        didHoldCurrentReply = true
        isHoldingReply = true
        return own(.showLatestMessageTop)
    }

    /// Whether the "Jump to latest" pill shows. It takes its own strip below
    /// the list rather than floating over the last lines (it covered a line
    /// of a reply, and with the keyboard up a large share of what was
    /// visible). The strip shrinks the list, which only moves the end further
    /// away, so the pill can't flicker: it shows beyond `pillDistance` and
    /// hides within it, measured with the strip in place.
    var showsJumpPill: Bool {
        max(geometry.viewportHeight, geometry.readingAreaHeight) >= Self.pillMinimumViewport
            && geometry.distanceFromBottom > Self.pillDistance
    }
}

/// Whether the lesson's coach card stays in the list while the student
/// types (AUD-08). The card is the list's first row, so it scrolls away with
/// the lesson; while the composer is focused it also leaves when it is still
/// on screen, giving the reading area back (the row collapses to nothing).
/// It never collapses or returns where that would shift the text the student
/// is reading: a row changing height above the visible area moves everything
/// below it.
struct CoachCardPresence: Equatable, Sendable {
    private(set) var isHiddenForTyping = false

    /// Whether any of the card — the list's first row, `topInset` below the
    /// top of the content — is inside the reading area.
    static func isOnScreen(coachHeight: CGFloat, topInset: CGFloat,
                           geometry: MessageListGeometry) -> Bool {
        coachHeight > 0 && geometry.contentMinY + topInset + coachHeight > 0
    }

    /// The composer gained or lost focus. Returns true when the list should
    /// then scroll to the bottom to keep the student at the end.
    mutating func composerFocusChanged(
        focused: Bool,
        coachOnScreen: Bool,
        geometry: MessageListGeometry
    ) -> Bool {
        if focused {
            // Off screen it costs no reading space, and taking it out from
            // above the visible area would move the text being read.
            guard !isHiddenForTyping, coachOnScreen else { return false }
            isHiddenForTyping = true
            return geometry.isAtBottom
        }
        return restoreIfHarmless(geometry)
    }

    /// A new layout arrived while the card is out. It comes back once
    /// putting it back can't move what the student is reading.
    mutating func geometryChanged(composerFocused: Bool, geometry: MessageListGeometry) -> Bool {
        guard !composerFocused else { return false }
        return restoreIfHarmless(geometry)
    }

    private mutating func restoreIfHarmless(_ geometry: MessageListGeometry) -> Bool {
        guard isHiddenForTyping, geometry.isAtTop || geometry.isAtBottom else { return false }
        isHiddenForTyping = false
        return geometry.isAtBottom
    }
}

extension MessageScrollPolicy {
    /// The lesson's part strip moved the list (a click on a part, on the
    /// Mac; on both platforms, the DEBUG jump to Lesson 1.1's interactive),
    /// or a lesson's interactive brought part of itself into view after a
    /// tap (`InteractiveScrollAction`): a move of the student's own, so a
    /// streaming reply is no longer followed (the next delta would pull
    /// them back down). The pill offers the way back.
    mutating func partJumped() {
        isFollowing = false
        didHoldCurrentReply = true
        isHoldingReply = false
    }
}
