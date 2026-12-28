import Foundation
import NetworkingKit
import OSLog

/// "Before I show you: where are you on this?" (`commitFirst`, R2 fixes
/// section 8). The answer is requested as always and keeps arriving behind
/// the line; a tap only shows it. In memory only: a chat opened again shows
/// its answers.
public struct CommitPrompt: Equatable, Sendable {
    public enum Choice: String, CaseIterable, Sendable {
        case haveAnswer = "have_answer"
        case quickGuess = "quick_guess"
        case noIdea = "no_idea"

        public var title: String {
            switch self {
            case .haveAnswer: "I have an answer"
            case .quickGuess: "Quick guess"
            case .noIdea: "No idea yet"
            }
        }
    }

    public static let line = "Before I show you: where are you on this?"

    /// The reply behind the line.
    public let messageId: UUID

    /// Whether a new question gets the line. `mercAnswered`: Merc has
    /// already answered something in this chat.
    ///
    /// A photo is never held up: the student's work may be in it, and only
    /// the words can be read here. Nor is a message that may be about being
    /// hurt, or any statement about the student: help belongs on screen the
    /// moment it arrives, with no quiz line before it. So the line needs a
    /// message that reads as a problem or a question.
    static func isDue(for text: String, hasPhoto: Bool, mercAnswered: Bool) -> Bool {
        guard !hasPhoto, !SupportWords.mayNeedSupport(text), ProblemText.looksLikeOne(text) else { return false }
        return AttemptDetector.decide(text, hasPhoto: false, inThread: mercAnswered) == .ask
    }

    /// A reply that never waits for a tap, whatever the message looked like.
    static func mustShow(_ reply: String) -> Bool {
        LessonCrisisGuard.applies(to: reply) || SupportWords.offersHelp(reply)
    }
}

/// When things happened around one commit line, in monotonic milliseconds
/// since the send: the proof that the answer was asked for before the tap.
/// Names and times only, never what was asked.
struct CommitTimeline: Equatable, Sendable {
    enum Mark: String, Sendable {
        case shown, requestStarted = "request_started", firstText = "first_text", answerDone = "answer_done"
        case tapped, abandoned, shownByServer = "shown_at_once"
    }

    let messageId: UUID
    let sentAt: ContinuousClock.Instant
    private(set) var marks: [(mark: Mark, ms: Int)] = []

    init(messageId: UUID, sentAt: ContinuousClock.Instant) {
        self.messageId = messageId
        self.sentAt = sentAt
    }

    /// Milliseconds after the send, once it happened.
    func ms(_ mark: Mark) -> Int? { marks.first { $0.mark == mark }?.ms }

    /// The first time counts. Returns the log line for it.
    mutating func add(_ mark: Mark, at now: ContinuousClock.Instant, choice: CommitPrompt.Choice? = nil) -> String? {
        guard ms(mark) == nil else { return nil }
        let elapsed = sentAt.duration(to: now).components
        let ms = Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)
        marks.append((mark, ms))
        return "commit \(mark.rawValue) +\(ms)ms" + (choice.map { " choice=\($0.rawValue)" } ?? "")
    }

    static func == (a: Self, b: Self) -> Bool {
        a.messageId == b.messageId && a.sentAt == b.sentAt && a.marks.map(\.ms) == b.marks.map(\.ms)
            && a.marks.map(\.mark) == b.marks.map(\.mark)
    }
}

extension ChatViewModel {
    private static let commitLog = Logger(subsystem: "com.mayoailiteracy.mercurius", category: "commitFirst")

    /// Turn the line on for this model (the host, from `R2Flags`). Off until
    /// then, so previews and older hosts keep today's chat.
    public func configureCommitFirst(isOn: Bool) { commitFirstOn = isOn }

    /// How the line ended without a tap.
    enum CommitEnd {
        /// A new message, another chat, or Stop.
        case abandoned
        /// Help, a reply Merc has no question on, or an error: on screen at once.
        case shownAtOnce
    }

    /// The thread as the student sees it: a reply behind the line has no
    /// words, card or outcome yet.
    public var displayedMessages: [ChatMessage] {
        guard let id = commitPrompt?.messageId, let index = messages.firstIndex(where: { $0.id == id }) else {
            return messages
        }
        var shown = messages
        shown[index].content = ""
        shown[index].coach = nil
        shown[index].status = .streaming
        return shown
    }

    /// The phase that goes with `displayedMessages`.
    public var displayedPhase: Phase { commitPrompt == nil ? phase : .sending }

    /// Called as the question goes out, before its request starts.
    func beginCommit(for replyId: UUID, text: String, hasPhoto: Bool, mercAnswered: Bool, credit: TurnCredit) {
        revealedByCommit = nil
        commitTimeline = nil
        commitCredit = credit
        guard commitFirstOn, coachEnabled, answersFirst,
              CommitPrompt.isDue(for: text, hasPhoto: hasPhoto, mercAnswered: mercAnswered) else { return }
        commitPrompt = CommitPrompt(messageId: replyId)
        commitTimeline = CommitTimeline(messageId: replyId, sentAt: timerNow())
        markCommit(.shown, for: replyId)
        recordCommit(.commitShown, for: replyId)
    }

    /// Any of the three buttons: show what has arrived; the rest keeps coming.
    public func commit(_ choice: CommitPrompt.Choice) {
        guard let prompt = commitPrompt else { return }
        markCommit(.tapped, for: prompt.messageId, choice: choice)
        recordCommit(.commitTapped, for: prompt.messageId, ["commit": choice.rawValue])
        revealedByCommit = prompt.messageId
        commitPrompt = nil
    }

    /// The line goes and the reply shows. `replyId`: only if it is the one
    /// behind the line.
    func endCommit(_ end: CommitEnd, for replyId: UUID? = nil) {
        guard let prompt = commitPrompt, replyId == nil || replyId == prompt.messageId else { return }
        switch end {
        case .abandoned:
            markCommit(.abandoned, for: prompt.messageId)
            recordCommit(.commitAbandoned, for: prompt.messageId)
        case .shownAtOnce:
            markCommit(.shownByServer, for: prompt.messageId)
        }
        commitPrompt = nil
    }

    /// By the turn's own rule (`TurnCredit`): a safety turn records nothing,
    /// nor does one whose reply never came. The log line is written anyway.
    private func recordCommit(_ event: CoachTelemetryEvent, for replyId: UUID, _ fields: [String: String] = [:]) {
        commitCredit?.add { [telemetry] in telemetry?.record(event, once: replyId.uuidString, fields) }
    }

    func markCommit(_ mark: CommitTimeline.Mark, for replyId: UUID, choice: CommitPrompt.Choice? = nil) {
        guard commitTimeline?.messageId == replyId,
              let line = commitTimeline?.add(mark, at: timerNow(), choice: choice) else { return }
        Self.commitLog.info("\(line, privacy: .public)")
    }
}
