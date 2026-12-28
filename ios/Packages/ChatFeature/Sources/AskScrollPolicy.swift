import DesignSystem
import SwiftUI

/// How the iPhone's Ask chat scrolls (R2 fixes section 6 item 2). Pure, so
/// the rules are unit-tested; `MessageListView` feeds it layout and performs
/// what it returns. Lessons and the Mac keep `MessageScrollPolicy`.
///
/// - A send puts the student's message at the top of the reading area, with
///   room under it (`AnchoredThread`), and Merc's reply writes itself below:
///   nothing follows the stream.
/// - When Merc's question arrives with its first option below the fold, the
///   list moves just far enough to show the question and that option. On
///   white it goes on to the card's last row, as long as nothing the student
///   is on leaves at the top (`MercAsksCard.Part.whole`).
/// - A student who has scrolled away is never moved. A pill then says what
///   arrived, until it is in view.
/// - The help card is the exception: once it comes it stays in view, also
///   while the reply above it grows, until the student scrolls.
struct AskScrollPolicy: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case none
        /// The sent message at the top.
        case showTurn(animated: Bool)
        /// The least scroll that shows a part of the card (its top, when it
        /// is taller than the reading area).
        case reveal(MercAsksCard.Part, fromTop: Bool)
        case scrollToEnd
        /// The least scroll that keeps the end of the thread in view.
        case keepEndInView
        /// The help card (its top, when it is taller than the reading area).
        case showSupport(fromTop: Bool)
    }

    /// What arrived while the student was reading somewhere else.
    enum News: Equatable, Sendable {
        case replied
        case asked

        var label: String { self == .asked ? "Merc asked a question" : "Merc replied" }
        /// The same, of whoever the page shows beside the reply.
        func label(by speaker: CastMember) -> String { ReplyWait.line(label, about: speaker) }
        func hint(by speaker: CastMember = .merc) -> String {
            "Shows \(speaker.name)'s \(self == .asked ? "question" : "reply")"
        }
    }

    /// The end this far below the reading area still counts as there.
    static let nearEnd: CGFloat = 120
    /// How much of a new reply's first line has to show.
    static let firstLine: CGFloat = 40

    /// `contentHeight` counts the room under the thread (`roomBelow`).
    private(set) var geometry = MessageListGeometry()
    private(set) var roomBelow: CGFloat = 0
    /// The student moved the list since the last thing it did itself.
    private(set) var studentMoved = false
    private(set) var isStudentScrolling = false
    /// The sent message is still where the send put it.
    private(set) var restsAtTurn = false
    private(set) var news: News?
    private var wantsEnd = false
    private var wantsLead = false
    /// The student's last move was on the card itself.
    private var isOnCard = false
    /// Help came with this turn, and where its card is.
    private var hasSupport = false
    private var supportFrame: CGRect?
    /// The help card stays in view.
    private(set) var holdsSupport = false

    /// The end of the last row, below the top of the reading area.
    private var threadEnd: CGFloat { geometry.contentMinY + geometry.contentHeight - roomBelow }
    private var isEndInView: Bool { threadEnd <= geometry.viewportHeight + MessageScrollPolicy.bottomTolerance }

    /// The student scrolled somewhere the end isn't.
    var isAway: Bool {
        isStudentScrolling || (studentMoved && threadEnd > geometry.viewportHeight + Self.nearEnd)
    }

    var showsPill: Bool { news != nil && hasRoomForPill }

    private var hasRoomForPill: Bool {
        max(geometry.viewportHeight, geometry.readingAreaHeight) >= MessageScrollPolicy.pillMinimumViewport
    }

    /// All of it, or its top when it is taller than the reading area.
    private static func shows(_ frame: CGRect, in viewport: CGFloat) -> Bool {
        frame.height > viewport ? frame.minY > -20 && frame.minY < viewport / 2
            : frame.minY > -20 && frame.maxY <= viewport + 1
    }

    /// The student sent something (or asked for the reply again).
    mutating func sent() -> Action {
        reset()
        restsAtTurn = true
        return .showTurn(animated: true)
    }

    /// Another thread was opened.
    mutating func loaded() -> Action {
        reset()
        return .scrollToEnd
    }

    /// The student did something on the card (an option, help, Try again,
    /// their own words): it is where they are, however they got there.
    mutating func usedCard() {
        isOnCard = true
        studentMoved = false
        news = nil
    }

    private mutating func reset() {
        studentMoved = false
        isOnCard = false
        restsAtTurn = false
        news = nil
        wantsEnd = false
        wantsLead = false
        hasSupport = false
        supportFrame = nil
        holdsSupport = false
    }

    // MARK: The help card

    /// Help came with this reply, perhaps before its first word.
    mutating func supportArrived() {
        hasSupport = true
        holdsSupport = true
        studentMoved = false
        restsAtTurn = false
        wantsEnd = false
        news = nil
    }

    /// Where the help card is now. True: put it back in view (`supportPlace`).
    mutating func supportMoved(to frame: CGRect) -> Bool {
        supportFrame = frame
        return supportPlace != .none
    }

    /// What brings the held help card back into view.
    var supportPlace: Action {
        guard holdsSupport, !isStudentScrolling, let frame = supportFrame, geometry.viewportHeight > 0 else { return .none }
        if frame.height > geometry.viewportHeight { return abs(frame.minY) > 1 ? .showSupport(fromTop: true) : .none }
        return frame.maxY > geometry.viewportHeight + 1 || frame.minY < -1 ? .showSupport(fromTop: false) : .none
    }

    mutating func studentScrolling(_ scrolling: Bool) {
        isStudentScrolling = scrolling
        guard scrolling else { return }
        studentMoved = true
        restsAtTurn = false
        wantsEnd = false
        wantsLead = false
        holdsSupport = false
    }

    /// A part of the card is new (`CardArrival`), laid out at `frame`.
    /// `whole`: the open card down to its last row, where that is known.
    mutating func cardChanged(_ part: MercAsksCard.Part, frame: CGRect?, whole: CGRect? = nil) -> Action {
        guard let frame else { return .none }
        let isBelow = frame.maxY > geometry.viewportHeight + 1
        if isAway {
            if isBelow, part == .lead { news = .asked }
            return .none
        }
        if let whole, canShow(whole) {
            return whole.maxY > geometry.viewportHeight + 1 ? reveal(.whole, frame: whole) : .none
        }
        return isBelow ? reveal(part, frame: frame) : .none
    }

    /// Whether the card's last row can come into view with the student's own
    /// place still on the page: the question once they are answering it, the
    /// first line of the reply before that.
    private func canShow(_ whole: CGRect) -> Bool {
        let move = whole.maxY + MercAsksCard.markReach - geometry.viewportHeight
        return move <= (isOnCard ? whole.minY : geometry.latestMessageMinY)
    }

    private mutating func reveal(_ part: MercAsksCard.Part, frame: CGRect) -> Action {
        restsAtTurn = false
        return .reveal(part, fromTop: frame.height > geometry.viewportHeight)
    }

    /// Merc finished a reply whose first line is at `top`.
    mutating func replyFinished(top: CGFloat) {
        guard isAway, news == nil else { return }
        // With help under the reply, that is what mustn't be missed.
        if hasSupport, let supportFrame {
            if !Self.shows(supportFrame, in: geometry.viewportHeight) { news = .replied }
        } else if top > geometry.viewportHeight - Self.firstLine {
            news = .replied
        }
    }

    /// What the pill points at is in view now.
    mutating func noteSeen(lead: CGRect?, replyTop: CGFloat) {
        switch news {
        case .asked?:
            if let lead, lead.maxY <= geometry.viewportHeight + 1 || Self.shows(lead, in: geometry.viewportHeight) { news = nil }
        case .replied? where hasSupport:
            if let supportFrame, Self.shows(supportFrame, in: geometry.viewportHeight) { news = nil }
        case .replied?:
            if replyTop <= geometry.viewportHeight - Self.firstLine { news = nil }
        case nil: break
        }
    }

    /// A tap on the pill.
    mutating func pillTapped(lead: CGRect?, whole: CGRect? = nil) -> Action {
        let what = news
        studentMoved = false
        news = nil
        if what == .asked, let whole, whole.height + MercAsksCard.markReach <= geometry.viewportHeight {
            return reveal(.whole, frame: whole)
        }
        if what == .asked, let lead { return reveal(.lead, frame: lead) }
        if hasSupport, let supportFrame {
            holdsSupport = true
            return .showSupport(fromTop: supportFrame.height > geometry.viewportHeight)
        }
        restsAtTurn = true
        return .showTurn(animated: true)
    }

    /// A new layout. True: call `settle` once it is done (heights arrive one
    /// after the other, so what they mean together is known a moment later).
    /// `lead`: the open card's question, if there is one.
    mutating func geometryChanged(_ new: MessageListGeometry, roomBelow room: CGFloat, lead: CGRect? = nil) -> Bool {
        let wasInView = isEndInView && geometry.contentHeight > 0
        let old = geometry
        geometry = new
        roomBelow = room
        guard !isStudentScrolling, old.viewportHeight > 0 else { return false }
        let change = new.viewportHeight - old.viewportHeight
        if change < -0.5 {
            if wasInView { wantsEnd = true }
            if let lead, Self.shows(lead, in: old.viewportHeight) { wantsLead = true }
        }
        return abs(change) > 0.5 || new.overscrollPastEnd > 0.5
    }

    /// After a new layout: the end, or the question being answered, stays in
    /// view when the keyboard comes up, a sent message stays at the top when
    /// it goes, and the list is never left past its end.
    mutating func settle(lead: CGRect? = nil) -> Action {
        defer { (wantsEnd, wantsLead) = (false, false) }
        guard !isStudentScrolling else { return .none }
        if holdsSupport {
            let place = supportPlace
            return place == .none && geometry.overscrollPastEnd > 0.5 ? .scrollToEnd : place
        }
        let belowFold = threadEnd - geometry.viewportHeight
        // Showing the end too would push the question off the top.
        if wantsLead, let lead, lead.maxY > geometry.viewportHeight + 1, !wantsEnd || belowFold > lead.minY {
            return reveal(.lead, frame: lead)
        }
        if wantsEnd, belowFold > 0.5, !wantsLead || belowFold <= lead?.minY ?? .infinity {
            restsAtTurn = false
            return .keepEndInView
        }
        if geometry.overscrollPastEnd > 0.5 {
            guard roomBelow > 0.5 else { return .scrollToEnd }
            restsAtTurn = true
        }
        return restsAtTurn ? .showTurn(animated: false) : .none
    }
}

/// Which part of which card just became new, from two readings of the
/// thread's cards. A card that came with its thread is not news; one that
/// waited behind the commit line is, once the tap shows it (`revealed`).
struct CardArrival: Equatable {
    let messageId: UUID
    let part: MercAsksCard.Part

    init?(from old: [UUID: CoachCardState], to new: [UUID: CoachCardState], revealed: UUID? = nil) {
        if let revealed, old[revealed] == nil, let card = new[revealed], card.status == .open, card.card != nil {
            messageId = revealed
            part = .lead
            return
        }
        for (id, card) in new {
            guard let before = old[id], before != card, let part = Self.part(from: before, to: card) else { continue }
            messageId = id
            self.part = part
            return
        }
        return nil
    }

    private static func part(from old: CoachCardState, to new: CoachCardState) -> MercAsksCard.Part? {
        if new.isClosed { return old.isClosed ? nil : .outcome }
        guard new.status == .open, let card = new.card else { return nil }
        if old.card.map({ $0.turn < card.turn }) ?? true { return .lead }
        if new.help != old.help || (new.heldChoiceId != nil && old.heldChoiceId == nil) { return .outcome }
        return nil
    }
}

// MARK: - Room under the sent message

private struct SentTurn: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { 0 }
}

extension VerticalAlignment {
    /// Where the sent message starts, inside the thread.
    fileprivate static let sentTurn = VerticalAlignment(SentTurn.self)
}

/// Marks the top of the sent message for `AnchoredThread` and for scrolling
/// to it. `inset`: how far down that message the mark goes; a long one shows
/// only its end, so the reply isn't pushed out of view.
struct SentTurnMark: View {
    static let id = "sent-turn"
    let inset: CGFloat

    var body: some View {
        Color.clear
            .frame(height: 0)
            .overlay(alignment: .top) {
                Color.clear.frame(height: 1).id(Self.id).padding(.top, inset)
            }
            .alignmentGuide(.sentTurn) { $0[.top] + inset }
            .accessibilityHidden(true)
    }
}

/// The thread with enough room under it that the sent message can sit at the
/// top of a `viewport` tall reading area. One view inside; 0: no room added.
struct AnchoredThread: Layout {
    let viewport: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let thread = subviews.first else { return .zero }
        let proposal = ProposedViewSize(width: proposal.width, height: nil)
        let dimensions = thread.dimensions(in: proposal)
        var size = CGSize(width: dimensions.width, height: dimensions.height)
        if viewport > 0, let top = dimensions[explicit: .sentTurn] { size.height = max(size.height, top + viewport) }
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// `AnchoredThread` where the list anchors sends; anything else as it is.
struct AnchorsSentTurn: ViewModifier {
    let isOn: Bool
    let viewport: CGFloat

    func body(content: Content) -> some View {
        if isOn { AnchoredThread(viewport: viewport) { content } } else { content }
    }
}
