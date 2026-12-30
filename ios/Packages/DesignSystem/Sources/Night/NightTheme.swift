import Foundation

/// Every colour token that follows the theme (`BrandTheme`), as raw values:
/// Merc's are Night's own (`NightPalette`), Luna's and Mars's are here.
/// `BrandThemeContrastTests` holds every pair in every theme to the same
/// minimums.
///
/// Where they come from:
/// - **Luna**, from her art (`LunaArt`): her skin #9ED4FF and its shade
///   #7797FF, her hair #2D369F, the gold of her crown #FFE079. #5266CF is
///   halfway from the shade to the hair: white on #7797FF is only 2.7:1.
///   The page and its cards are the skin's blue, taken down to night.
/// - **Mars**, from the website's Daily Debate (debate.css: the plane
///   #42162A, the seam #FF7F50, its text #E8CBCB, #CFA9AC and #FFB596), so
///   the two agree, and from his art (`MarsArt`): the orange #DF5D15 and the
///   brass #ED8626, each mixed into the plane until white reads on it.
///   Orange rather than his cape's red, which is too near a wrong answer's.
enum NightTheme {
    typealias Quad = NightPalette.Quad
    typealias Shade = NightPalette.Shade

    /// The Mac and the night look are dark only: a theme's light values are never drawn.
    private static func night(_ dark: UInt32, _ darkHC: UInt32) -> Quad {
        Quad(light: dark, dark: dark, lightHC: darkHC, darkHC: darkHC)
    }

    private static func fixed(_ merc: UInt32, _ luna: UInt32, _ mars: UInt32) -> Themed<Quad> {
        Themed(merc: Quad(fixed: merc), luna: Quad(fixed: luna), mars: Quad(fixed: mars))
    }

    // MARK: Surfaces

    static let canvasTop = Themed(merc: NightPalette.canvasTop,
                                  luna: night(0x041536, 0x020B1F), mars: night(0x42162A, 0x1F0A14))
    static let canvasBottom = Themed(merc: NightPalette.canvasBottom,
                                     luna: night(0x020B1F, 0x020B1F), mars: night(0x2B0D1B, 0x1F0A14))
    static let surface = Themed(merc: NightPalette.surface,
                                luna: night(0x061C46, 0x041536), mars: night(0x4A1930, 0x2B0D1B))
    static let surfaceRaised = Themed(merc: NightPalette.surfaceRaised,
                                      luna: night(0x082256, 0x061C46), mars: night(0x4F1B32, 0x3A1325))
    static let sidebar = Themed(merc: NightPalette.sidebar,
                                luna: night(0x031130, 0x020B1F), mars: night(0x3A1325, 0x1F0A14))
    /// The hairline (white, the same in every theme) flattened over `surface`.
    static let border = Themed(merc: NightPalette.border,
                               luna: night(0x24375C, 0x687386), mars: night(0x603549, 0x806E76))

    // MARK: Text

    static let ink = Themed(merc: NightPalette.ink,
                            luna: night(0xF0F7FF, 0xFFFFFF), mars: night(0xFFF4F0, 0xFFFFFF))
    static let ink2 = Themed(merc: NightPalette.ink2,
                             luna: night(0xB9D2F2, 0xDCE9FA), mars: night(0xE8CBCB, 0xF7E3E0))
    static let ink3 = Themed(merc: NightPalette.ink3,
                             luna: night(0x93B0DA, 0xC2D6F0), mars: night(0xCFA9AC, 0xEBCFCB))
    static let accentText = Themed(merc: NightPalette.accentText,
                                   luna: night(0x9ED4FF, 0xCDE8FF), mars: night(0xFFB596, 0xFFD3BF))

    // MARK: Fills and light

    /// Fills, strokes and the student's own colour: white reads on it.
    static let accent = fixed(0x6366F1, 0x5266CF, 0xC75218)
    static let accentLight = fixed(0x8B5CF6, 0x2370AE, 0xB15F27)
    static let accentDark = fixed(0x4C51BF, 0x2D369F, 0x903920)
    /// The student's bubble, top to bottom. Merc's are `accent` and
    /// `accentLight` a shade deeper: white on those was 4.47 and 4.23:1.
    static let userBubbleTop = fixed(0x6063F0, 0x5266CF, 0xC75218)
    static let userBubbleBottom = fixed(0x8455F0, 0x2370AE, 0xB15F27)
    /// One small mark of the character's own: Luna's gold, Mars's seam.
    static let spark = fixed(0x6366F1, 0xFFE079, 0xFF7F50)
    static let lumen = Themed(merc: NightPalette.lumen,
                              luna: night(0x9ED4FF, 0xCDE8FF), mars: night(0xFFB596, 0xFFD3BF))
    static let prominent = Themed(merc: NightPalette.prominent,
                                  luna: night(0x404EB7, 0x2D369F), mars: night(0xA8441C, 0x903920))
    static let prominentHover = Themed(merc: NightPalette.prominentHover,
                                       luna: night(0x5266CF, 0x404EB7), mars: night(0xB84B1A, 0xA8441C))
    static let prominentPressed = Themed(merc: NightPalette.prominentPressed,
                                         luna: night(0x2D369F, 0x2D369F), mars: night(0x903920, 0x903920))
    static let fieldStroke = Themed(merc: NightPalette.fieldStroke,
                                    luna: field(0x9ED4FF, 0xCDE8FF), mars: field(0xFFB596, 0xFFD3BF))

    private static func field(_ dark: UInt32, _ darkHC: UInt32) -> Quad {
        Quad(light: Shade(dark, alpha: 0.62), dark: Shade(dark, alpha: 0.62), lightHC: Shade(darkHC), darkHC: Shade(darkHC))
    }

    /// The brand gradient's three stops.
    static let gradient: [Themed<Quad>] = [
        fixed(0x3D5AFF, 0x2D369F, 0xA8441C),
        fixed(0x7C3AED, 0x5266CF, 0xC75218),
        fixed(0xB53BE8, 0x2370AE, 0xB15F27),
    ]
}
