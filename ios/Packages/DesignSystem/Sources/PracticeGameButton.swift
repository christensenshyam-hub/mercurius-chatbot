import SwiftUI

/// A lesson's optional game: what its button says and what it opens. Plain
/// values, so the lesson screens don't know the games.
public struct PracticeGameOffer {
    public let title: String
    public let detail: String
    /// The game's own small picture, on the white card. Nil: a controller.
    public let picture: Image?
    public let play: () -> Void

    public init(title: String, detail: String, picture: Image? = nil, play: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.picture = picture
        self.play = play
    }
}

/// The way into a lesson's optional game, or the whole Arcade.
public struct PracticeGameButton: View {
    public enum Style {
        /// A card, with the line that says what it is.
        case card
        /// One slim row: under a running lesson's header, and over the path.
        case row
    }

    private let offer: PracticeGameOffer
    private let style: Style
    private let identifier: String
    @ScaledMetric(relativeTo: .headline) private var symbolSize: CGFloat = 20
    @Environment(\.brandLook) private var look

    public init(_ offer: PracticeGameOffer, style: Style = .card, identifier: String = "lesson.practiceGame") {
        self.offer = offer
        self.style = style
        self.identifier = identifier
    }

    public var body: some View {
        button
            // The slim row keeps the reading space it sits above.
            .dynamicTypeSize(...(style == .card ? DynamicTypeSize.accessibility5 : .accessibility1))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(offer.title)
            .accessibilityHint(offer.detail)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(identifier)
    }

    @ViewBuilder private var button: some View {
        #if os(iOS)
        if look == .white, style == .card { whiteCard } else { classicButton }
        #else
        classicButton
        #endif
    }

    #if os(iOS)
    /// White with a grey edge: Sol's cream alone would be lost on the page, so
    /// it is behind the picture only.
    private var whiteCard: some View {
        Button(action: offer.play) {
            HStack(spacing: 14) {
                tile
                    .frame(width: 56, height: 56)
                    .background(BrandColor.accentSoft)
                    .clipShape(RoundedRectangle(cornerRadius: BrandRadius.answer, style: .continuous))
                    .brandHelper(.sol)
                VStack(alignment: .leading, spacing: BrandSpacing.xxs) {
                    Text(offer.title)
                        .brandType(.button)
                        .foregroundStyle(BrandColor.text)
                    Text(offer.detail)
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(BrandFont.caption.weight(.semibold))
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .padding(BrandSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 80)
            .controlSurface(radius: BrandRadius.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(BrandPressStyle())
    }

    @ViewBuilder private var tile: some View {
        if let picture = offer.picture {
            picture.resizable().scaledToFill()
        } else {
            Image(systemName: "gamecontroller.fill")
                // The tile doesn't grow with the text, so neither does this.
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(BrandColor.accentText)
        }
    }
    #endif

    private var classicButton: some View {
        Button(action: offer.play) {
            HStack(spacing: BrandSpacing.md) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: style == .card ? symbolSize : symbolSize * 0.8, weight: .bold))
                    .foregroundStyle(BrandColor.rewardInk(.gold))
                VStack(alignment: .leading, spacing: 2) {
                    Text(offer.title)
                        .font(style == .card ? BrandFont.roundedHeadline : BrandFont.caption.weight(.heavy))
                        .foregroundStyle(BrandColor.text)
                    if style == .card {
                        Text(offer.detail)
                            .font(BrandFont.caption)
                            .foregroundStyle(BrandColor.textSecondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(BrandFont.caption.weight(.heavy))
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .padding(.horizontal, style == .card ? BrandSpacing.lg : 22)
            .padding(.vertical, style == .card ? BrandSpacing.md : 0)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: style == .card ? 22 : 0, style: .continuous))
            .overlay {
                if style == .card {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(BrandColor.accentEdge(0.16), lineWidth: look == .white ? 1 : 2)
                }
            }
            // On white the row has the page's own colour: a line says where
            // the page starts.
            .overlay(alignment: .bottom) {
                if style == .row, look == .white { BrandColor.border.frame(height: 1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
