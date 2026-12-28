import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Mercurius brand palette — navy / indigo / purple, derived from the
/// Mercurius AI logo.
///
/// Colors are defined as semantic tokens ("accent", "background") so
/// features depend on intent, not appearance.
///
/// Both apps are dark only and wear Night Studio's palette
/// (docs/mac-night-studio/SPEC.md §2.2, docs/ios-night-only/PR.md): the
/// surface and text tokens read `NightPalette`.
/// - On the Mac they are Night's own colours (`Night.*`), which follow the
///   window's appearance (locked to dark) and Increase Contrast.
/// - On the iPhone they are Night's dark values (`BrandNight`), whatever the
///   trait's light/dark style says, and Night's increased-contrast dark
///   values under Increase Contrast.
///
/// The surface, text and accent tokens follow the front screen's theme
/// (`BrandTheme`): Merc's values, described below, or Luna's or Mars's
/// (`NightTheme`). On the Mac they are read at draw time, so don't keep one
/// in a constant there.
///
/// Text tokens versus fills: `accent`, `success` and `error` are fill and
/// stroke colours (a bubble, a selected row, a ring). Text and state glyphs
/// drawn in those hues use `accentText`, `successText` and `errorText`,
/// which hold at least 4.5:1 on every surface they sit on (AUD-21;
/// `BrandContrastTests` pins the iPhone's, `NightContrastTests` the Mac's).
public enum BrandColor {
    // MARK: Surface

    #if os(macOS)
    // The Mac reads Night Studio's palette (docs/mac-night-studio/SPEC.md
    // §2.2), so every shared view the Mac hosts takes it without per-view
    // edits. The iPhone reads the same tokens' dark values (below).
    public static var background: Color { Night.canvasTop }

    public static var surface: Color { Night.surface }

    public static var surfaceElevated: Color { Night.surfaceRaised }
    #else
    // The iPhone is dark only and reads Night's dark values (`BrandNight`):
    // the ink canvas and its lit surfaces.
    public static let background = night(NightTheme.canvasTop)

    public static let surface = night(NightTheme.surface)

    public static let surfaceElevated = night(NightTheme.surfaceRaised)
    #endif

    // MARK: Content

    #if os(macOS)
    public static var text: Color { Night.ink }

    public static var textSecondary: Color { Night.ink2 }
    #else
    public static let text = night(NightTheme.ink)

    public static let textSecondary = night(NightTheme.ink2)
    #endif

    // MARK: Accent

    #if os(macOS)
    /// Indigo — the primary accent for fills, strokes and tints. For text or
    /// a glyph in this hue, use `accentText`.
    public static var accent: Color { Night.accent }

    /// Violet — lighter accent for gradients / highlights.
    public static var accentLight: Color { Night.violet }

    /// Deeper indigo — pressed / active states.
    public static var accentDark: Color { Night.accentDark }

    /// One small mark of the character's own (a starter prompt's edge, the
    /// text cursor): the accent with Merc.
    public static var spark: Color { Night.spark }
    #else
    /// Indigo — the primary accent for fills, strokes and tints. For text or
    /// a glyph in this hue, use `accentText`.
    public static let accent = night(NightTheme.accent)

    /// Violet — lighter accent for gradients / highlights.
    public static let accentLight = night(NightTheme.accentLight)

    /// Deeper indigo — pressed / active states.
    public static let accentDark = night(NightTheme.accentDark)

    /// One small mark of the character's own (a starter prompt's edge, the
    /// text cursor): the accent with Merc.
    public static let spark = night(NightTheme.spark)
    #endif

    /// Indigo for text and state glyphs: Night's indigo 300 on the ink
    /// canvas, so it reads at 4.5:1 or better wherever `accent` text did not
    /// (the check question was 3.95:1 light and 3.53:1 dark).
    #if os(macOS)
    public static var accentText: Color { Night.accentText }
    #else
    public static let accentText = night(NightTheme.accentText)
    #endif

    // MARK: Message bubbles

    #if os(macOS)
    public static var userBubbleTop: Color { Night.userBubbleTop }
    public static var userBubbleBottom: Color { Night.userBubbleBottom }
    #else
    public static let userBubbleTop = night(NightTheme.userBubbleTop)
    public static let userBubbleBottom = night(NightTheme.userBubbleBottom)
    #endif
    public static var userBubble: Color { userBubbleTop }
    public static let userBubbleText = Color.white

    public static var assistantBubble: Color { surfaceElevated }
    public static var assistantBubbleText: Color { text }

    // MARK: Semantic

    #if os(macOS)
    /// Opaque: Night's hairline flattened over a surface.
    public static var border: Color { Night.border }

    /// A field's example text: dimmer than what is typed over it.
    public static var placeholder: Color { Night.ink3 }

    /// Night's red and green fills, adaptive on the Mac.
    public static let error = Night.error

    public static let errorText = Night.errorText

    public static let success = Night.success

    public static let successText = Night.successText
    #else
    /// Night's hairline flattened over a surface (opaque).
    public static let border = night(NightTheme.border)

    /// A field's example text: dimmer than what is typed over it, and still
    /// 4.5:1 on every surface a field sits on.
    public static let placeholder = night(NightTheme.ink3)

    /// Red for fills and strokes. For text or a glyph, use `errorText`.
    public static let error = Color(red: 0xEF / 255, green: 0x44 / 255, blue: 0x44 / 255)

    /// Red for text and state glyphs (a failed reply's reason, a wrong
    /// answer's mark) and for every destructive button's label: Night's red
    /// 300. (The system draws its own red in alerts, menus and swipes.)
    public static let errorText = night(BrandNight.errorText)

    /// Green for fills and strokes. For text or a glyph, use `successText`.
    public static let success = Color(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x5E / 255)

    /// Green for text and state glyphs ("Nailed it!", "Completed", a correct
    /// mark): Night's green on ink.
    public static let successText = night(BrandNight.successText)
    #endif

    /// The deep violet at the heart of the brand gradient (#7C3AED) — used for
    /// the Merc halo + accents that must match the mascot's skin tone exactly.
    public static let mercViolet = Color(red: 0x7C / 255, green: 0x3A / 255, blue: 0xED / 255)
}

/// The Night Studio token each `BrandColor` surface and text token reads:
/// SPEC.md §2.2's mapping. The Mac's branch spells it out with `Night.*`;
/// the iPhone's reads it from here. Platform-neutral, so the tests on the
/// macOS host check the iPhone's values (`BrandContrastTests`).
enum BrandNight {
    static let background = NightPalette.canvasTop
    static let surface = NightPalette.surface
    static let surfaceElevated = NightPalette.surfaceRaised
    static let border = NightPalette.border

    static let text = NightPalette.ink
    static let textSecondary = NightPalette.ink2
    static let placeholder = NightPalette.ink3

    static let accentText = NightPalette.accentText
    static let successText = NightPalette.successText
    static let errorText = NightPalette.errorText

    /// The variant the iPhone draws: Night's dark value, or its
    /// increased-contrast dark value under Increase Contrast. Never a light
    /// value, whatever the trait's light/dark style says (a subtree pinned to
    /// `.light`, a preview): the iPhone app is dark only.
    static func iPhoneVariant(increasedContrast: Bool) -> NightPalette.Variant {
        increasedContrast ? .darkHC : .dark
    }
}

/// The iPhone's fixed fill hues as raw sRGB, for computing the tints text
/// sits on (`BrandContrastTests`): `BrandColor.accent`, `.success` and
/// `.error`, which are the same in every appearance.
enum BrandPalette {
    static let accent: UInt32 = 0x6366F1
    static let success: UInt32 = 0x22C55E
    static let error: UInt32 = 0xEF4444
}

// MARK: - Brand gradient

/// The Mercurius brand gradient — blue → violet → magenta, taken from the logo.
/// Used on the lesson send button and the progress bar. It follows the front
/// screen's theme (`BrandTheme`).
public enum BrandGradient {
    #if os(macOS)
    private static var stops: [Color] { Night.gradientStops }
    #else
    private static let stops = NightTheme.gradient.map(BrandColor.night)
    #endif

    /// 135° diagonal — buttons, send circle, mascot skin.
    public static var merc: LinearGradient {
        LinearGradient(colors: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 90° horizontal — progress bars.
    public static var mercHorizontal: LinearGradient {
        LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing)
    }
}

// MARK: - The iPhone's Night colours

#if canImport(UIKit)
extension BrandColor {
    /// A Night token as the iPhone draws it (`BrandNight.iPhoneVariant`):
    /// dark, or dark with increased contrast. The trait's light/dark style
    /// is ignored.
    fileprivate static func night(_ quad: NightPalette.Quad) -> Color {
        night(Themed(merc: quad, luna: quad, mars: quad))
    }

    /// A token that follows the theme (`BrandThemeTrait`).
    fileprivate static func night(_ themed: Themed<NightPalette.Quad>) -> Color {
        Color(
            UIColor { trait in
                let variant = BrandNight.iPhoneVariant(increasedContrast: trait.accessibilityContrast == .high)
                let shade = themed[trait.brandTheme].shade(variant)
                return UIColor(
                    red: CGFloat(shade.red),
                    green: CGFloat(shade.green),
                    blue: CGFloat(shade.blue),
                    alpha: CGFloat(shade.alpha)
                )
            }
        )
    }
}
#endif
