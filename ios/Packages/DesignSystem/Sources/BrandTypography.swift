import SwiftUI

/// Mercurius typography scale.
///
/// On iOS every style is built from a `Font.TextStyle` so it scales
/// automatically with the user's Dynamic Type setting — including the
/// accessibility sizes. On the Mac, which has no Dynamic Type, the styles are
/// the explicit sizes of `MacTypeRamp`. Never use `Font.system(size:)` for
/// reading text in features; route through this file so sizes stay
/// consistent and scale for users who need them to.
///
/// Note: the pre-iOS-16 workaround in this file (a `.with(relativeTo:)` helper
/// that silently returned `self`) was a no-op — Dynamic Type did NOT scale.
/// The `Font.system(_:design:weight:)` API used below is the supported path
/// from iOS 16 onward, which is below our iOS 17 deployment target.
public enum BrandFont {
    #if os(macOS)
    // The Mac's ramp: explicit sizes from `MacTypeRamp`. macOS gives SwiftUI
    // apps no Dynamic Type, and its text styles are sized for dense Mac UI
    // (body 13 pt, footnote 10 pt) — too small beside Merc's replies.
    // One ramp, in one place, keeps the whole window on one scale.
    public static let largeTitle = Font.system(size: MacTypeRamp.largeTitle, weight: .bold)
    public static let title = Font.system(size: MacTypeRamp.title, weight: .bold)
    public static let subheading = Font.system(size: MacTypeRamp.subheading, weight: .semibold)
    public static let body = Font.system(size: MacTypeRamp.body, weight: .regular)
    public static let bodyEmphasized = Font.system(size: MacTypeRamp.body, weight: .semibold)
    public static let caption = Font.system(size: MacTypeRamp.caption, weight: .regular)
    public static let mono = Font.system(size: MacTypeRamp.caption, weight: .regular, design: .monospaced)
    #else
    /// Largest display text (onboarding headers, big empty states).
    /// Scales from `.largeTitle`.
    public static let largeTitle = Font.system(.largeTitle, design: .default, weight: .bold)

    /// Screen / section titles. Scales from `.title2`.
    public static let title = Font.system(.title2, design: .default, weight: .bold)

    /// Subheadings and prominent labels. Scales from `.headline`.
    public static let subheading = Font.system(.headline, design: .default, weight: .semibold)

    /// Default reading text for body copy and messages. Scales from `.body`.
    public static let body = Font.system(.body, design: .default, weight: .regular)

    /// Emphasis within body text. Same scaling as `.body`, heavier weight.
    public static let bodyEmphasized = Font.system(.body, design: .default, weight: .semibold)

    /// Supporting text, timestamps, chip labels. Scales from `.footnote`.
    public static let caption = Font.system(.footnote, design: .default, weight: .regular)

    /// Small monospaced, used only for code fences. Scales from `.footnote`.
    public static let mono = Font.system(.footnote, design: .monospaced, weight: .regular)
    #endif
}

/// The white look's type (docs/white-ui/PLAN.md §2.4): the system font in the
/// kit's sizes at the default text size, scaled with Dynamic Type from there.
/// Tracking and line spacing belong to the style, so it is set on the view and
/// not as a `Font`:
///
///     Text(title).brandType(.screenTitle)
///     Text(title).brandType(.screenTitle, night: BrandFont.largeTitle)
///
/// The first is for a view only the white look draws. The second is for one
/// view that serves every look: at night and on the Mac it is exactly
/// `.font(BrandFont.largeTitle)`.
public enum BrandType: CaseIterable, Sendable {
    /// The new mode's name in a handoff: 56, semibold. Stops growing at 72.
    case handoff
    /// Study, Progress, Arcade: 34, medium. Stops growing at 48.
    case screenTitle
    /// The next lesson on Home, a lesson's title: 28, regular. Stops growing
    /// at 48.
    case lessonTitle
    /// A section's title, a question: 22, medium.
    case question
    /// Replies and lesson text: 17, with a line height of 1.5.
    case reading
    /// Answer rows, bubbles, fields: 17.
    case answer
    /// Buttons: 17, medium.
    case button
    /// The host's name beside their face: 14, semibold.
    case hostName
    /// Small labels: 13. Pair it with `BrandColor.label` on white.
    case label

    struct Spec {
        /// Points at the default text size, and the text style it grows with.
        let size: CGFloat
        let style: Font.TextStyle
        let weight: Font.Weight
        /// Shares of the size.
        var tracking: CGFloat = 0
        var lineSpacing: CGFloat = 0
        /// Titles are large already, so they stop growing here.
        var largest: CGFloat = .infinity
    }

    var spec: Spec {
        switch self {
        case .handoff: Spec(size: 56, style: .largeTitle, weight: .semibold, tracking: -0.04, largest: 72)
        case .screenTitle: Spec(size: 34, style: .largeTitle, weight: .medium, tracking: -0.04, largest: 48)
        case .lessonTitle: Spec(size: 28, style: .title, weight: .regular, tracking: -0.03, largest: 48)
        case .question: Spec(size: 22, style: .title2, weight: .medium, tracking: -0.02)
        // SF's own line is about 1.19 of its size.
        case .reading: Spec(size: 17, style: .body, weight: .regular, lineSpacing: 0.31)
        case .answer: Spec(size: 17, style: .body, weight: .regular)
        case .button: Spec(size: 17, style: .body, weight: .medium)
        case .hostName: Spec(size: 14, style: .footnote, weight: .semibold)
        case .label: Spec(size: 13, style: .footnote, weight: .regular)
        }
    }
}

public extension View {
    /// The white look's type, whatever the look here is.
    func brandType(_ type: BrandType) -> some View {
        modifier(BrandTypeStyle(type))
    }

    /// The white look's type on white, and `font` alone at night and on the
    /// Mac.
    @ViewBuilder func brandType(_ type: BrandType, night font: Font) -> some View {
        #if os(iOS)
        modifier(BrandTypeByLook(type: type, night: font))
        #else
        self.font(font)
        #endif
    }
}

private struct BrandTypeStyle: ViewModifier {
    private let spec: BrandType.Spec
    @ScaledMetric private var scaled: CGFloat

    init(_ type: BrandType) {
        spec = type.spec
        _scaled = ScaledMetric(wrappedValue: type.spec.size, relativeTo: type.spec.style)
    }

    func body(content: Content) -> some View {
        let size = min(scaled, spec.largest)
        content
            .font(.system(size: size, weight: spec.weight))
            .tracking(size * spec.tracking)
            .lineSpacing(size * spec.lineSpacing)
    }
}

#if os(iOS)
private struct BrandTypeByLook: ViewModifier {
    let type: BrandType
    let night: Font
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content.brandType(type)
        } else {
            content.font(night)
        }
    }
}
#endif

/// The Mac's type sizes, in points: the one place the Mac's text is sized.
/// `BrandFont` (and its rounded companions) read them on macOS;
/// iOS keeps its Dynamic Type text styles.
///
/// Body is 15 pt — between the Mac's 13 pt UI text and the iPhone's 17 pt
/// reading text — and Merc's replies use the same size, so a thread reads as
/// one scale. Captions stay at 12 pt or
/// above: nothing a student has to read is set in the Mac's 10 pt footnote.
public enum MacTypeRamp {
    public static let largeTitle: CGFloat = 28
    public static let title: CGFloat = 22
    /// Prominent numbers (streak counts, XP).
    public static let title3: CGFloat = 18
    public static let subheading: CGFloat = 16
    public static let body: CGFloat = 15
    public static let caption: CGFloat = 12
}

/// Standard spacing scale. Use these instead of raw numbers.
public enum BrandSpacing {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
    public static let xxxl: CGFloat = 48
}

/// Corner radius scale.
public enum BrandRadius {
    public static let sm: CGFloat = 6
    public static let md: CGFloat = 10
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 22
    public static let pill: CGFloat = 999

    // The white look's own shapes.

    /// An answer row, a field.
    public static let answer: CGFloat = 14
    /// A quiet card.
    public static let card: CGFloat = 20
    /// The top of a bottom sheet or a feedback panel.
    public static let sheet: CGFloat = 28
}

/// The white look's fixed sizes.
public enum BrandSize {
    /// The main button's height at the default text size: a pill, `xl` (24)
    /// in from each side. A minimum, so larger text can grow it.
    public static let mainButton: CGFloat = 52
}

// MARK: - The white look's surfaces

public extension View {
    /// A quiet card on white: the host's soft fill, no edge and no shadow. Not
    /// for something to tap, whose edge has to reach 3:1.
    func quietCard(radius: CGFloat = BrandRadius.card) -> some View {
        background(BrandColor.accentSoft, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// A plain card on white: a hairline round the page's own colour. Not for
    /// something to tap either.
    func hairlineCard(radius: CGFloat = BrandRadius.card) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(BrandColor.surface, in: shape)
            .overlay(shape.strokeBorder(BrandColor.border, lineWidth: 1))
    }

    /// Something to tap or type in on white (an answer row, a choice, a
    /// field): a grey edge, or once picked the soft fill and the accent's
    /// edge. Colour isn't enough for a pick, so the row also shows a mark or
    /// has the `isSelected` trait. `style`: `.circular` for a pill, whose ends
    /// `.continuous` would flatten.
    func controlSurface(isSelected: Bool = false, radius: CGFloat = BrandRadius.answer,
                        style: RoundedCornerStyle = .continuous) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: style)
        return background(isSelected ? BrandColor.accentSoft : BrandColor.surface, in: shape)
            .overlay(shape.strokeBorder(isSelected ? BrandColor.accentText : BrandColor.controlEdge,
                                        lineWidth: isSelected ? 1.5 : 1))
    }
}

/// How everything tappable on white answers a press: 0.96 of its size, and
/// back in 0.15 seconds. Still under Reduce Motion, where the label dims
/// instead. The label brings its own shape and at least 44 points.
public struct BrandPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: Motion.Duration.fast), value: configuration.isPressed)
    }
}
