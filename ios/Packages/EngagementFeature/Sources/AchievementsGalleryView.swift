import SwiftUI
import DesignSystem
import PersistenceKit

/// Grid of earned + locked achievement badges.
public struct AchievementsGalleryView: View {
    private let store: AchievementStore
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(store: AchievementStore) {
        self.store = store
    }

    /// Fixed column count at accessibility text sizes, where three badges
    /// a row left titles hyphenated ("De-bater") and truncated ("Quiz
    /// Mas…"): two columns at the first two accessibility sizes, one above.
    /// `nil` keeps the adaptive grid (three across on an iPhone).
    static func columnCount(for size: DynamicTypeSize) -> Int? {
        guard size.isAccessibilitySize else { return nil }
        return size <= .accessibility2 ? 2 : 1
    }

    /// Every cell is top-aligned in its row: a locked badge's how-to-earn
    /// line makes it taller than an earned one, and centred cells put the
    /// badges' icons at different heights.
    private var columns: [GridItem] {
        if let count = Self.columnCount(for: typeSize) {
            return Array(repeating: GridItem(.flexible(), spacing: BrandSpacing.md, alignment: .top),
                         count: count)
        }
        return [GridItem(.adaptive(minimum: 92), spacing: BrandSpacing.md, alignment: .top)]
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            // The count drops under the title when both no longer fit on a
            // line (accessibility sizes), so "Achievements" isn't hyphenated.
            ViewThatFits(in: .horizontal) {
                HStack {
                    heading
                    Spacer()
                    count
                }
                VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                    heading
                    count
                }
            }
            // Wider gaps between rows at accessibility sizes, so a badge's
            // title isn't as close to the next badge's disc as to its own.
            LazyVGrid(columns: columns,
                      spacing: typeSize.isAccessibilitySize ? BrandSpacing.xl : BrandSpacing.md) {
                ForEach(AchievementCatalog.all) { achievement in
                    badge(achievement, earned: store.has(achievement.id))
                }
            }
        }
    }

    private var heading: some View {
        Text("Achievements")
            .font(BrandFont.subheading)
            .foregroundStyle(BrandColor.text)
            // A stop on VoiceOver's Headings rotor (only one ViewThatFits
            // branch renders, so it's never doubled).
            .accessibilityAddTraits(.isHeader)
    }

    private var count: some View {
        Text("\(store.earnedCount) / \(AchievementCatalog.all.count)")
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .monospacedDigit()
    }

    private func badge(_ achievement: Achievement, earned: Bool) -> some View {
        VStack(spacing: BrandSpacing.xs) {
            // Locked reads from the badge itself: a lock in a dimmed disc.
            // Only the disc is dimmed: the title stays full strength so it
            // reads before the how-to-earn line under it (a dimmed title
            // was ~4.75:1 under an ~11:1 hint, the hierarchy upside down).
            Image(systemName: earned ? achievement.symbol : "lock.fill")
                .font(.system(size: 22))
                .foregroundStyle(earned ? BrandColor.accent : BrandColor.textSecondary)
                .frame(width: 56, height: 56)
                .background(
                    earned ? BrandColor.accent.opacity(0.12) : BrandColor.surfaceElevated,
                    in: Circle()
                )
                .opacity(earned ? 1 : Self.lockedDiscOpacity)
            Text(achievement.title)
                .font(BrandFont.caption.weight(.semibold))
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            // How to earn a locked badge, in words everyone can see (retention
            // audit finding 22: it used to reach VoiceOver only).
            if !earned {
                Text(Self.displayHint(achievement.howToEarn))
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityLabel(achievement, earned: earned))
    }

    /// How much a locked badge's disc and lock are dimmed. Text is never
    /// dimmed (see `badge`).
    static let lockedDiscOpacity = 0.55

    /// The hint as drawn: hyphens made non-breaking, so "3-day" never
    /// splits into "3-" / "day" across lines. VoiceOver reads the plain copy.
    static func displayHint(_ hint: String) -> String {
        hint.replacingOccurrences(of: "-", with: "\u{2011}")
    }

    /// VoiceOver's reading of a badge: what it was earned for, or how to
    /// earn it.
    static func accessibilityLabel(_ achievement: Achievement, earned: Bool) -> String {
        earned
            ? "\(achievement.title). Earned. \(achievement.detail)"
            : "\(achievement.title). Locked. \(achievement.howToEarn)"
    }
}
