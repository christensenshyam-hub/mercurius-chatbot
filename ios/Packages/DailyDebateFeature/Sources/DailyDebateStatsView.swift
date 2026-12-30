import SwiftUI
import DesignSystem
import NetworkingKit

/// Daily Debate's own stats: played, average score, current and best debate
/// streak, and the tiles across finished debates. All from the server.
public struct DailyDebateStatsView: View {
    let stats: DailyDebateStats
    let onClose: () -> Void
    @FaceOffSettings private var settings

    public init(stats: DailyDebateStats, onClose: @escaping () -> Void) {
        self.stats = stats
        self.onClose = onClose
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BrandSpacing.xl) {
                    DebateFigures(stats: stats, hasTiles: false)
                    tileMix
                    Text(DailyDebateCopy.statsFootnote)
                        .debateText()
                        .foregroundStyle(settings.colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(settings.isWhite ? WhiteFaceOff.margin : BrandSpacing.xl)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background((settings.isWhite ? BrandColor.background : FaceOff.night).ignoresSafeArea())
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
        .modifier(SheetTint())
    }

    private var tileMix: some View {
        let total = max(stats.distribution.total, 1)
        return VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Text(DailyDebateCopy.tileMix)
                .debateText(17, .semibold)
                .foregroundStyle(settings.colors.ink)
                .accessibilityAddTraits(.isHeader)
            ForEach(DailyDebateTile.allCases, id: \.self) { tile in
                let count = stats.distribution.count(tile)
                HStack(spacing: BrandSpacing.sm) {
                    DebateTileView(tile.kind, size: 28, isEdged: false)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(settings.colors.track)
                            Capsule()
                                .fill(DebateTilePalette.fill(tile.kind))
                                .frame(width: geo.size.width * CGFloat(count) / CGFloat(total))
                        }
                    }
                    .frame(height: 10)
                    Text("\(count)")
                        .debateText(17, .semibold)
                        .foregroundStyle(settings.colors.ink)
                        .monospacedDigit()
                        .frame(minWidth: 28, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(DailyDebateCopy.tileMixSpoken(tile, count: count))
            }
        }
    }
}

/// The numbers, as the website's: small labels over serif figures, two
/// across, or all in one row on a wide page.
struct DebateFigures: View {
    let stats: DailyDebateStats
    var isWide = false
    /// "3 green, 1 yellow, 1 gray" as the last one.
    var hasTiles = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FaceOffSettings private var settings

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), alignment: .topLeading),
                            count: dynamicTypeSize.isAccessibilitySize ? 1 : isWide ? 5 : 2)
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: BrandSpacing.md) {
                figure(DailyDebateCopy.played, "\(stats.played)")
                figure(DailyDebateCopy.average, stats.averageScore.map { "\($0)" } ?? "–",
                       spoken: stats.averageScore.map { "\($0) out of 100" } ?? "none yet")
                figure(DailyDebateCopy.currentStreak, "\(stats.currentStreak)",
                       spoken: DailyDebateCopy.streak(stats.currentStreak))
                figure(DailyDebateCopy.bestStreak, "\(stats.bestStreak)",
                       spoken: DailyDebateCopy.streak(stats.bestStreak))
                if hasTiles, isWide { tiles }
            }
            if hasTiles, !isWide { tiles }
        }
    }

    private var tiles: some View {
        figure(DailyDebateCopy.tileMix, DailyDebateCopy.tileMixLine(stats.distribution), isWords: true)
    }

    private func figure(_ title: String, _ value: String, spoken: String? = nil, isWords: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .byLook(settings.isWhite) { $0.font(BrandFont.caption) } classic: { $0.debateSmall() }
                .foregroundStyle(settings.colors.ink3)
            Group {
                if isWords {
                    Text(value).debateText(17, .semibold)
                } else if settings.isWhite {
                    Text(value).font(.title.weight(.medium)).monospacedDigit()
                } else {
                    Text(value).debateSerif(24, relativeTo: .title2).monospacedDigit()
                }
            }
            .foregroundStyle(settings.colors.ink)
        }
        .fixedSize(horizontal: false, vertical: true)
        .byLook(settings.isWhite) {
            $0.padding(14).frame(maxWidth: .infinity, alignment: .leading).hairlineCard(radius: BrandRadius.lg)
        } classic: { $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(spoken ?? value)")
    }
}

/// The sheet's tint. At night it is a fixed colour: a sheet's bar can take a
/// changing colour's white value, and Mars's is a dark red.
private struct SheetTint: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        #if os(iOS)
        content.tint(look == .white ? BrandColor.accentText : FaceOff.barTint(contrast == .increased))
        #else
        content.tint(BrandAppearance.tint)
        #endif
    }
}
