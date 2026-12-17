import SwiftUI
import DesignSystem
import PersistenceKit

/// The gamified stats bar that pins above the learning path — streak, XP, and
/// level, Duolingo-style. Tapping anywhere opens the Progress hub.
///
/// COMPOSED AT THE APP ROOT. The learning path lives in `CurriculumFeature`,
/// which (per the architecture layering rules) may not depend on this feature;
/// so `AppShellView` builds this bar and injects it into the path's `topBar`
/// slot, exactly as it already injects `StreakChip` into the chat header.
///
/// GRACEFUL DEGRADATION. The streak is always live, so it always shows (as the
/// flame plus an invitation to start one, before there's a number). The XP
/// and level stats render ONLY when `gamificationStore.enabled` (client flag on
/// AND the server reports the feature live) — when the server feature is off the
/// bar quietly shows the streak alone rather than a row of zeros.
public struct GamifiedTopBar: View {
    private let streakStore: StreakStore
    private let gamificationStore: GamificationStore
    private let onOpenProfile: () -> Void
    /// Optional Home escape hatch at the trailing edge — the learning path
    /// needs the same "exit to Home" affordance the chat header has.
    private let onGoHome: (() -> Void)?

    /// Scales the level ring in step with the streak/XP numbers at large
    /// Dynamic Type sizes so the bar stays visually balanced.
    @ScaledMetric private var levelRingSize: CGFloat = 26

    public init(
        streakStore: StreakStore,
        gamificationStore: GamificationStore,
        onOpenProfile: @escaping () -> Void,
        onGoHome: (() -> Void)? = nil
    ) {
        self.streakStore = streakStore
        self.gamificationStore = gamificationStore
        self.onOpenProfile = onOpenProfile
        self.onGoHome = onGoHome
    }

    public var body: some View {
        // Home must be a SIBLING of the profile button (nested buttons
        // would fight over the tap), so the bar is an HStack of the two.
        HStack(spacing: 0) {
            Button(action: onOpenProfile) {
                HStack(spacing: BrandSpacing.lg) {
                    streakStat
                    if gamificationStore.enabled {
                        statDivider
                        xpStat
                        statDivider
                        levelStat
                    }
                    Spacer(minLength: BrandSpacing.sm)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BrandColor.textSecondary)
                }
                .padding(.horizontal, BrandSpacing.lg)
                .padding(.vertical, BrandSpacing.sm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens your progress")

            if let onGoHome {
                Button(action: onGoHome) {
                    Image(systemName: "house")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(BrandColor.textSecondary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Home")
                .accessibilityHint("Return to the Mercurius home screen")
                .padding(.trailing, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .background(BrandColor.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(BrandColor.border).frame(height: 0.5)
        }
    }

    // MARK: - Stats

    private var streakStat: some View {
        let display = StreakDisplay(count: streakStore.displayed)
        return HStack(spacing: BrandSpacing.xs) {
            Image(systemName: "flame.fill")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(display.isZero ? BrandColor.textSecondary : BrandColor.streakFlame)
            if let countText = display.countText {
                Text(countText)
                    .font(BrandFont.roundedTitle3)
                    .foregroundStyle(BrandColor.text)
                    .monospacedDigit()
            } else {
                Text(StreakDisplay.startMessage)
                    .font(BrandFont.roundedCaption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)
            }
        }
    }

    private var xpStat: some View {
        HStack(spacing: BrandSpacing.xs) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 16, weight: .bold))
                // Deeper gold so the glyph clears 3:1 contrast on the white
                // light-mode surface (bright xpGold is reserved for fills on
                // dark/gradient plates).
                .foregroundStyle(BrandColor.xpGoldDeep)
            Text("\(gamificationStore.xp)")
                .font(BrandFont.roundedTitle3)
                .foregroundStyle(BrandColor.text)
                .monospacedDigit()
        }
    }

    private var levelStat: some View {
        HStack(spacing: BrandSpacing.xs) {
            ZStack {
                // The empty track: Night's hairline, which reads on the
                // canvas (surfaceElevated all but vanished).
                Circle()
                    .stroke(BrandColor.border, lineWidth: 3)
                Circle()
                    .trim(from: 0, to: min(1, max(0, gamificationStore.levelProgress)))
                    .stroke(BrandGradient.mercHorizontal, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(gamificationStore.level)")
                    .font(.system(.caption2, design: .rounded, weight: .bold))
                    .foregroundStyle(BrandColor.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(width: levelRingSize, height: levelRingSize)
            Text("Level")
                .font(BrandFont.roundedCaption)
                .foregroundStyle(BrandColor.textSecondary)
        }
    }

    private var statDivider: some View {
        Rectangle()
            .fill(BrandColor.border)
            .frame(width: 1, height: 22)
    }

    private var accessibilityLabel: String {
        var parts = ["Your progress.", StreakDisplay(count: streakStore.displayed).spokenStreak]
        if gamificationStore.enabled {
            parts.append("\(gamificationStore.xp) XP.")
            parts.append("Level \(gamificationStore.level).")
        }
        return parts.joined(separator: " ")
    }
}

#if DEBUG
#Preview("GamifiedTopBar — no streak yet") {
    VStack {
        GamifiedTopBar(
            streakStore: StreakStore(defaults: UserDefaults(suiteName: "preview.topbar.zero")!),
            gamificationStore: .preview(enabled: false, xp: 0, level: 1, levelProgress: 0, streak: 0),
            onOpenProfile: {},
            onGoHome: {}
        )
        Spacer()
    }
    .background(BrandColor.background)
}

#Preview("GamifiedTopBar — enabled") {
    VStack {
        GamifiedTopBar(
            streakStore: StreakStore(),
            gamificationStore: .preview(enabled: true, xp: 340, level: 3, levelProgress: 0.6, streak: 5),
            onOpenProfile: {}
        )
        Spacer()
    }
    .background(BrandColor.background)
}
#endif
