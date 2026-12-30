import SwiftUI
import DesignSystem
import NetworkingKit

/// The board over the two planes while they play: the topic, five tiles, and
/// who argues what.
struct DebateBoard: View {
    /// What moves on it, once.
    enum Motion: Equatable {
        case still
        /// The debate has just started: the two sides step up.
        case entering
        /// This round's tile has just landed.
        case landing(Int)
    }

    /// Mars's head, where there is no room for the whole of him.
    struct Head {
        let beat: DebateBeat
        let isOver: Bool
    }

    let topic: String?
    let side: DailyDebateSide
    let tiles: [DailyDebateTile]
    /// The round now open.
    let round: Int?
    let page: FaceOffPage
    var head: Head?
    var motion = Motion.still
    /// Where each tile is, for the argument that flies to it.
    var onTile: (Int, CGRect) -> Void = { _, _ in }

    @FaceOffSettings private var settings
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        #if os(iOS)
        if settings.isWhite { whiteBoard } else { classicBoard }
        #else
        classicBoard
        #endif
    }

    #if os(iOS)
    /// The topic, who argues what, and five tiles, all in the middle. His
    /// head comes in beside the tiles, which make room for it, and looks over
    /// the board's lower edge.
    private var whiteBoard: some View {
        let size = WhiteFaceOff.boardTile(page, standsOnFloor: head == nil)
        return VStack(spacing: BrandSpacing.sm) {
            VStack(spacing: BrandSpacing.xxs) {
                if let topic {
                    Balanced {
                        Text(topic)
                            .whiteSmall(.medium)
                            .foregroundStyle(BrandColor.text)
                            .multilineTextAlignment(.center)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                }
                Text(DailyDebateCopy.sidesLine(student: side))
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.label)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .arrives(motion == .entering ? 0 : nil, y: 0)
            }
            HStack(alignment: .bottom, spacing: BrandSpacing.md) {
                if let head { face(head) }
                row(tile: size, spacing: WhiteFaceOff.tileGap).padding(.bottom, 10)
            }
            .animation(settings.animation(.easeOut(duration: 0.2)), value: size)
        }
        .padding(.top, BrandSpacing.sm)
        .padding(.horizontal, WhiteFaceOff.margin)
        .frame(maxWidth: .infinity)
        .background { BrandColor.background.runsToTheSides() }
        .overlay(alignment: .bottom) { BrandColor.border.frame(height: 1).runsToTheSides() }
    }
    #endif

    private var classicBoard: some View {
        Group {
            if page.isWide {
                HStack(alignment: .bottom, spacing: BrandSpacing.xl) {
                    mars.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(spacing: 10) {
                        title(24)
                        row(tile: 48, spacing: 8)
                    }
                    .frame(maxWidth: 640)
                    .layoutPriority(1)
                    you.frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.vertical, 14)
            } else {
                VStack(spacing: 6) {
                    title(15.5)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .bottom, spacing: page.width < 360 ? BrandSpacing.xs : BrandSpacing.sm) {
                            mars.frame(maxWidth: .infinity, alignment: .leading)
                            row(tile: min(max(29, (page.width - 184) / 5), 40), spacing: 5)
                                .padding(.bottom, 2)
                            you.frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        stacked
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 6)
            }
        }
        .padding(.horizontal, page.isWide || page.width < 688 ? page.margin : 24)
        .frame(maxWidth: .infinity)
        .background { FaceOff.night.runsToTheSides() }
        .overlay(alignment: .bottom) { FaceOff.line(settings.increasedContrast).frame(height: 1).runsToTheSides() }
    }

    /// Words too big for their corners: the tiles get a row of their own.
    private var stacked: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            row(tile: min(60, (page.width - 2 * page.margin - 20) / 5), spacing: 5)
                .frame(maxWidth: .infinity)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom) {
                    if let head { face(head) }
                    marsWords
                    Spacer(minLength: BrandSpacing.md)
                    you
                }
                VStack(alignment: .leading, spacing: BrandSpacing.sm) {
                    HStack(alignment: .bottom) {
                        if let head { face(head) }
                        marsWords
                    }
                    you.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    @ViewBuilder
    private func title(_ size: CGFloat) -> some View {
        if let topic {
            Balanced {
                Text(topic)
                    .debateSerif(size, .semibold, relativeTo: .subheadline)
                    .foregroundStyle(FaceOff.ink)
                    .multilineTextAlignment(.center)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private var mars: some View {
        if let head, !page.isWide {
            VStack(alignment: .leading, spacing: 2) {
                face(head)
                sideName(side.other)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(DailyDebateCopy.sidesLine(student: side))
        } else {
            marsWords
        }
    }

    private func face(_ head: Head) -> some View {
        CastView(.mars, .debate(head.beat), visible: 87.7, isOver: head.isOver, headOnly: true)
            .position(x: 22, y: 88.2 - 87.7 / 2)
            .frame(width: 54, height: 48)
            .clipped()
    }

    private var marsWords: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(DailyDebateCopy.opponent)
                .debateSmall(.semibold)
                .foregroundStyle(FaceOff.ink3)
                .fixedSize()
            sideName(side.other)
        }
        // Both corners are one line to VoiceOver.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DailyDebateCopy.sidesLine(student: side))
        .arrives(motion == .entering ? 0 : nil, x: -24, y: 0)
    }

    private var you: some View {
        VStack(alignment: .trailing, spacing: 4) {
            YouTag().fixedSize()
            sideName(side)
        }
        .accessibilityHidden(true)
        .arrives(motion == .entering ? 0 : nil, x: 24, y: 0)
    }

    private func sideName(_ side: DailyDebateSide) -> some View {
        Text(DailyDebateCopy.sideButton(side))
            .debateSerif(page.isWide ? 34 : 15, relativeTo: .subheadline)
            .foregroundStyle(FaceOff.ink)
            .fixedSize()
    }

    private func row(tile: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(1...DailyDebateRules.rounds, id: \.self) { number in
                BoardTile(number: number, kind: number <= tiles.count ? tiles[number - 1].kind : nil,
                          isOpen: number == round, size: tile, landsAfter: motion == .landing(number) ? 0.3 : nil)
                    .arrives(motion == .entering ? 0.16 + 0.06 * Double(number - 1) : nil, y: 0, scale: 0.9)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("debate")) } action: { onTile(number, $0) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DebateTileRow.spokenRow(tiles.kinds))
    }
}

/// One place on the board: its number while it is empty, its tile after.
struct BoardTile: View {
    let number: Int
    let kind: DebateTileKind?
    var isOpen = false
    let size: CGFloat
    /// It turns over, this long from now. Nil: it has.
    var landsAfter: Double?

    @FaceOffSettings private var settings
    @State private var isTurned = false
    /// White: seconds into its turn.
    @State private var turned = TileTurn.length

    var body: some View {
        Group {
            #if os(iOS)
            if settings.isWhite {
                if let kind {
                    TurningTile(time: turned, isOver: landsAfter == nil, number: empty, tile: DebateTileView(kind, size: size, isEdged: false))
                } else {
                    empty
                }
            } else {
                classicTile
            }
            #else
            classicTile
            #endif
        }
        .frame(width: size, height: size)
        .onAppear { turn() }
        .onChange(of: landsAfter == nil) { turn() }
    }

    @ViewBuilder
    private var classicTile: some View {
        let isWaiting = landsAfter != nil && !isTurned
        ZStack {
            if let kind {
                DebateTileView(kind, size: size, isEdged: false)
                    .rotation3DEffect(.degrees(isWaiting ? 90 : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
                    .scaleEffect(isWaiting ? 1.2 : 1)
            }
            if kind == nil || isWaiting {
                empty
            }
        }
    }

    private var empty: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        return shape
            .fill(settings.colors.track)
            .overlay { shape.strokeBorder(edge, lineWidth: 2) }
            .overlay {
                Text("\(number)")
                    .font(.system(size: max(14, size * 0.35), weight: .semibold))
                    .foregroundStyle(isOpen ? settings.colors.ink : settings.isWhite ? settings.colors.ink2 : settings.colors.ink3)
            }
    }

    /// On white only the open round has one: the fill and the number say the
    /// rest.
    private var edge: Color {
        if isOpen { return settings.colors.accent }
        return settings.isWhite ? .clear : FaceOff.tileEdge(settings.increasedContrast)
    }

    private func turn() {
        guard let landsAfter else {
            (isTurned, turned) = (false, TileTurn.length)
            return
        }
        if settings.isWhite {
            turned = 0
            withAnimation(.linear(duration: TileTurn.length).delay(landsAfter)) { turned = TileTurn.length }
            return
        }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.7).delay(landsAfter)) { isTurned = true }
    }
}
