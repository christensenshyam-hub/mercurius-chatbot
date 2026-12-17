import Foundation
import SwiftUI

/// Retry while the server has said when it can work again
/// (`ChatViewModel.retryAvailableAt`, the per-minute limit): disabled, with
/// the seconds left on it, then plain "Retry" again. A Retry tapped sooner
/// was refused again at once (retention audit, finding 18). Pure, so the copy
/// is unit-tested.
enum RetryCountdown {
    /// Whole seconds until Retry can go, rounded up; nil when it can go now.
    static func secondsLeft(until: Date?, now: Date) -> Int? {
        guard let until else { return nil }
        let left = until.timeIntervalSince(now)
        guard left > 0 else { return nil }
        return Int(left.rounded(.up))
    }

    /// The button's title: "Retry", or "Retry in 42s" while it waits.
    static func title(secondsLeft: Int?) -> String {
        guard let secondsLeft else { return "Retry" }
        return "Retry in \(secondsLeft)s"
    }

    /// What VoiceOver adds after the button's label while it waits.
    static func accessibilityValue(secondsLeft: Int?) -> String {
        guard let secondsLeft else { return "" }
        return secondsLeft == 1 ? "Available in 1 second" : "Available in \(secondsLeft) seconds"
    }

    /// When the countdown's number changes: the whole seconds before
    /// `until` that are still ahead of `now`, then `until` itself (Retry is
    /// back). Empty with no wait, so the timeline never ticks.
    static func ticks(until: Date?, after now: Date) -> [Date] {
        guard let until, let left = secondsLeft(until: until, now: now) else { return [] }
        return (0..<left).reversed()
            .map { until.addingTimeInterval(-TimeInterval($0)) }
            .filter { $0 > now }
    }

    /// Spoken once when the wait ends, so a VoiceOver student need not
    /// keep checking the dimmed button.
    static let readyAnnouncement = "You can retry now."
}

/// Draws `content` with the seconds left before `until` (nil once it has
/// passed), ticking once a second only while there is a wait.
///
/// Always the same `TimelineView`, wait or no wait, so the Retry button
/// inside keeps its identity when the hold starts and ends: VoiceOver and
/// keyboard focus stay on it. When the wait ends it says so, queued behind
/// whatever VoiceOver is saying.
struct RetryCountdownTimeline<Content: View>: View {
    let until: Date?
    @ViewBuilder let content: (Int?) -> Content

    var body: some View {
        TimelineView(.explicit(RetryCountdown.ticks(until: until, after: Date()))) { context in
            // An explicit schedule's date is the tick itself, so a tick
            // drawn a hair early still reads as that second.
            let secondsLeft = RetryCountdown.secondsLeft(until: until, now: max(context.date, Date()))
            content(secondsLeft)
                .onChange(of: secondsLeft == nil) { wasReady, isReady in
                    guard isReady, !wasReady else { return }
                    var spoken = AttributedString(RetryCountdown.readyAnnouncement)
                    spoken.accessibilitySpeechAnnouncementPriority = .low
                    AccessibilityNotification.Announcement(spoken).post()
                }
        }
    }
}
