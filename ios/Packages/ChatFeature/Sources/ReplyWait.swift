import Foundation
import DesignSystem
import SwiftUI

/// How long the student has waited for the first word of Merc's reply, and
/// what the waiting line says about it. A slow reply used to show the same
/// "Merc is thinking…" until the server's watchdog gave up, so a held-back
/// homework turn looked frozen (retention audit, finding 12). The line moves
/// on twice, then stays; the first word of the reply replaces it. A reply
/// the server holds back until it is all written (its `status: checking`
/// frame, a homework or writing turn) says "Merc is writing…" instead, from
/// that frame to its first word. Nothing here says Merc is checking his
/// work: that is true only while a practice answer is audited
/// (`PracticeView.checkingCopy`).
///
/// `ChatViewModel` owns the stage (`replyWait`): it starts at "Merc is
/// thinking…" with every new reply placeholder (every send and every Retry)
/// and the model moves it on at `startsAfter`. The rows draw the stage they
/// are given, so a row redraws when its stage changes and at no other time
/// (an explicit `TimelineView` in the row never fired its 6 s and 15 s
/// entries: it draws the first entry at once and drops the last). Pure here,
/// so the copy and the timing are unit-tested.
enum ReplyWait: Int, Comparable, CaseIterable, Sendable {
    case thinking
    case stillThinking
    case takingLonger
    /// The server holds the reply back until it is all written: set by
    /// `ChatViewModel` from the stream's `status` frame, never by the clock,
    /// and the clock doesn't move it on. Last in order, so moving to it from
    /// any thinking line is announced.
    case writing

    /// The stages the clock moves the line through, in order.
    static let timed: [ReplyWait] = [.thinking, .stillThinking, .takingLonger]

    /// Seconds without a word before the line says "Still thinking…".
    static let stillThinkingAfter: TimeInterval = 6
    /// Seconds without a word before it says the reply is slow.
    static let takingLongerAfter: TimeInterval = 15

    /// The stage after `elapsed` seconds of waiting. A clock that went
    /// backwards counts as no wait.
    init(elapsed: TimeInterval) {
        if elapsed >= Self.takingLongerAfter {
            self = .takingLonger
        } else if elapsed >= Self.stillThinkingAfter {
            self = .stillThinking
        } else {
            self = .thinking
        }
    }

    /// The stage for a reply waited on since `start`.
    init(since start: Date, now: Date) {
        self.init(elapsed: now.timeIntervalSince(start))
    }

    /// Seconds into the wait when the line moves on to this stage
    /// (`.writing` has none: the server moves it there).
    var startsAfter: TimeInterval {
        switch self {
        case .thinking, .writing: return 0
        case .stillThinking: return Self.stillThinkingAfter
        case .takingLonger: return Self.takingLongerAfter
        }
    }

    /// The visible line.
    var text: String {
        switch self {
        case .thinking: return "Merc is thinking…"
        case .stillThinking: return "Still thinking…"
        case .takingLonger: return "Taking a little longer than usual…"
        case .writing: return "Merc is writing…"
        }
    }

    /// What VoiceOver reads on the line: says who, with no ellipsis.
    var accessibilityLabel: String {
        switch self {
        case .thinking: return "Merc is thinking"
        case .stillThinking: return "Merc is still thinking"
        case .takingLonger: return "Merc is taking a little longer than usual"
        case .writing: return "Merc is writing"
        }
    }

    /// Spoken once when the line moves on to this stage, queued behind
    /// whatever VoiceOver is saying. Nil for the first stage: a reply that
    /// arrives quickly says nothing until it lands.
    var announcement: String? {
        switch self {
        case .thinking: return nil
        case .stillThinking: return "Merc is still thinking."
        case .takingLonger: return "Merc is taking a little longer than usual."
        case .writing: return "Merc is writing."
        }
    }

    /// A line about Merc, about whoever is on the page instead ("Mars is
    /// thinking…").
    static func line(_ text: String, about speaker: CastMember) -> String {
        guard speaker != .merc, text.hasPrefix(CastMember.merc.name) else { return text }
        return speaker.name + text.dropFirst(CastMember.merc.name.count)
    }

    static func < (lhs: ReplyWait, rhs: ReplyWait) -> Bool { lhs.rawValue < rhs.rawValue }

    /// What VoiceOver reads on a whole reply row that is still streaming.
    /// The row's own label replaces the waiting line's, so while no word
    /// has arrived it is the stage's label (focus says what the line shows);
    /// once words arrive it is `replying`, the row's existing label, or the
    /// helper's own name.
    static func streamingRowLabel(for message: ChatMessage, wait: ReplyWait, replying: String,
                                  by speaker: CastMember = .merc) -> String {
        guard message.content.isEmpty else { return speaker == .merc ? replying : "\(speaker.name) is replying" }
        return line(wait.accessibilityLabel, about: speaker)
    }

    /// Whether `message` is a reply still waiting for its first word: the
    /// only row the waiting line is drawn in.
    static func isAwaitingFirstWord(_ message: ChatMessage) -> Bool {
        message.role == .assistant && message.status == .streaming && message.content.isEmpty
    }

    /// The stage a row draws: the model's `pending` stage for the reply it
    /// is about, `.thinking` for every other row — so a row that has its
    /// words, or never waited, never changes with the wait (its equality,
    /// and so its redraws, are untouched).
    static func stage(for message: ChatMessage, pending: PendingReplyWait?) -> ReplyWait {
        guard let pending, pending.messageID == message.id, isAwaitingFirstWord(message) else { return .thinking }
        return pending.stage
    }
}

/// `ChatViewModel.replyWait`: which reply placeholder is waiting, and how
/// far its waiting line has moved on.
struct PendingReplyWait: Equatable, Sendable {
    let messageID: UUID
    let stage: ReplyWait
}

extension View {
    /// Says each move of the waiting line to VoiceOver at low priority,
    /// queued behind whatever it is saying. The text change itself is not
    /// animated, so it reads the same under Reduce Motion.
    func announcesReplyWait(_ stage: ReplyWait, by speaker: CastMember = .merc) -> some View {
        modifier(ReplyWaitAnnouncer(stage: stage, speaker: speaker))
    }
}

private struct ReplyWaitAnnouncer: ViewModifier {
    let stage: ReplyWait
    let speaker: CastMember

    func body(content: Content) -> some View {
        content.onChange(of: stage) { old, new in
            guard new > old, let line = new.announcement else { return }
            var spoken = AttributedString(ReplyWait.line(line, about: speaker))
            spoken.accessibilitySpeechAnnouncementPriority = .low
            AccessibilityNotification.Announcement(spoken).post()
        }
    }
}
