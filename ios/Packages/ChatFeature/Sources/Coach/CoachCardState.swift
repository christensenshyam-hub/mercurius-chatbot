import Foundation
import NetworkingKit

/// One answer's "Merc asks" card and where its coaching sequence stands
/// (Spec R2 §5.3–§5.5, docs/spec-r2/DESIGN.md §5). Pure value type: every
/// transition is a method here and unit-tested (`CoachCardStateTests`); the
/// view model only decides WHEN to call them.
///
/// The card belongs to the answer above it. A conversation has at most one
/// active sequence (`ChatViewModel.activeCoachMessageId`); every other card
/// is readable but inert until the student explicitly reactivates it.
public struct CoachCardState: Equatable, Sendable, Codable {
    public enum Status: String, Equatable, Sendable, Codable {
        /// The answer is done; its card is on its way. Nothing blocks.
        case pending
        /// Live: a tap or a typed reply answers it.
        case open
        /// The student's reply is on its way. A second tap is ignored.
        case awaitingReply
        /// The exchange closed with a short synthesis.
        case finished
        /// The exchange closed with a worked explanation.
        case explained
        /// The student asked something new while it was live.
        case released
        /// The student tapped "Move on".
        case dismissed
        /// It arrived after the student had already moved on: shown
        /// collapsed, live again only through an explicit tap.
        case inactive
        /// A card was expected but is missing or malformed.
        case unavailable
    }

    /// A reply the student sent (or is sending) on the current turn. Its id
    /// is reused when the same reply is retried, so the server can dedupe it.
    public struct Submission: Equatable, Sendable, Codable {
        public let id: String
        public let turn: Int
        public let choiceId: String?
        public let text: String?
    }

    /// What the student chose on one of the card's questions. "I'm not sure"
    /// is `.unsure`, never a wrong answer.
    public struct Pick: Equatable, Sendable, Codable {
        /// 1, or 2 for the smaller question.
        public let step: Int
        public let choiceId: String
        /// Nil when the server didn't say (one from before R2 fixes pass 2).
        public let result: CoachPick.Result?
    }

    /// Help the student asked for inside the card, for the question on it.
    public struct Help: Equatable, Sendable, Codable {
        public let kind: CoachHelpKind
        public let text: String
        public let checked: Bool
    }

    public private(set) var status: Status
    /// Nil while pending or unavailable.
    public private(set) var card: CoachCardPayload?
    /// The server-signed state sent back with a reply.
    public private(set) var token: String?
    /// Replies the server accepted on this card.
    public private(set) var replies: Int
    public private(set) var submission: Submission?
    public private(set) var skill: CoachSkill?
    public private(set) var bankEligible: Bool
    /// The skill a finished exchange offers to practice (Pass 2).
    public private(set) var practiceOffer: CoachSkill?
    public private(set) var unavailableReason: String?
    /// With `unavailable`: what "Retry question" sends back.
    public private(set) var retryToken: String?
    /// Merc's answer above was wrong and the student showed it (spec §5.4):
    /// the card is closed, its skill is dropped (nothing derived from that
    /// answer is offered or saved), and nothing counts against the student.
    /// Optional so cards saved before Pass 2 decode unchanged.
    public private(set) var invalidated: Bool?

    public var isInvalidated: Bool { invalidated == true }

    // R2 fixes pass 2. All optional, so cards saved before decode unchanged.

    /// Which of the card's two questions this is, once the server says 2.
    public private(set) var step: Int?
    /// One entry for each question the student chose on.
    public private(set) var picks: [Pick]?
    /// What Merc said about the last choice (one line, asks nothing).
    public private(set) var feedback: String?
    /// How the card ended: who, the right option, and why.
    public private(set) var resolution: CoachResolution?
    public private(set) var help: Help?
    /// The first question, once the smaller one took its place.
    public private(set) var firstPrompt: String?
    /// The option the student chose on it, in its own words: the smaller
    /// question brings other options, and Merc's line is about this one.
    public private(set) var firstPick: String?
    /// The sent choice may have reached the server, but where it left the
    /// card never came back. The server takes only that choice again, so
    /// nothing else on the card can be picked.
    private(set) var held: Bool?
    /// The server doesn't take answers or help on this card any more.
    private(set) var refused: Bool?
    /// What the server said about that, when nothing else on screen does.
    private(set) var notice: String?

    /// The card's last question: nothing opens after it.
    static let lastStep = 2
    /// A server from before R2 fixes pass 2 sends no `step`: the turn says it.
    var currentStep: Int { step ?? min((card?.turn ?? 0) + 1, Self.lastStep) }

    init(status: Status, card: CoachCardPayload? = nil, token: String? = nil, replies: Int = 0,
         submission: Submission? = nil, skill: CoachSkill? = nil, bankEligible: Bool = false,
         practiceOffer: CoachSkill? = nil, unavailableReason: String? = nil, retryToken: String? = nil) {
        self.status = status
        self.card = card
        self.token = token
        self.replies = replies
        self.submission = submission
        self.skill = skill
        self.bankEligible = bankEligible
        self.practiceOffer = practiceOffer
        self.unavailableReason = unavailableReason
        self.retryToken = retryToken
    }

    /// The answer is done and a card is expected.
    public static let pending = CoachCardState(status: .pending)

    // MARK: - Reading

    /// Pending, open or awaiting a reply: the card still has something
    /// going on, so the thread's own follow-up chips stay out of its way.
    public var isLive: Bool {
        status == .pending || status == .open || status == .awaitingReply
    }

    /// Shown collapsed, one tap from live again.
    public var isSetAside: Bool {
        (status == .released || status == .dismissed || status == .inactive) && card != nil && token != nil
    }

    /// The exchange is over (finished or explained).
    public var isClosed: Bool { status == .finished || status == .explained }

    /// The skill a fresh practice item would be on, when this card offers
    /// one: "Practice this" on a live card (its own skill), "Try one on your
    /// own" on a closed one (only when the server offered it, spec §5.4).
    /// Set-aside, pending and unavailable cards offer nothing.
    public var practiceSkill: CoachSkill? {
        switch status {
        case .open, .awaitingReply: return skill
        case .finished, .explained: return practiceOffer
        default: return nil
        }
    }

    /// The card as something else asked beside it names it (help, `openCard`).
    /// A folded card can still be answered, so it has one too. A held choice
    /// has used the token.
    func openPayload(serverMessageId: String?) -> OpenCardPayload? {
        guard status == .open || isSetAside, held != true,
              let card, let token, let serverMessageId else { return nil }
        return OpenCardPayload(messageId: serverMessageId, cardId: card.cardId, turn: card.turn, token: token)
    }

    /// The choice the student picked on the current turn, while its reply
    /// is on its way.
    public var pendingChoiceId: String? {
        status == .awaitingReply ? submission?.choiceId : nil
    }

    /// The choice that went out and has to go out again ("Try again").
    public var heldChoiceId: String? {
        guard status == .open, held == true, submission?.turn == card?.turn else { return nil }
        return submission?.choiceId
    }

    /// A tap on the first question is on its way: a smaller question may follow.
    var mayAskAgain: Bool { pendingChoiceId != nil && currentStep < Self.lastStep }

    // MARK: - Transitions

    /// The `coach` frame arrived. `isCurrent`: its request is still the
    /// newest and nothing released the card meanwhile. Returns the new state,
    /// or nil when there is no card to keep (`status: none`, or a
    /// duplicate-free nothing).
    public func receiving(_ event: CoachEvent, isCurrent: Bool) -> CoachCardState? {
        switch event.status {
        case .none:
            // No card is part of the answer, not a failure.
            return status == .pending || status == .released ? nil : self
        case .unavailable(let reason):
            guard status == .pending || status == .released else { return self }
            return CoachCardState(status: .unavailable, unavailableReason: reason, retryToken: event.retryToken)
        case .open(let payload):
            // A repeated frame for a card already here changes nothing.
            if let card, card.cardId == payload.cardId { return self }
            guard status == .pending || status == .released || status == .unavailable else { return self }
            let live = isCurrent && status != .released
            return CoachCardState(status: live ? .open : .inactive, card: payload, token: event.token,
                                  skill: event.skill, bankEligible: event.bankEligible)
        }
    }

    /// Start a reply. Nil (nothing to send) unless the card is open and
    /// signed — so a second tap while one is on its way is a no-op.
    /// `serverMessageId` is the answer's id from the server.
    public mutating func beginReply(serverMessageId: String, choiceId: String?, text: String?,
                                    submissionId: String) -> CoachReplyPayload? {
        guard status == .open, let card, let token,
              (choiceId == nil) != (text == nil) else { return nil }
        if let heldChoiceId, heldChoiceId != choiceId { return nil }
        if let choiceId, choiceId != CoachChoice.unsureId,
           !card.choices.contains(where: { $0.id == choiceId }) { return nil }
        // The server's cap counts UTF-16 code units (zod `.max()`).
        let trimmed = text.map { $0.trimmingCharacters(in: .whitespacesAndNewlines)
            .cappedUTF16(CoachReplyPayload.textLimit) }
        if let trimmed, trimmed.isEmpty { return nil }
        // The same reply retried on the same turn keeps its id.
        let id: String
        if let previous = submission, previous.turn == card.turn,
           previous.choiceId == choiceId, previous.text == trimmed {
            id = previous.id
        } else {
            id = submissionId
            held = nil
        }
        submission = Submission(id: id, turn: card.turn, choiceId: choiceId, text: trimmed)
        status = .awaitingReply
        return CoachReplyPayload(messageId: serverMessageId, cardId: card.cardId, turn: card.turn,
                                 submissionId: id, token: token, choiceId: choiceId, text: trimmed)
    }

    /// The server didn't take the reply (a refusal, no connection): the card
    /// is open again, keeping the submission so a retry reuses its id.
    public mutating func replyFailed() {
        guard status == .awaitingReply else { return }
        status = .open
    }

    /// The reply went out, and the stream ended before `coach_state`: the
    /// server may have taken it.
    public mutating func replyCutOff() {
        guard status == .awaitingReply else { return }
        hold()
        status = .open
    }

    /// Only a tapped choice: words can be written again.
    private mutating func hold() {
        if submission?.choiceId != nil { held = true }
    }

    /// The reply is going out again (Retry).
    public mutating func replyResent() {
        guard status == .open, submission != nil else { return }
        status = .awaitingReply
    }

    /// The server moved this card (`coach_state`). Stale or foreign states
    /// change nothing; the same turn never applies twice. A card that is set
    /// aside still takes the new turn and token (it stays set aside):
    /// otherwise reactivating it would send a turn the server already took
    /// (final review composer F3). A later answer can close it too.
    /// `reply`: Merc's words for the tap this state answers; the card keeps
    /// what `resolution` doesn't already say.
    public mutating func apply(_ event: CoachStateEvent, reply: String? = nil) {
        guard let card, card.cardId == event.cardId,
              status == .awaitingReply || status == .open || isSetAside else { return }
        let next: Status = isSetAside ? status : .open
        switch event.status {
        case .open:
            guard event.turn > card.turn else { return }
            guard currentStep < Self.lastStep, event.turn < Self.lastStep else {
                // Two questions, never three, whatever a server sends.
                notePick(event)
                status = .finished
                break
            }
            notePick(event)
            feedback = event.pick == nil ? nil : Self.said(reply, besides: nil)
            help = nil
            if event.prompt != nil { firstPrompt = card.prompt }
            firstPick = picks?.first { $0.step == currentStep }.flatMap { pick in
                pick.choiceId == CoachChoice.unsureId ? MercAsksCard.unsureLabel
                    : card.choices.first { $0.id == pick.choiceId }?.label
            }
            step = event.step
            // A new prompt brings its own choices (or none: typed). No new
            // prompt: the same question stays, answered in words now — the
            // follow-up reply above the card says what Merc wants next.
            // Spec §5.4: "continue" is one smaller question on the SAME card
            // (a clue, fewer choices) — never a second card.
            let choices = event.prompt == nil ? [] : (event.choices ?? [])
            let kind: CoachCardKind = choices.isEmpty
                ? .shortText
                : (event.kind == .twoInterpretations && choices.count == 2 ? .twoInterpretations : .singleChoice)
            self.card = CoachCardPayload(cardId: card.cardId, turn: event.turn, kind: kind,
                                         prompt: event.prompt ?? card.prompt, choices: choices,
                                         itemType: event.prompt == nil ? card.itemType : event.itemType)
            status = next
        case .finished, .explained:
            guard event.turn >= card.turn else { return }
            status = event.status == .finished ? .finished : .explained
            practiceOffer = event.practiceOffer
            notePick(event)
            resolution = event.resolution
            feedback = event.pick == nil ? nil : Self.said(reply, besides: event.resolution)
            if event.invalidated {
                invalidated = true
                practiceOffer = nil
                resolution = nil
                feedback = nil
                help = nil
                skill = nil
                bankEligible = false
            }
        }
        if let token = event.token { self.token = token }
        // Merc's own help is not a reply of the student's.
        if event.resolution?.by != .merc { replies += 1 }
        submission = nil
        held = nil
    }

    /// The help the student asked for on turn `turn` came. The question stays
    /// with a new token, or the card is over because the help answered it.
    public mutating func applyHelp(_ reply: CoachHelpReply, kind: CoachHelpKind, turn: Int) {
        guard let card, card.cardId == reply.state.cardId, card.turn == turn,
              status == .open || status == .awaitingReply || status == .released else { return }
        let help = Help(kind: kind, text: reply.text, checked: reply.checked)
        if reply.state.status == .open {
            // A tap already on its way took the old token with it.
            guard status != .awaitingReply, reply.state.turn == card.turn else { return }
            if let token = reply.state.token { self.token = token }
        } else {
            apply(reply.state)
        }
        self.help = help
    }

    /// Keep what the student chose, as the server read it. An older server
    /// says nothing about it; "I'm not sure" is still not a wrong answer.
    private mutating func notePick(_ event: CoachStateEvent) {
        let choiceId = event.pick?.choiceId ?? submission?.choiceId
        guard event.resolution?.by != .merc, let choiceId else { return }
        let result = choiceId == CoachChoice.unsureId ? .unsure : event.pick?.result
        picks = (picks ?? []).filter { $0.step != currentStep }
            + [Pick(step: currentStep, choiceId: choiceId, result: result)]
    }

    /// The lines of `reply` that aren't one of `resolution`'s reasons.
    private static func said(_ reply: String?, besides resolution: CoachResolution?) -> String? {
        let known = Set([resolution?.answer.why, resolution?.first?.why].compactMap { $0 })
        let lines = CoachCardFace.paragraphs(reply ?? "").filter { !known.contains($0) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n\n")
    }

    /// The reply's turn ended without the server moving the card (an older
    /// server, or a malformed outcome): the exchange is over, quietly.
    public mutating func replyEnded() {
        guard status == .awaitingReply else { return }
        status = .finished
        submission = nil
        held = nil
    }

    /// The server refused a reply, or help, without changing the exchange
    /// (stale, closed, too old): close the card rather than offer what can't
    /// land. It reads "Closed": nobody answered it. `notice`: why, when no
    /// bubble says so.
    public mutating func replyRejected(notice: String? = nil) {
        guard status == .awaitingReply || status == .open else { return }
        status = .finished
        submission = nil
        held = nil
        refused = true
        self.notice = notice
    }

    /// The student said in this reply that they are under 13, or in danger:
    /// what they wrote goes, and the exchange is over.
    public mutating func forgetReply() {
        guard submission != nil else { return }
        submission = nil
        status = .finished
    }

    /// The student asked a new question: the card stays readable, inert.
    /// A reply still on its way is released too (it can't be left looking
    /// "Sent" forever).
    public mutating func release() {
        switch status {
        case .awaitingReply:
            hold()
            status = .released
        case .pending, .open: status = .released
        default: break
        }
    }

    /// "Move on".
    public mutating func dismiss() {
        guard status == .open else { return }
        status = .dismissed
    }

    /// An explicit tap on a set-aside card makes it live again.
    public mutating func reactivate() {
        guard isSetAside else { return }
        status = .open
        if held != true { submission = nil }
    }

    /// The pending card's stream ended without its `coach` frame.
    public func endingWithoutCard(reason: String) -> CoachCardState? {
        switch status {
        case .pending: return CoachCardState(status: .unavailable, unavailableReason: reason)
        case .released: return nil
        default: return self
        }
    }

    /// The `complete` frame arrived: a card still pending will never come
    /// (an older server that sent `answer_done` but no `coach`).
    public func completing() -> CoachCardState? {
        switch status {
        case .pending: return nil
        case .released where card == nil: return nil
        default: return self
        }
    }

    /// How a saved card comes back after a relaunch: without rerunning
    /// anything. A reply that never landed is open again, on the choice that
    /// went out; a card that never came (or failed) leaves nothing.
    public func restored() -> CoachCardState? {
        switch status {
        case .pending, .unavailable: return nil
        case .awaitingReply:
            var copy = self
            copy.replyCutOff()
            return copy
        case .released where card == nil: return nil
        default: return self
        }
    }
}

/// Which card a student turn answered (`MessageMeta.coachReply`). Marks the
/// turn as a card reply: it never counts toward achievements, streak badges,
/// the Deep Diver count or the Quiz-me chip.
public struct CoachReplyRef: Equatable, Sendable, Codable {
    public let cardId: String
    public let turn: Int
    public let choiceId: String?

    public init(cardId: String, turn: Int, choiceId: String?) {
        self.cardId = cardId
        self.turn = turn
        self.choiceId = choiceId
    }
}

/// What a message stores besides its text (`StoredMessage.meta`), as
/// versioned JSON. A version this build doesn't know reads as no meta, so a
/// newer build's data never breaks an older one.
struct MessageMeta: Equatable, Codable {
    static let version = 1

    var v: Int = MessageMeta.version
    var serverMessageId: String?
    var coach: CoachCardState?
    var coachReply: CoachReplyRef?
    /// The help card goes under this reply (`ChatMessage.needsSupport`).
    var support: Bool?
    /// Who said it (`CastMember`), when it wasn't Merc. A name this build
    /// doesn't know reads as Merc.
    var helper: String?

    var isEmpty: Bool { serverMessageId == nil && coach == nil && coachReply == nil && support == nil && helper == nil }

    static func decode(_ data: Data?) -> MessageMeta? {
        guard let data, let meta = try? JSONDecoder().decode(MessageMeta.self, from: data),
              meta.v == version else { return nil }
        return meta
    }

    func encoded() -> Data? {
        isEmpty ? nil : try? JSONEncoder().encode(self)
    }
}

/// Whether a short composer message reads as an answer to the open card
/// rather than a new question (Spec R2 §5.5). Deliberately conservative: it
/// only ever puts the "Replying to Merc's question" label up, which the
/// student can flip with one tap, and the server never marks an unclear
/// reply wrong.
enum CoachReplyClassifier {
    static let maxLength = 40

    private static let questionStarts: [String] = [
        "what", "how", "why", "when", "where", "who", "which", "solve", "find", "calculate",
        "compute", "explain", "define", "can ", "could", "would", "should", "is ", "are ",
        "does", "do ", "help", "differentiate", "integrate", "simplify", "evaluate", "write",
        "tell", "show", "give", "factor", "graph", "convert", "new question", "next",
    ]

    static func looksLikeReply(_ draft: String) -> Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= maxLength, !text.contains("\n"),
              !text.hasSuffix("?"), !text.contains("=") else { return false }
        let lower = text.lowercased()
        // "Just show me the steps", "let me figure it out", "thanks": the
        // server routes these itself (direct help, guided, no card), so they
        // go as a new turn, never as the card's answer (spec §5.6).
        guard !CoachIntent.isTurnOfItsOwn(text) else { return false }
        return !questionStarts.contains { lower.hasPrefix($0) }
    }
}

/// Where each "Merc asks" card is drawn (Spec R2 Pass 2). A card belongs to
/// its source answer and is drawn right under it — until the student has
/// replied to it: then it follows the exchange and is drawn under Merc's
/// newest finished follow-up, so the next (smaller) question, the closing
/// note and "Try one on your own" read in order after what Merc just said.
/// The card's state and identity never move: only where it is drawn.
enum CoachCardPlacement {
    /// Host message id → the message that owns the card drawn under it.
    static func hosts(in messages: [ChatMessage]) -> [UUID: UUID] {
        var owner: [String: UUID] = [:]      // cardId → owning answer
        var host: [UUID: UUID] = [:]         // owning answer → host
        for (index, message) in messages.enumerated() {
            // Every answer with coach state draws it under itself, including
            // a card still loading (`.pending`) or one that didn't come
            // (`.unavailable`, "Retry question"): neither has a card payload.
            // Only a card with an id can follow the exchange.
            if message.role == .assistant, let coach = message.coach {
                host[message.id] = message.id
                if let cardId = coach.card?.cardId { owner[cardId] = message.id }
            }
            guard message.role == .user, let ref = message.coachReply, let cardOwner = owner[ref.cardId],
                  index + 1 < messages.count else { continue }
            let followUp = messages[index + 1]
            // Only a finished follow-up takes the card: it never rides a
            // reply that is still streaming or that failed.
            guard followUp.role == .assistant, followUp.status == .idle,
                  !followUp.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  followUp.coach == nil else { continue }
            host[cardOwner] = followUp.id
        }
        var drawn: [UUID: UUID] = [:]
        for (cardOwner, hostId) in host { drawn[hostId] = cardOwner }
        return drawn
    }
}

/// The choice turns a "Merc asks" card already shows: the option is marked on
/// the card and Merc's words are in it, so neither the student's bubble nor
/// the follow-up is drawn. They come back when the card folds, when the reply
/// fails, and whenever the reply says something the card doesn't.
enum CoachCardCover {
    /// `shows`: the card under this answer is drawn with Merc's words.
    static func hidden(in messages: [ChatMessage], shows: (ChatMessage) -> Bool) -> Set<UUID> {
        var owners: [String: CoachCardState] = [:]
        var hidden: Set<UUID> = []
        for (index, message) in messages.enumerated() {
            if let card = message.coach, let cardId = card.card?.cardId, shows(message) { owners[cardId] = card }
            guard message.role == .user, let ref = message.coachReply, ref.choiceId != nil,
                  let card = owners[ref.cardId], index + 1 < messages.count else { continue }
            let reply = messages[index + 1]
            guard reply.role == .assistant, !reply.needsSupport, covers(card, ref: ref, reply: reply) else { continue }
            hidden.formUnion([message.id, reply.id])
        }
        return hidden
    }

    private static func covers(_ card: CoachCardState, ref: CoachReplyRef, reply: ChatMessage) -> Bool {
        switch reply.status {
        case .streaming: return card.pendingChoiceId != nil && card.card?.turn == ref.turn
        case .failed, .interrupted: return false
        case .idle:
            // The first question's line, once the second one is over: the
            // card says what the first answer was, and why.
            if card.isClosed, card.resolution?.first != nil, ref.turn + 1 < CoachCardState.lastStep { return true }
            return card.pendingChoiceId != nil && card.card?.turn == ref.turn || CoachCardFace(card).says(reply.content)
        }
    }
}

/// The card drawn under the latest message because it followed the
/// exchange there (`CoachCardPlacement`), if any. The list watches it: the
/// card arriving under the same latest message — Merc's follow-up just
/// finished — took it from above the follow-up, which moved every line of
/// that follow-up up by the card's height (`MessageScrollPolicy.cardFollowedExchange`).
/// A card arriving under its own answer is not a move (it scrolls nothing),
/// and neither is a new latest message (a send, or a thread loaded in place).
struct LatestCardHost: Equatable, Sendable {
    let latestId: UUID?
    let followedOwner: UUID?

    init(messages: [ChatMessage]) {
        latestId = messages.last?.id
        if let latestId, let owner = CoachCardPlacement.hosts(in: messages)[latestId], owner != latestId {
            followedOwner = owner
        } else {
            followedOwner = nil
        }
    }

    func cardMovedIn(from old: LatestCardHost) -> Bool {
        latestId != nil && latestId == old.latestId
            && followedOwner != nil && followedOwner != old.followedOwner
    }
}
