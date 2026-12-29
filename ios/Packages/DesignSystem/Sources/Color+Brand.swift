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
/// - On the Mac the surface and text tokens are Night Studio's own colours
///   (`Night.*`, docs/mac-night-studio/SPEC.md §2.2), which follow the
///   window's appearance (locked to dark) and Increase Contrast.
/// - On the iPhone each token has two sides (`BrandToken`), and the look
///   (`BrandLook`) picks one: the white look's value (`WhitePalette`), or
///   Night's dark value (`BrandNight`). Both have Increase Contrast values.
///   The trait's light/dark style is never read.
///
/// The surface, text and accent tokens follow the front screen's theme
/// (`BrandTheme`): Merc's values, described below, or Luna's or Mars's
/// (`NightTheme`). On white they follow a helper too (`brandHelper(_:)`). On
/// the Mac they are read at draw time, so don't keep one in a constant there.
///
/// Text tokens versus fills: `accent`, `success` and `error` are fill and
/// stroke colours (a bubble, a selected row, a ring). Text and state glyphs
/// drawn in those hues use `accentText`, `successText` and `errorText`,
/// which hold at least 4.5:1 on every surface they sit on (AUD-21;
/// `WhiteContrastTests` pins the white look's, `BrandContrastTests` the
/// iPhone's night look's, `NightContrastTests` the Mac's). On white a fill
/// and its text are one colour, but for Sol: his `accent` is a yellow button
/// and nothing else.
///
/// A tint is `accentWash(_:)`, `successWash(_:)` or `errorWash(_:)`, never
/// `.opacity(_:)` on a token: on white the soft fills are solid, and text on
/// them has little contrast to spare.
public enum BrandColor {
    // MARK: Surface

    #if os(macOS)
    // The Mac reads Night Studio's palette (docs/mac-night-studio/SPEC.md
    // §2.2), so every shared view the Mac hosts takes it without per-view
    // edits. The iPhone's come from `BrandToken` (below).
    public static var background: Color { Night.canvasTop }

    public static var surface: Color { Night.surface }

    public static var surfaceElevated: Color { Night.surfaceRaised }
    #else
    /// The page. White, or the ink canvas at night.
    public static let background = token(.background)

    /// A card. On white it is the page's own colour, so a card needs an edge
    /// (`border`, or `controlEdge` if it can be tapped) or a soft fill.
    public static let surface = token(.surface)

    /// The quiet fill: tracks, chips, code blocks, empty tiles, a disabled
    /// button.
    public static let surfaceElevated = token(.surfaceElevated)
    #endif

    // MARK: Content

    #if os(macOS)
    public static var text: Color { Night.ink }

    public static var textSecondary: Color { Night.ink2 }
    #else
    public static let text = token(.text)

    public static let textSecondary = token(.textSecondary)
    #endif

    /// Small labels, on the page or a white card only: a step lighter than
    /// `textSecondary` on white. At night and on the Mac it is
    /// `textSecondary`.
    #if os(macOS)
    public static var label: Color { textSecondary }
    #else
    public static let label = token(.label)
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
    /// The host's accent: the main button's fill, switches, progress. For text
    /// or a glyph in this hue, use `accentText`; on white also for a stroke, a
    /// selected edge or a focus ring, because Sol's `accent` is too pale.
    public static let accent = token(.accent)

    /// The lighter accent of night's gradients and glows. On white it is
    /// `accent`.
    public static let accentLight = token(.accentLight)

    /// The main button, pressed.
    public static let accentDark = token(.accentDark)

    /// One small mark of the character's own (a starter prompt's edge, the
    /// text cursor): the accent with Merc. On white it is `accentText`.
    public static let spark = token(.spark)
    #endif

    /// The accent for text and state glyphs. On white it is the host's colour;
    /// at night with Merc it is Night's indigo 300 on the ink canvas, so it reads at 4.5:1 or better wherever `accent` text did not
    /// (the check question was 3.95:1 light and 3.53:1 dark).
    #if os(macOS)
    public static var accentText: Color { Night.accentText }
    #else
    public static let accentText = token(.accentText)
    #endif

    /// A label or icon on an `accent` fill: white, or dark brown on Sol's
    /// yellow. Always white at night and on the Mac. (On a `success` or
    /// `error` fill use `.white`: Sol's brown is for his yellow.)
    #if os(macOS)
    public static let onAccent = Color.white
    #else
    public static let onAccent = token(.onAccent)
    #endif

    /// The line round an `accent` button. Only Sol's shows, on white: his
    /// yellow is 1.55:1 on the page. Clear for everyone else.
    #if os(macOS)
    public static let accentButtonEdge = Color.clear
    #else
    public static let accentButtonEdge = token(.accentButtonEdge)
    #endif

    /// The host's soft fill: quiet cards, the picked answer, the current row.
    /// Text on it is `text`, `textSecondary` or the same host's `accentText`,
    /// never at reduced opacity. At night and on the Mac it is the accent at
    /// 12%.
    #if os(macOS)
    public static var accentSoft: Color { accentWash(0.12) }
    #else
    public static let accentSoft = token(.accentSoft)
    #endif

    /// A finished stop on the white learning path, and the line walked so far.
    /// Its check is `accentDark`: white is too pale on it. Drawn on white only;
    /// at night and on the Mac it is `accent`.
    #if os(macOS)
    public static var pathDone: Color { accent }
    #else
    public static let pathDone = token(.pathDone)
    #endif

    /// The lip under a finished stop, 3:1 on the page. At night and on the
    /// Mac it is `accentDark`.
    #if os(macOS)
    public static var pathDoneLip: Color { accentDark }
    #else
    public static let pathDoneLip = token(.pathDoneLip)
    #endif

    // MARK: Tints

    // `opacity` is today's, for the Mac and the night look; the white look
    // ignores it and draws its solid soft fill.

    /// In place of `accent.opacity(_:)` behind text: the host's soft fill on
    /// white.
    public static func accentWash(_ opacity: Double) -> Color {
        #if os(macOS)
        accent.opacity(opacity)
        #else
        tints.color(.accent, opacity)
        #endif
    }

    /// In place of `success.opacity(_:)` behind text: the correct panel's
    /// green on white.
    public static func successWash(_ opacity: Double) -> Color {
        #if os(macOS)
        success.opacity(opacity)
        #else
        tints.color(.success, opacity)
        #endif
    }

    /// In place of `error.opacity(_:)` behind text: the error panel's red on
    /// white.
    public static func errorWash(_ opacity: Double) -> Color {
        #if os(macOS)
        error.opacity(opacity)
        #else
        tints.color(.error, opacity)
        #endif
    }

    /// In place of `accent.opacity(_:)` as a line round something, where a
    /// soft fill would vanish: on white `controlEdge`, or `border` round a
    /// plain card (`isControl: false`).
    public static func accentEdge(_ opacity: Double, isControl: Bool = true) -> Color {
        #if os(macOS)
        accent.opacity(opacity)
        #else
        tints.color(isControl ? .controlEdge : .cardEdge, opacity)
        #endif
    }

    // MARK: Message bubbles

    #if os(macOS)
    public static var userBubbleTop: Color { Night.userBubbleTop }
    public static var userBubbleBottom: Color { Night.userBubbleBottom }
    #else
    public static let userBubbleTop = token(.userBubbleTop)
    public static let userBubbleBottom = token(.userBubbleBottom)
    #endif
    public static var userBubble: Color { userBubbleTop }

    /// The student's words, in their bubble and nowhere else: black on white,
    /// so a label on a button is `onAccent`.
    #if os(macOS)
    public static let userBubbleText = Color.white
    #else
    public static let userBubbleText = token(.userBubbleText)
    #endif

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
    /// The hairline round a card, opaque. On white it is 1.3:1, so it is
    /// never the edge of something to tap: that is `controlEdge`.
    public static let border = token(.border)

    /// A field's example text: dimmer than what is typed over it, and still
    /// 4.5:1 on every surface a field sits on.
    public static let placeholder = token(.placeholder)

    /// Red for fills and strokes. For text or a glyph, use `errorText`.
    public static let error = token(.error)

    /// Red for text and state glyphs (a failed reply's reason, a wrong
    /// answer's mark) and for every destructive button's label. (The system draws its own red in alerts, menus and swipes.)
    public static let errorText = token(.errorText)

    /// Green for fills and strokes. For text or a glyph, use `successText`.
    public static let success = token(.success)

    /// Green for text and state glyphs ("Nailed it!", "Completed", a correct
    /// mark). On white it is the correct button's fill too, with white on it.
    public static let successText = token(.successText)
    #endif

    /// The edge of a control: fields, answer rows, white buttons, empty
    /// tiles. 3:1 or better on white, and only there: on a soft or quiet fill
    /// it falls short. At night and on the Mac it is `border`.
    #if os(macOS)
    public static var controlEdge: Color { border }
    #else
    public static let controlEdge = token(.controlEdge)
    #endif

    /// The correct panel. At night and on the Mac, the green at 18%.
    #if os(macOS)
    public static var successSoft: Color { successWash(0.18) }
    #else
    public static let successSoft = token(.successSoft)
    #endif

    /// The error panel. At night and on the Mac, the red at 15%.
    #if os(macOS)
    public static var errorSoft: Color { errorWash(0.15) }
    #else
    public static let errorSoft = token(.errorSoft)
    #endif

    /// The deep violet at the heart of the brand gradient (#7C3AED) — used for
    /// the Merc halo + accents that must match the mascot's skin tone exactly.
    public static let mercViolet = Color(red: 0x7C / 255, green: 0x3A / 255, blue: 0xED / 255)
}

/// The Night Studio token each `BrandColor` surface and text token reads in
/// the night look: SPEC.md §2.2's mapping. The Mac's branch spells it out
/// with `Night.*`; the iPhone's reads it from here (`BrandToken`). Platform-neutral, so the tests on the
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

    /// The variant the iPhone's night look draws: Night's dark value, or its
    /// increased-contrast dark value under Increase Contrast. Never a light
    /// value, whatever the trait's light/dark style says (a subtree pinned to
    /// `.light`, a preview): the light look is `WhitePalette`'s.
    static func iPhoneVariant(increasedContrast: Bool) -> NightPalette.Variant {
        increasedContrast ? .darkHC : .dark
    }
}

/// The iPhone's fill hues in the night look, as raw sRGB: `BrandColor.accent`
/// (Merc's), `.success` and `.error`, also for computing the tints text sits
/// on (`BrandContrastTests`).
enum BrandPalette {
    static let accent: UInt32 = 0x6366F1
    static let success: UInt32 = 0x22C55E
    static let error: UInt32 = 0xEF4444
}

// MARK: - Brand gradient

/// The Mercurius brand gradient — blue → violet → magenta, taken from the logo.
/// Used on the lesson send button and the progress bar. It follows the front
/// screen's theme (`BrandTheme`). On white it is flat, the host's accent: the
/// white look has no gradients but its floods (`BrandFlood`), night cards and
/// `art`.
public enum BrandGradient {
    #if os(macOS)
    private static var stops: [Color] { Night.gradientStops }
    #else
    private static let stops = BrandToken.gradient.map(BrandColor.token)
    #endif

    /// 135° diagonal — buttons, send circle, mascot skin.
    public static var merc: LinearGradient {
        LinearGradient(colors: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 90° horizontal — progress bars.
    public static var mercHorizontal: LinearGradient {
        LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing)
    }

    /// Merc's blue, violet and magenta on the 135° diagonal, fixed: for a
    /// picture that leaves the app (the lesson share card), which looks the
    /// same whatever the look or the theme.
    public static let art = LinearGradient(colors: NightTheme.gradient.map(\.merc.dark.fixedColor),
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
}

// MARK: - The iPhone's colours

#if canImport(UIKit)
extension BrandColor {
    /// A token as the iPhone draws it: a dynamic colour that reads the look,
    /// the theme, the helper and Increase Contrast from the traits where it is
    /// drawn. The traits' light/dark style is ignored.
    static func token(_ token: BrandToken) -> Color {
        Color(
            UIColor { trait in
                let shade = token.shade(look: trait.brandLook, theme: trait.brandTheme, helper: trait.brandHelper,
                                        increasedContrast: trait.accessibilityContrast == .high)
                return UIColor(
                    red: CGFloat(shade.red),
                    green: CGFloat(shade.green),
                    blue: CGFloat(shade.blue),
                    alpha: CGFloat(shade.alpha)
                )
            }
        )
    }

    fileprivate static let tints = BrandTints()
}

/// The tints, each made once: two dynamic colours are never equal, so a new
/// one in every body would redraw its view for nothing.
private final class BrandTints: @unchecked Sendable {
    enum Kind { case accent, success, error, controlEdge, cardEdge }

    private struct Key: Hashable {
        let kind: Kind
        let opacity: Double
    }

    private let lock = NSLock()
    private var made: [Key: Color] = [:]

    func color(_ kind: Kind, _ opacity: Double) -> Color {
        lock.withLock {
            let key = Key(kind: kind, opacity: opacity)
            if let color = made[key] { return color }
            let color = BrandColor.token(Self.token(kind, opacity))
            made[key] = color
            return color
        }
    }

    private static func token(_ kind: Kind, _ opacity: Double) -> BrandToken {
        switch kind {
        case .accent: return .accentWash(opacity)
        case .success: return .successWash(opacity)
        case .error: return .errorWash(opacity)
        case .controlEdge: return .accentEdge(opacity, isControl: true)
        case .cardEdge: return .accentEdge(opacity, isControl: false)
        }
    }
}
#endif
