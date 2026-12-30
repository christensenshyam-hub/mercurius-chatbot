import SwiftUI
import DesignSystem
import PersistenceKit

/// Grid of earned + locked achievement badges.
public struct AchievementsGalleryView: View {
    private let store: AchievementStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.brandLook) private var look
    /// Grows with the text, so a title such as "Committed" keeps its word
    /// whole: fewer badges a row at the larger sizes.
    @ScaledMetric(relativeTo: .body) private var minimumBadge: CGFloat = 92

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
        return [GridItem(.adaptive(minimum: minimumBadge), spacing: BrandSpacing.md, alignment: .top)]
    }

    public var body: some View {
        let gallery = store.gallery
        VStack(alignment: .leading, spacing: BrandSpacing.xl) {
            if !gallery.current.isEmpty { grid(gallery.current) }
            if !gallery.earlier.isEmpty { earlier(gallery.earlier) }
        }
    }

    /// Ones that can't be earned any more, for whoever has them: their names
    /// and nothing else (some of the details count messages or a streak).
    private func earlier(_ achievements: [Achievement]) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Text(AchievementPolicy.earlierTitle)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .accessibilityAddTraits(.isHeader)
            Text(achievements.map(\.title).joined(separator: ", "))
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func grid(_ achievements: [Achievement]) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            // The count drops under the title when both no longer fit on a
            // line (accessibility sizes), so "Achievements" isn't hyphenated.
            ViewThatFits(in: .horizontal) {
                HStack {
                    heading
                    Spacer()
                    count(of: achievements)
                }
                VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                    heading
                    count(of: achievements)
                }
            }
            // Wider gaps between rows at accessibility sizes, so a badge's
            // title isn't as close to the next badge's disc as to its own.
            LazyVGrid(columns: columns,
                      spacing: typeSize.isAccessibilitySize ? BrandSpacing.xl : BrandSpacing.md) {
                ForEach(achievements) { achievement in
                    badge(achievement, earned: store.has(achievement.id))
                }
            }
        }
    }

    private var heading: some View {
        Text("Achievements")
            .font(BrandFont.subheading)
            .foregroundStyle(BrandColor.text)
    }

    private func count(of achievements: [Achievement]) -> some View {
        Text("\(achievements.filter { store.has($0.id) }.count) / \(achievements.count)")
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
                .foregroundStyle(earned ? (look == .white ? BrandColor.accentText : BrandColor.accent) : BrandColor.textSecondary)
                .frame(width: 56, height: 56)
                .background(
                    earned ? BrandColor.accentWash(0.12) : BrandColor.surfaceElevated,
                    in: Circle()
                )
                .opacity(earned || look == .white ? 1 : Self.lockedDiscOpacity)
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

    /// How much a locked badge's disc and lock are dimmed at night. On white
    /// the quiet disc is pale already, and a dimmed lock fades out. Text is
    /// never dimmed (see `badge`).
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
