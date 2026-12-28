import SwiftUI

/// A button styled to the Mercurius brand.
///
/// Three styles:
/// - `.primary` — solid accent, for the main call-to-action on a screen.
/// - `.secondary` — subtle fill, for secondary actions.
/// - `.ghost` — text only with tinted background on press.
///
/// All styles respect Dynamic Type, Reduce Motion, and include a minimum
/// 44x44 hit target per Apple HIG.
///
/// On white (`BrandLook`) it is a pill (`WhiteButtonFace`), or the rounded
/// rectangle where a screen asks for `.brandButtonShape(.classic)`.
public struct BrandButton: View {
    public enum Style {
        case primary
        case secondary
        case ghost
    }

    private let title: String
    private let style: Style
    private let isEnabled: Bool
    private let action: () -> Void

    public init(
        _ title: String,
        style: Style = .primary,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.style = style
        self.isEnabled = isEnabled
        self.action = action
    }

    #if os(macOS)
    /// The crisis view keeps the pre-Night button (palette only).
    @Environment(\.brandButtonClassic) private var classicOnMac
    #else
    @Environment(\.brandLook) private var look
    #endif

    public var body: some View {
        #if os(macOS)
        // Night Studio on the Mac (SPEC.md §3.2): the same title, action and
        // enabled state, drawn as Night's prominent, secondary or text
        // button — unless the view asked for the classic look.
        if classicOnMac {
            Button(action: action) {
                Text(title)
                    .font(BrandFont.bodyEmphasized)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.horizontal, BrandSpacing.lg)
            }
            .buttonStyle(BrandButtonStyle(style: style))
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.5)
        } else {
            switch style {
            case .primary:
                NightPrimaryButton(title, action: action).disabled(!isEnabled)
            case .secondary:
                NightSecondaryButton(title, action: action).disabled(!isEnabled)
            case .ghost:
                NightTextButton(title, action: action).disabled(!isEnabled)
            }
        }
        #else
        Button(action: action) {
            BrandButtonLabel(minHeight: style == .ghost ? 44 : BrandSize.mainButton) {
                Text(title)
            } classic: {
                $0.font(BrandFont.bodyEmphasized)
                    // A title on two lines keeps room above and below.
                    .multilineTextAlignment(.center)
                    .padding(.vertical, BrandSpacing.sm)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.horizontal, BrandSpacing.lg)
            }
        }
        .buttonStyle(BrandButtonStyle(style: style))
        .disabled(!isEnabled)
        // White has a disabled look of its own, which stays readable.
        .opacity(isEnabled || look == .white ? 1 : 0.5)
        #endif
    }
}

#if os(macOS)
private struct BrandButtonClassicKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Mac: `BrandButton` keeps its pre-Night look below this point. The
    /// crisis view sets it: it takes Night's palette and nothing else.
    var brandButtonClassic: Bool {
        get { self[BrandButtonClassicKey.self] }
        set { self[BrandButtonClassicKey.self] = newValue }
    }
}
#endif

/// `BrandButton`'s look for a control that can't be a `BrandButton` (a
/// `ShareLink`), so it matches the BrandButtons beside it: the same fill,
/// pressed state and corner (Night's buttons on the Mac). The caller's label
/// should be `BrandButton.label(_:systemImage:)`.
public struct BrandButtonLook: ButtonStyle {
    private let style: BrandButton.Style

    public init(_ style: BrandButton.Style = .primary) {
        self.style = style
    }

    public func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        switch style {
        case .primary: AnyView(NightPrimaryButtonStyle().makeBody(configuration: configuration))
        case .secondary: AnyView(NightSecondaryButtonStyle().makeBody(configuration: configuration))
        case .ghost: AnyView(NightTextButtonStyle().makeBody(configuration: configuration))
        }
        #else
        BrandButtonStyle(style: style).makeBody(configuration: configuration)
        #endif
    }
}

extension BrandButton {
    /// The label `BrandButton` draws, for use with `BrandButtonLook`.
    @ViewBuilder
    public static func label(_ title: String, systemImage: String? = nil) -> some View {
        #if os(macOS)
        if let systemImage {
            Label(title, systemImage: systemImage)
        } else {
            Text(title)
        }
        #else
        BrandButtonLabel(minHeight: BrandSize.mainButton) {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        } classic: {
            $0.font(BrandFont.bodyEmphasized)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, BrandSpacing.lg)
        }
        #endif
    }
}

private struct BrandButtonStyle: ButtonStyle {
    let style: BrandButton.Style

    func makeBody(configuration: Configuration) -> some View {
        BrandButtonFace(style: style, configuration: configuration)
    }
}

/// What `BrandButtonStyle` draws. A view, so it reads the environment also
/// where `BrandButtonLook` makes the style's body itself.
private struct BrandButtonFace: View {
    let style: BrandButton.Style
    let configuration: ButtonStyleConfiguration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    var body: some View {
        #if os(iOS)
        if look == .white {
            WhiteButtonFace(style: style, isPressed: configuration.isPressed) { configuration.label }
        } else {
            face
        }
        #else
        face
        #endif
    }

    private var face: some View {
        configuration.label
            .foregroundStyle(foreground(pressed: configuration.isPressed))
            .background(background(pressed: configuration.isPressed))
            .clipShape(RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
            .scaleEffect(scale(pressed: configuration.isPressed))
            .animation(reduceMotion ? nil : .interactiveSpring(response: 0.25, dampingFraction: 0.8),
                       value: configuration.isPressed)
    }

    private func scale(pressed: Bool) -> CGFloat {
        guard !reduceMotion else { return 1 }
        return pressed ? 0.97 : 1
    }

    private func foreground(pressed: Bool) -> Color {
        switch style {
        case .primary: return .white
        case .secondary: return BrandColor.text
        case .ghost: return BrandColor.accentText   // text-only: the text token (AUD-21)
        }
    }

    @ViewBuilder
    private func background(pressed: Bool) -> some View {
        switch style {
        case .primary:
            (pressed ? BrandColor.accentDark : BrandColor.accent)
        case .secondary:
            BrandColor.surfaceElevated
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                        .strokeBorder(BrandColor.border, lineWidth: 1)
                )
        case .ghost:
            (pressed ? BrandColor.accent.opacity(0.15) : Color.clear)
        }
    }
}

#if os(iOS)
/// The room and the type of a button's words: the pill's on white, `classic`
/// at night and on a white screen that keeps the old shape.
private struct BrandButtonLabel<Words: View, Classic: View>: View {
    let minHeight: CGFloat
    @ViewBuilder let words: Words
    @ViewBuilder let classic: (Words) -> Classic
    @Environment(\.brandLook) private var look
    @Environment(\.brandButtonShape) private var shape

    var body: some View {
        if look == .white, shape == .standard {
            words.pillLabel(minHeight: minHeight)
        } else {
            classic(words)
        }
    }
}

extension View {
    /// The pill's words: medium, in the middle, with room above and below a
    /// title that takes two lines.
    func pillLabel(minHeight: CGFloat = BrandSize.mainButton) -> some View {
        brandType(.button)
            .multilineTextAlignment(.center)
            .padding(.vertical, BrandSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .padding(.horizontal, BrandSpacing.lg)
    }
}

/// The white look's button, behind `BrandButton`, `BrandButtonLook` and
/// `DuoButton` (docs/white-ui/PLAN.md §2.4): the accent's fill, a white one
/// with a grey edge, or words alone. Pressed it shrinks a little; under Reduce
/// Motion only its colour changes. Disabled it is the quiet fill with grey
/// words: a fade would take them under 4.5:1.
struct WhiteButtonFace<Label: View>: View {
    let style: BrandButton.Style
    let isPressed: Bool
    @ViewBuilder let label: Label

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.brandButtonShape) private var buttonShape

    var body: some View {
        // Half the usual height, not a capsule: at the largest text sizes a
        // capsule's ends would cut into a title of three lines.
        // Round ends for the pill: `.continuous` would flatten them.
        let shape = buttonShape == .classic
            ? RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
            : RoundedRectangle(cornerRadius: BrandSize.mainButton / 2, style: .circular)
        label
            .foregroundStyle(ink)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(edge, lineWidth: 1))
            .contentShape(shape)
            .scaleEffect(isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: Motion.Duration.fast), value: isPressed)
    }

    private var ink: Color {
        guard isEnabled else { return BrandColor.textSecondary }
        switch style {
        case .primary: return BrandColor.onAccent
        case .secondary: return BrandColor.text
        case .ghost: return BrandColor.accentText
        }
    }

    private var fill: Color {
        switch style {
        case .ghost: return isPressed ? BrandColor.accentSoft : .clear
        case _ where !isEnabled: return BrandColor.surfaceElevated
        case .primary: return isPressed ? BrandColor.accentDark : BrandColor.accent
        case .secondary: return isPressed ? BrandColor.surfaceElevated : BrandColor.surface
        }
    }

    private var edge: Color {
        guard isEnabled else { return .clear }
        switch style {
        case .primary: return BrandColor.accentButtonEdge
        case .secondary: return BrandColor.controlEdge
        case .ghost: return .clear
        }
    }
}
#endif
