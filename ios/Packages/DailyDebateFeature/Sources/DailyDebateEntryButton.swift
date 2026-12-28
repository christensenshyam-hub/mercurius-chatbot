import SwiftUI
import DesignSystem

/// The one in-app way into Daily Debate (plan decision 8): a bar button in
/// the Curriculum tab's header: the only one when answer first has replaced
/// Home, so it counts a `viewed` too (once per foreground, like the card). Shown only while the card would show (the server says on).
/// It opens `.today`, which offers "Finish #N" first when an earlier debate
/// is still open.
public struct DailyDebateEntryButton: View {
    private let center: DailyDebateCenter
    private let spellsOutTitle: Bool
    private let action: () -> Void

    /// `spellsOutTitle`: show the word beside the icon, as Basics does for
    /// Home (a toolbar shows a Label's icon alone, on iOS 26 even with
    /// `.titleAndIcon`).
    public init(center: DailyDebateCenter, spellsOutTitle: Bool = false, action: @escaping () -> Void) {
        self.center = center
        self.spellsOutTitle = spellsOutTitle
        self.action = action
    }

    public var body: some View {
        if center.isVisible {
            Button(action: action) {
                if spellsOutTitle {
                    HStack(spacing: 6) {
                        Image(systemName: "quote.bubble")
                        Text(DailyDebateCopy.entryShort)
                    }
                } else {
                    Label(DailyDebateCopy.name, systemImage: "quote.bubble")
                }
            }
            .accessibilityLabel(DailyDebateCopy.name)
            .accessibilityHint(DailyDebateCopy.entryHint)
            .accessibilityIdentifier("dailyDebate.entry")
            .onAppear { center.entryVisibilityChanged(true) }
            .onDisappear { center.entryVisibilityChanged(false) }
            // A bar has a fixed height, like the streak chip and Home.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityShowsLargeContentViewer()
        }
    }
}
