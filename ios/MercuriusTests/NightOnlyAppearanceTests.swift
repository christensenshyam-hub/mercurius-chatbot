import Testing
import SwiftUI
import UIKit
@testable import ChatFeature
@testable import DesignSystem
import NetworkingKit

/// The iPhone is white only (docs/white-ui/PLAN.md), and its night look, kept
/// behind `BrandAppearance`'s switch and on the screens that stay dark, wears
/// Night Studio's palette, the Mac's (docs/ios-night-only/PR.md). Each check
/// runs for both. These run in the app on the simulator, so they check what
/// iOS actually resolves; `WhiteContrastTests` and `BrandContrastTests`
/// (DesignSystem, `swift test`) check the same values' contrast on the macOS
/// host.
@Suite("The iPhone has one look whatever the phone's own, and its night look is Night Studio's")
@MainActor
struct NightOnlyAppearanceTests {

    @Test("Info.plist locks the app to Light: the launch, alerts, the keyboard and the system's sheets")
    func infoPlistIsLight() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "UIUserInterfaceStyle") as? String == "Light")
    }

    @Test("Every scene root applies the light scheme, and the app's window has it too")
    func schemeIsLight() throws {
        #expect(BrandAppearance.look == .white)
        #expect(BrandAppearance.colorScheme == .light)
        #expect(BrandAppearance.interfaceStyle == .light)
        let window = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?
            .windows.first { $0.isKeyWindow })
        #expect(window.traitCollection.userInterfaceStyle == .light)
    }

    /// `color` resolved for a trait collection, as 0xRRGGBB.
    static func hex(_ color: Color, look: BrandLook, style: UIUserInterfaceStyle,
                    contrast: UIAccessibilityContrast = .normal, theme: BrandTheme? = nil) -> UInt32 {
        var traits = UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceStyle: style),
            UITraitCollection(accessibilityContrast: contrast),
        ])
        traits = traits.modifyingTraits { $0[BrandLookTrait.self] = look }
        if let theme { traits = traits.modifyingTraits { $0[BrandThemeTrait.self] = theme } }
        let resolved = UIColor(color).resolvedColor(with: traits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ c: CGFloat) -> UInt32 { UInt32(max(0, min(255, (c * 255).rounded()))) }
        return (byte(r) << 16) | (byte(g) << 8) | byte(b)
    }

    /// A token's value, and its value under Increase Contrast.
    typealias Token = (name: String, color: Color, normal: UInt32, increased: UInt32)

    static let whiteTokens: [Token] = [
        ("background", BrandColor.background, 0xFFFFFF, 0xFFFFFF),
        ("surface", BrandColor.surface, 0xFFFFFF, 0xFFFFFF),
        ("surfaceElevated", BrandColor.surfaceElevated, 0xF1F1F4, 0xE4E4EA),
        ("border", BrandColor.border, 0xE0E0E0, 0x8F8F8F),
        ("controlEdge", BrandColor.controlEdge, 0x8F8F8F, 0x555555),
        ("text", BrandColor.text, 0x000000, 0x000000),
        ("textSecondary", BrandColor.textSecondary, 0x555555, 0x333333),
        ("accentText", BrandColor.accentText, 0x6D3BE8, 0x4F22BD),
        ("accentSoft", BrandColor.accentSoft, 0xF1ECFE, 0xF1ECFE),
        ("successText", BrandColor.successText, 0x127A43, 0x0A552D),
        ("errorText", BrandColor.errorText, 0xB91C1C, 0x911A1A),
    ]

    /// Night's dark values.
    static let nightTokens: [Token] = [
        ("background", BrandColor.background, 0x0B0E2E, 0x05071A),
        ("surface", BrandColor.surface, 0x121641, 0x0E1238),
        ("surfaceElevated", BrandColor.surfaceElevated, 0x1A1F52, 0x161B4A),
        ("border", BrandColor.border, 0x2E3258, 0x6E7188),
        ("text", BrandColor.text, 0xF1F2FF, 0xFFFFFF),
        ("textSecondary", BrandColor.textSecondary, 0xB7BDE2, 0xDDE0F7),
        ("accentText", BrandColor.accentText, 0xA5B4FC, 0xC7D2FE),
        ("successText", BrandColor.successText, 0x6EE7A8, 0xA7F3D0),
        ("errorText", BrandColor.errorText, 0xFCA5A5, 0xFECACA),
    ]

    static func tokens(_ look: BrandLook) -> [Token] { look == .white ? whiteTokens : nightTokens }

    @Test("BrandColor resolves to the look's values, whatever the phone's own light or dark", arguments: BrandLook.allCases)
    func resolves(_ look: BrandLook) {
        for token in Self.tokens(look) {
            for style in [UIUserInterfaceStyle.light, .dark, .unspecified] {
                #expect(Self.hex(token.color, look: look, style: style) == token.normal, "\(token.name), style \(style.rawValue)")
            }
        }
    }

    @Test("Under Increase Contrast, BrandColor resolves to the look's increased-contrast values", arguments: BrandLook.allCases)
    func increasedContrast(_ look: BrandLook) {
        for token in Self.tokens(look) {
            for style in [UIUserInterfaceStyle.light, .dark] {
                #expect(Self.hex(token.color, look: look, style: style, contrast: .high) == token.increased,
                        "\(token.name), style \(style.rawValue)")
            }
        }
    }

    @Test("The interface tint (the tab bar's selected item, back and text buttons) is the look's accent for text",
          arguments: BrandLook.allCases)
    func interfaceTint(_ look: BrandLook) {
        let normal: UInt32 = look == .white ? 0x6D3BE8 : 0xA5B4FC
        let increased: UInt32 = look == .white ? 0x4F22BD : 0xC7D2FE
        for style in [UIUserInterfaceStyle.light, .dark, .unspecified] {
            #expect(Self.hex(BrandAppearance.tint, look: look, style: style) == normal, "\(style.rawValue)")
            #expect(Self.hex(BrandAppearance.tint, look: look, style: style, contrast: .high) == increased,
                    "\(style.rawValue), Increase Contrast")
        }
    }

    /// Each token in Luna's and Mars's themes at night, and under Increase Contrast.
    static let themed: [(String, Color, Themed<NightPalette.Quad>)] = [
        ("background", BrandColor.background, NightTheme.canvasTop), ("surface", BrandColor.surface, NightTheme.surface),
        ("surfaceElevated", BrandColor.surfaceElevated, NightTheme.surfaceRaised), ("border", BrandColor.border, NightTheme.border),
        ("text", BrandColor.text, NightTheme.ink), ("textSecondary", BrandColor.textSecondary, NightTheme.ink2),
        ("accentText", BrandColor.accentText, NightTheme.accentText), ("accent", BrandColor.accent, NightTheme.accent),
        ("accentLight", BrandColor.accentLight, NightTheme.accentLight), ("accentDark", BrandColor.accentDark, NightTheme.accentDark),
        ("spark", BrandColor.spark, NightTheme.spark),
        ("the bubble's top", BrandColor.userBubbleTop, NightTheme.userBubbleTop),
        ("the bubble's foot", BrandColor.userBubbleBottom, NightTheme.userBubbleBottom),
    ]

    @Test("At night each mascot's theme gives every token its own value, and the tint with it", arguments: BrandTheme.allCases)
    func nightThemes(_ theme: BrandTheme) {
        for (name, color, token) in Self.themed {
            #expect(Self.hex(color, look: .night, style: .dark, theme: theme) == token[theme].dark.hex, "\(name)")
            #expect(Self.hex(color, look: .night, style: .dark, contrast: .high, theme: theme) == token[theme].darkHC.hex,
                    "\(name), Increase Contrast")
        }
        #expect(Self.hex(BrandAppearance.tint, look: .night, style: .dark, theme: theme) == NightTheme.accentText[theme].dark.hex)
    }

    @Test("On white each mascot's theme changes the accent, its soft fill and the tint, and nothing else",
          arguments: BrandTheme.allCases)
    func whiteThemes(_ theme: BrandTheme) {
        let accent: UInt32, increased: UInt32, soft: UInt32
        switch theme {
        case .merc: (accent, increased, soft) = (0x6D3BE8, 0x4F22BD, 0xF1ECFE)
        case .mars: (accent, increased, soft) = (0xCF1F43, 0x94102B, 0xFDECEE)
        case .luna: (accent, increased, soft) = (0x4F63CC, 0x324294, 0xEDF1FF)
        }
        for color in [BrandColor.accent, BrandColor.accentText, BrandColor.spark, BrandAppearance.tint] {
            #expect(Self.hex(color, look: .white, style: .light, theme: theme) == accent)
            #expect(Self.hex(color, look: .white, style: .light, contrast: .high, theme: theme) == increased)
        }
        for color in [BrandColor.accentSoft, BrandColor.userBubbleTop, BrandColor.userBubbleBottom] {
            #expect(Self.hex(color, look: .white, style: .light, theme: theme) == soft)
        }
        for token in Self.whiteTokens where !token.name.hasPrefix("accent") {
            #expect(Self.hex(token.color, look: .white, style: .light, theme: theme) == token.normal, "\(token.name)")
        }
    }

    @Test("A colour with a meaning is the same in every theme", arguments: BrandLook.allCases)
    func meanings(_ look: BrandLook) {
        for color in [BrandColor.success, BrandColor.error, BrandColor.successText, BrandColor.errorText,
                      BrandColor.xpGold, BrandColor.streakFlame] {
            for theme in BrandTheme.allCases {
                #expect(Self.hex(color, look: look, style: .dark, theme: theme) == Self.hex(color, look: look, style: .dark))
            }
        }
    }

    /// A quiz that never comes: the sheet stays on its waiting page, whose
    /// words are narrower than the screen.
    private struct NoQuiz: ToolsProviding {
        func generateQuiz(sessionId: String) async throws -> Quiz { throw CancellationError() }
        func generateReportCard(sessionId: String) async throws -> ReportCard { throw CancellationError() }
    }

    /// The window has the other look's style, so where the quiz leaves a gap
    /// the system's own page shows, black behind a white quiz and white behind
    /// a night one, and the test finds it.
    @Test("The quiz sheet's page is the theme's colour from side to side", arguments: BrandLook.allCases)
    func quizFillsItsSheet(_ look: BrandLook) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 700)
        let model = QuizViewModel(tools: NoQuiz(), sessionIdProvider: { "test" })
        window.overrideUserInterfaceStyle = look == .white ? .dark : .light
        // Not `.brandLook(_:)`, which would turn the system's page too.
        window.rootViewController = UIHostingController(rootView: QuizView(model: model, dismissAction: {})
            .brandTheme(.luna).environment(\.brandLook, look))
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(500))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let picture = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let image = try #require(picture.cgImage)
        var bytes = [UInt8](repeating: 0, count: 393 * 700 * 4)
        let context = try #require(CGContext(data: &bytes, width: 393, height: 700, bitsPerComponent: 8, bytesPerRow: 393 * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 393, height: 700))
        let page = look == .white ? 0xFFFFFF : NightTheme.canvasTop.luna.dark.hex
        for x in [3, 40, 196, 352, 389] {
            let at = (560 * 393 + x) * 4
            for (channel, shift) in [(0, 16), (1, 8), (2, 0)] {
                #expect(abs(Int(bytes[at + channel]) - Int(page >> UInt32(shift) & 0xFF)) <= 2, "x \(x)")
            }
        }
    }

    private struct Reader: View {
        let read: @MainActor (BrandLook) -> Void
        @Environment(\.brandLook) private var look

        var body: some View { Color.clear.onAppear { read(look) } }
    }

    /// Daily Debate stays dark in the white app, and so do its sheets. A sheet
    /// shows the window's look however the screen under it is set, so this
    /// opens a real one.
    @Test("A sheet over a screen with the other look can have that look too")
    func sheetKeepsTheLook() async throws {
        let other = try #require(BrandLook.allCases.first { $0 != BrandAppearance.look })
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        var looks: [BrandLook] = []
        window.rootViewController = UIHostingController(rootView: Color.clear
            .sheet(isPresented: .constant(true)) { Reader { looks.append($0) }.brandLook(other) }
            .brandLook(other))
        window.isHidden = false
        defer { window.isHidden = true }
        for _ in 0..<50 where looks.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        #expect(looks == [other])
    }

    @Test("The fixed brand hues stay fixed")
    func fixedHues() {
        #expect(Self.hex(BrandColor.accent, look: .night, style: .dark) == 0x6366F1)
        #expect(Self.hex(BrandColor.success, look: .night, style: .dark) == 0x22C55E)
        #expect(Self.hex(BrandColor.error, look: .night, style: .dark) == 0xEF4444)
        #expect(Self.hex(BrandColor.success, look: .white, style: .light) == 0x127A43)
        #expect(Self.hex(BrandColor.error, look: .white, style: .light) == 0xDC2626)
        for look in BrandLook.allCases {
            #expect(Self.hex(BrandColor.mercViolet, look: look, style: .light) == 0x7C3AED)
        }
    }
}
