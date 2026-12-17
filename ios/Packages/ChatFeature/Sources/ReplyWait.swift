import Foundation
import SwiftUI

/// How long the student has waited for the first word of Merc's reply, and
/// what the waiting line says about it. A slow reply used to show the same
/// "Merc is thinking…" until the server's watchdog gave up, so a held-back
/// homework turn looked frozen (retention audit, finding 12). The line moves
/// on twice, then stays; the first word of the reply replaces it.
///
/// Measured from the reply's placeholder (`ChatMessage.createdAt`): a new
/// placeholder is made for every send and every Retry, so each attempt
/// starts again at "Merc is thinking…". Pure, so the copy and the timing are
/// unit-tested; `MessageBubbleView` and the Mac's `NightTypingIndicator`
/// draw it.
enum ReplyWait: Int, Comparable, CaseIterable, Sendable {
    case thinking
    case stillThinking
    case takingLonger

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

    /// When the line changes for a reply waited on since `start`: the
    /// moments still ahead of `now`, in order. Empty once it has moved on
    /// for the last time, so a view redraws twice at most.
    static func changes(since start: Date, after now: Date) -> [Date] {
        [stillThinkingAfter, takingLongerAfter]
            .map { start.addingTimeInterval($0) }
            .filter { $0 > now }
    }

    /// The visible line.
    var text: String {
        switch self {
        case .thinking: return "Merc is thinking…"
        case .stillThinking: return "Still thinking…"
        case .takingLonger: return "Taking a little longer than usual…"
        }
    }

    /// What VoiceOver reads on the line: says who, with no ellipsis.
    var accessibilityLabel: String {
        switch self {
        case .thinking: return "Merc is thinking"
        case .stillThinking: return "Merc is still thinking"
        case .takingLonger: return "Merc is taking a little longer than usual"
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
        }
    }

    static func < (lhs: ReplyWait, rhs: ReplyWait) -> Bool { lhs.rawValue < rhs.rawValue }

    /// What VoiceOver reads on a whole reply row that is still streaming.
    /// The row's own label replaces the waiting line's, so while no word
    /// has arrived it is the stage's label (focus says what the line shows);
    /// once words arrive it is `replying`, the row's existing label.
    static func streamingRowLabel(for message: ChatMessage, now: Date, replying: String) -> String {
        guard message.content.isEmpty else { return replying }
        return ReplyWait(since: message.createdAt, now: now).accessibilityLabel
    }

    /// When a reply row has to redraw so its VoiceOver label keeps up with
    /// the waiting line: the stage's moves while the reply is an empty
    /// placeholder, none for every other message (a timeline that never
    /// ticks).
    static func rowChanges(for message: ChatMessage, after now: Date) -> [Date] {
        guard message.role == .assistant, message.status == .streaming, message.content.isEmpty else { return [] }
        return changes(since: message.createdAt, after: now)
    }
}

/// Draws `content` for the reply's current `ReplyWait` stage and redraws it
/// only when the stage moves on (twice at most, never every second). Each
/// move is announced to VoiceOver at low priority, queued behind whatever it
/// is saying. The text change itself is not animated, so it reads the same
/// under Reduce Motion.
struct ReplyWaitTimeline<Content: View>: View {
    /// When the student started waiting: the reply placeholder's `createdAt`.
    let since: Date
    @ViewBuilder let content: (ReplyWait) -> Content

    var body: some View {
        TimelineView(.explicit(ReplyWait.changes(since: since, after: Date()))) { _ in
            let stage = ReplyWait(since: since, now: Date())
            content(stage)
                .modifier(ReplyWaitAnnouncer(stage: stage))
        }
    }
}

private struct ReplyWaitAnnouncer: ViewModifier {
    let stage: ReplyWait

    func body(content: Content) -> some View {
        content.onChange(of: stage) { old, new in
            guard new > old, let line = new.announcement else { return }
            var spoken = AttributedString(line)
            spoken.accessibilitySpeechAnnouncementPriority = .low
            AccessibilityNotification.Announcement(spoken).post()
        }
    }
}
