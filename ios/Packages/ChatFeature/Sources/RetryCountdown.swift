import Foundation
import SwiftUI

/// Retry while the server has said when it can work again
/// (`ChatViewModel.retryAvailableAt`, the per-minute limit): disabled, with
/// the seconds left on it, then plain "Retry" again. A Retry tapped sooner
/// was refused again at once (retention audit, finding 18). The model counts
/// the seconds down (`ChatViewModel.retrySecondsLeft`) and the footer draws
/// them, so the number moves even inside a list that skips unchanged rows.
/// Pure, so the copy is unit-tested.
enum RetryCountdown {
    /// Whole seconds until Retry can go, rounded up; nil when it can go now.
    static func secondsLeft(until: Date?, now: Date) -> Int? {
        guard let until else { return nil }
        let left = until.timeIntervalSince(now)
        guard left > 0 else { return nil }
        return Int(left.rounded(.up))
    }

    /// The countdown for a hold of `wait` seconds: the number Retry shows
    /// at once (rounded up), then each change — `after` seconds into the
    /// hold, the number from then on, ending with nil (Retry is back) at
    /// `wait`. Empty, and nothing to show, with no wait.
    static func steps(wait: TimeInterval) -> (initial: Int?, changes: [(after: TimeInterval, secondsLeft: Int?)]) {
        guard wait > 0 else { return (nil, []) }
        let initial = Int(wait.rounded(.up))
        let changes = (0..<initial).reversed().map { left in
            (after: wait - TimeInterval(left), secondsLeft: left > 0 ? Optional(left) : nil)
        }
        return (initial, changes)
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

    /// Spoken once when the wait ends, so a VoiceOver student need not
    /// keep checking the dimmed button.
    static let readyAnnouncement = "You can retry now."
}

extension View {
    /// Says "You can retry now." once when a held Retry (`secondsLeft`
    /// counting down, `ChatViewModel.retrySecondsLeft`) comes back, queued
    /// behind whatever VoiceOver is saying, so a VoiceOver student need not
    /// keep checking the dimmed button. Put it on the button itself: the
    /// same view, wait or no wait, so VoiceOver and keyboard focus stay on
    /// it when the hold starts and ends.
    func announcesRetryReady(secondsLeft: Int?) -> some View {
        onChange(of: secondsLeft == nil) { wasReady, isReady in
            guard isReady, !wasReady else { return }
            var spoken = AttributedString(RetryCountdown.readyAnnouncement)
            spoken.accessibilitySpeechAnnouncementPriority = .low
            AccessibilityNotification.Announcement(spoken).post()
        }
    }
}
