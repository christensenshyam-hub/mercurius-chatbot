import SwiftUI
import DesignSystem
import PersistenceKit

/// Hero streak display at the top of the Progress hub. Before there's a
/// streak it's the flame and an invitation — no "0 day streak".
public struct StreakHeroView: View {
    private let streakStore: StreakStore

    public init(streakStore: StreakStore) {
        self.streakStore = streakStore
    }

    public var body: some View {
        // Once today is saved (this day or the server's), the hero stops
        // asking for today's chat.
        let display = StreakDisplay(count: streakStore.displayed, savedToday: streakStore.savedToday)
        VStack(spacing: BrandSpacing.xs) {
            Image(systemName: "flame.fill")
                .font(.system(size: 40))
                .foregroundStyle(display.isZero ? BrandColor.textSecondary : BrandColor.streakFlame)
                .accessibilityHidden(true)
            if let countText = display.countText {
                // The number and its caption read as one line to VoiceOver
                // ("Current streak: 12 days."), not "12", then "day streak".
                VStack(spacing: BrandSpacing.xs) {
                    Text(countText)
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                        .foregroundStyle(BrandColor.text)
                        .monospacedDigit()
                    Text("day streak")
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(display.spokenStreak)
            }
            // Kept after a streak ends: the count resets, the best stays.
            if let bestLine = display.bestLine(best: streakStore.best) {
                Text(bestLine)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            Text(display.heroMessage)
                .font(display.isZero ? BrandFont.bodyEmphasized : BrandFont.body)
                .foregroundStyle(display.isZero ? BrandColor.text : BrandColor.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, BrandSpacing.xs)
        }
        .frame(maxWidth: .infinity)
        .padding(BrandSpacing.xl)
        .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
    }
}
