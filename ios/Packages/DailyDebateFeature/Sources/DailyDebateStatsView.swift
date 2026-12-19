import SwiftUI
import DesignSystem
import NetworkingKit

/// Daily Debate's own stats: played, average score, current and best debate
/// streak, and the tile mix across finished debates. All from the server.
public struct DailyDebateStatsView: View {
    let stats: DailyDebateStats
    let onClose: () -> Void

    public init(stats: DailyDebateStats, onClose: @escaping () -> Void) {
        self.stats = stats
        self.onClose = onClose
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BrandSpacing.xl) {
                    figures
                    tileMix
                    Text(DailyDebateCopy.statsFootnote)
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(BrandSpacing.xl)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(BrandColor.background.ignoresSafeArea())
            .navigationTitle(DailyDebateCopy.statsTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(DailyDebateCopy.close, action: onClose)
                }
            }
        }
        .tint(BrandAppearance.tint)
    }

    private var figures: some View {
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible()), GridItem(.flexible())]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: BrandSpacing.md) {
            figure(DailyDebateCopy.played, "\(stats.played)")
            figure(DailyDebateCopy.average, stats.averageScore.map { "\($0)" } ?? "–",
                   spoken: stats.averageScore.map { "\($0) out of 100" } ?? "none yet")
            figure(DailyDebateCopy.currentStreak, "\(stats.currentStreak)",
                   spoken: DailyDebateCopy.streak(stats.currentStreak))
            figure(DailyDebateCopy.bestStreak, "\(stats.bestStreak)",
                   spoken: DailyDebateCopy.streak(stats.bestStreak))
        }
    }

    private func figure(_ title: String, _ value: String, spoken: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xxs) {
            Text(value)
                .font(BrandFont.roundedTitle)
                .foregroundStyle(BrandColor.text)
                .monospacedDigit()
            Text(title)
                .font(BrandFont.roundedCaption)
                .foregroundStyle(BrandColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BrandSpacing.md)
        .background(RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous).fill(BrandColor.surface))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(spoken ?? value)")
    }

    private var tileMix: some View {
        let total = max(stats.distribution.total, 1)
        return VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Text(DailyDebateCopy.tileMix)
                .font(BrandFont.roundedHeadline)
                .foregroundStyle(BrandColor.text)
                .accessibilityAddTraits(.isHeader)
            ForEach(DailyDebateTile.allCases, id: \.self) { tile in
                let count = stats.distribution.count(tile)
                HStack(spacing: BrandSpacing.sm) {
                    DebateTileView(tile.kind, size: 22)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(BrandColor.surfaceElevated)
                            Capsule()
                                .fill(DebateTilePalette.fill(tile.kind))
                                .frame(width: geo.size.width * CGFloat(count) / CGFloat(total))
                        }
                    }
                    .frame(height: 10)
                    Text("\(count)")
                        .font(BrandFont.roundedCaption)
                        .foregroundStyle(BrandColor.text)
                        .monospacedDigit()
                        .frame(minWidth: 28, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(DailyDebateCopy.tileMixSpoken(tile, count: count))
            }
        }
    }
}
