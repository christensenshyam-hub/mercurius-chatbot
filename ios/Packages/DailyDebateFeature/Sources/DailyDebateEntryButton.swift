import SwiftUI
import DesignSystem

/// The one in-app way into Daily Debate (plan decision 8): a bar button in
/// the Curriculum tab's header, for students who skip Home on a quick
/// relaunch. Shown only while the card would show (the server says on).
public struct DailyDebateEntryButton: View {
    private let center: DailyDebateCenter
    private let action: () -> Void

    public init(center: DailyDebateCenter, action: @escaping () -> Void) {
        self.center = center
        self.action = action
    }

    public var body: some View {
        if center.isVisible {
            Button(action: action) {
                Label(DailyDebateCopy.name, systemImage: "quote.bubble")
            }
            .accessibilityLabel(DailyDebateCopy.name)
            .accessibilityHint("Opens today's debate")
            .accessibilityIdentifier("dailyDebate.entry")
            // A bar has a fixed height, like the streak chip and Home.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityShowsLargeContentViewer()
        }
    }
}
