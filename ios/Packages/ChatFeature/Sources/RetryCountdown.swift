import Foundation
import SwiftUI
import NetworkingKit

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
}

/// Draws `content` with the seconds left before `until` (nil once it has
/// passed), ticking once a second only while there is a wait.
struct RetryCountdownTimeline<Content: View>: View {
    let until: Date?
    @ViewBuilder let content: (Int?) -> Content

    var body: some View {
        if let until, until > Date() {
            // Ticks on whole seconds before `until`, so the number changes
            // exactly when a second runs out.
            TimelineView(.periodic(from: until.addingTimeInterval(-(ServerRefusal.maxRetryWait + 1)), by: 1)) { _ in
                content(RetryCountdown.secondsLeft(until: until, now: Date()))
            }
        } else {
            content(nil)
        }
    }
}
