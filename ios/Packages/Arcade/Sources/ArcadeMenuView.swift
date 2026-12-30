#if os(iOS)
import DesignSystem
import SwiftUI

/// Where each card's picture is, for the picture that grows out of it.
struct ArcadeCardFrames: PreferenceKey {
    static let defaultValue: [ArcadeGame: Anchor<CGRect>] = [:]
    static func reduce(value: inout [ArcadeGame: Anchor<CGRect>], nextValue: () -> [ArcadeGame: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The white Arcade's menu: the eight games, each on its own colour.
struct ArcadeMenuView: View {
    let merc: MercMotion
    /// This visit's best XP, for the games played to their end.
    let best: [ArcadeGame: Int]
    /// Its picture is out of its card, on the way to the game or back.
    let away: ArcadeGame?
    /// The game just left: its card is in sight again.
    let last: ArcadeGame?
    let isWide: Bool
    /// Done's height, kept free above the title where the text is so large
    /// that Done would cover it.
    let doneHeight: CGFloat
    /// The cards rise in one after another: once a visit.
    let arrives: Bool
    let focus: AccessibilityFocusState<ArcadeFocus?>.Binding
    let choose: (ArcadeGame) -> Void

    @State private var hasArrived = false
    /// Something is under Done.
    @State private var isScrolled = false
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func width(isWide: Bool) -> CGFloat { isWide ? 900 : 560 }

    private var columns: Int { textSize.isAccessibilitySize ? 1 : isWide ? 4 : 2 }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: BrandSpacing.lg + BrandSpacing.xs) {
                    header
                    grid
                }
                .frame(maxWidth: Self.width(isWide: isWide))
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < -BrandSpacing.sm } action: { isScrolled = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // Done stood on the pictures passing under it.
            .overlay(alignment: .top) {
                if isScrolled, !textSize.isAccessibilitySize {
                    BrandColor.background
                        .frame(height: doneHeight)
                        .overlay(alignment: .bottom) { BrandColor.border.frame(height: 1) }
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .animation(Motion.fade, value: isScrolled)
            // The least padding there is keeps the cards from running on
            // under the clock.
            .padding(.top, textSize.isAccessibilitySize ? ArcadeFrameLayout.top + doneHeight : ArcadeFrameLayout.top)
            .onAppear {
                // No further than it takes: the title stays if it can.
                if let last { scroll.scrollTo(last) }
                hasArrived = true
            }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: BrandSpacing.xxs) {
                Text("Arcade")
                    .brandType(.screenTitle)
                    .foregroundStyle(BrandColor.text)
                    .accessibilityAddTraits(.isHeader)
                Text("Pick a game to play.")
                    .font(.callout)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            // Beside him, not at his feet.
            .padding(.bottom, textSize.isAccessibilitySize ? 0 : 14)
            // He flies in from this side: behind the words.
            .zIndex(1)
            Spacer(minLength: 0)
            if !textSize.isAccessibilitySize {
                MercHero(merc, .greeting, visible: 92, hasGlow: true, after: 0.35)
                    // The rest of his box, under his soles.
                    .padding(.bottom, -2)
                // Done's.
                Color.clear.frame(width: 100 - BrandSpacing.xl, height: 1)
            }
        }
        .padding(.horizontal, BrandSpacing.xl)
        .padding(.top, BrandSpacing.md)
    }

    private var grid: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 10) {
            ForEach(Array(stride(from: 0, to: ArcadeGame.allCases.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(start..<min(start + columns, ArcadeGame.allCases.count), id: \.self) { card($0) }
                }
            }
        }
        // Each row as tall as its tallest card, and no taller.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
        .padding(.bottom, BrandSpacing.xl)
    }

    private func card(_ index: Int) -> some View {
        let game = ArcadeGame.allCases[index]
        let isIn = hasArrived || !arrives
        return Button { choose(game) } label: {
            ArcadeCard(game: game, best: best[game], isPictureAway: away == game)
        }
        .buttonStyle(BrandPressStyle())
        // The page's own menu had these.
        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [])
        .accessibilityLabel(game.title)
        .accessibilityValue(best[game].map(ArcadeCard.xp) ?? "")
        .accessibilityHint(game.line)
        .accessibilityIdentifier("arcade.game.\(game.rawValue)")
        .accessibilityFocused(focus, equals: .card(game))
        // Never quite clear, so a card can be tapped from the start.
        .opacity(isIn ? 1 : 0.02)
        .offset(y: isIn || reduceMotion ? 0 : BrandSpacing.xl)
        .animation(reduceMotion ? Motion.fade : Motion.gentle.delay(Motion.staggerDelay(index)), value: isIn)
    }
}

/// One game on the menu.
struct ArcadeCard: View {
    let game: ArcadeGame
    let best: Int?
    var isPictureAway = false

    static let pictureRadius: CGFloat = 16
    /// The page's own words for it.
    static func xp(_ points: Int) -> String { "\(points) XP" }

    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BrandRadius.xl, style: .continuous)
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(game.look.backgroundColor, in: shape)
            // The fill is pale on the page; the picture and the name say
            // what it is, and under Increase Contrast an edge too.
            .overlay { if contrast == .increased { shape.strokeBorder(ink, lineWidth: 1.5) } }
            .contentShape(shape)
    }

    @ViewBuilder private var content: some View {
        if textSize.isAccessibilitySize {
            // At the two largest sizes a name's longest word needs the width.
            let layout = textSize >= .accessibility4
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 9)) : AnyLayout(HStackLayout(spacing: 14))
            layout {
                picture(game.squareCrop).frame(width: 96, height: 96)
                VStack(alignment: .leading, spacing: BrandSpacing.sm) {
                    name
                    pill
                }
                .padding(.vertical, BrandSpacing.xs)
                .padding(.leading, textSize >= .accessibility4 ? 7 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(7)
            .frame(minHeight: 44)
            .id(game)
        } else {
            VStack(alignment: .leading, spacing: 9) {
                picture(game.cardCrop)
                    .aspectRatio(157 / 102, contentMode: .fit)
                    .overlay(alignment: .topTrailing) { pill.padding(7) }
                    .padding([.top, .horizontal], 7)
                    // The menu scrolls back to this much of the card: its name
                    // may lie under the home bar, as it does on a first visit.
                    .id(game)
                name
                    .lineLimit(2)
                    .padding(.horizontal, 14)
                    .padding(.bottom, BrandSpacing.lg)
            }
        }
    }

    private var ink: Color { game.look.ink(increasedContrast: contrast == .increased) }

    private var name: some View {
        Text(game.title)
            .font(.callout.weight(.semibold))
            .tracking(-0.32)
            .foregroundStyle(ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func picture(_ crop: CGRect) -> some View {
        ArcadePicture(game: game, crop: crop)
            .clipShape(RoundedRectangle(cornerRadius: Self.pictureRadius, style: .continuous))
            .opacity(isPictureAway ? 0 : 1)
            .anchorPreference(key: ArcadeCardFrames.self, value: .bounds) { [game: $0] }
    }

    @ViewBuilder private var pill: some View {
        if let best {
            Text(Self.xp(best))
                .font(.footnote.bold())
                .foregroundStyle(BrandColor.successText)
                .padding(.horizontal, 10)
                .frame(minHeight: 24)
                .background(BrandColor.surface, in: Capsule())
                .opacity(isPictureAway ? 0 : 1)
                .animation(Motion.fade, value: isPictureAway)
        }
    }
}
#endif
