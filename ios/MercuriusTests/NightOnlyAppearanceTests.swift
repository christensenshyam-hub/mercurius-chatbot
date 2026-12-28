import Testing
import SwiftUI
import UIKit
@testable import ChatFeature
@testable import DesignSystem
import NetworkingKit

/// The iPhone is dark only and wears Night Studio's palette, the Mac's
/// (docs/ios-night-only/PR.md). These run in the app on the simulator, so
/// they check what iOS actually resolves; `BrandContrastTests` (DesignSystem,
/// `swift test`) checks the same values' contrast on the macOS host.
@Suite("The iPhone is dark only, in Night Studio's palette")
@MainActor
struct NightOnlyAppearanceTests {

    @Test("Info.plist locks the app to Dark: the launch, alerts, the keyboard and the system's sheets")
    func infoPlistIsDark() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "UIUserInterfaceStyle") as? String == "Dark")
    }

    @Test("Every scene root applies the dark scheme")
    func schemeIsDark() {
        #expect(BrandAppearance.colorScheme == .dark)
    }

    /// `color` resolved for a trait collection, as 0xRRGGBB.
    static func hex(_ color: Color, style: UIUserInterfaceStyle,
                    contrast: UIAccessibilityContrast = .normal, theme: BrandTheme? = nil) -> UInt32 {
        var traits = UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceStyle: style),
            UITraitCollection(accessibilityContrast: contrast),
        ])
        if let theme { traits = traits.modifyingTraits { $0[BrandThemeTrait.self] = theme } }
        let resolved = UIColor(color).resolvedColor(with: traits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ c: CGFloat) -> UInt32 { UInt32(max(0, min(255, (c * 255).rounded()))) }
        return (byte(r) << 16) | (byte(g) << 8) | byte(b)
    }

    /// Each token: Night's dark value, and its value under Increase Contrast.
    static let tokens: [(String, Color, UInt32, UInt32)] = [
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

    @Test("BrandColor resolves to Night's dark values, in a light trait as in a dark one")
    func resolvesToNightDark() {
        for (name, color, dark, _) in Self.tokens {
            #expect(Self.hex(color, style: .light) == dark, "\(name), light trait")
            #expect(Self.hex(color, style: .dark) == dark, "\(name), dark trait")
            #expect(Self.hex(color, style: .unspecified) == dark, "\(name), unspecified trait")
        }
    }

    @Test("Under Increase Contrast, BrandColor resolves to Night's increased-contrast dark values")
    func increasedContrast() {
        for (name, color, _, darkHC) in Self.tokens {
            #expect(Self.hex(color, style: .dark, contrast: .high) == darkHC, "\(name)")
            #expect(Self.hex(color, style: .light, contrast: .high) == darkHC, "\(name), light trait")
        }
    }

    @Test("The interface tint (the tab bar's selected item, back and text buttons) is Night's readable indigo")
    func interfaceTint() {
        for style in [UIUserInterfaceStyle.light, .dark, .unspecified] {
            #expect(Self.hex(BrandAppearance.tint, style: style) == 0xA5B4FC, "\(style.rawValue)")
            #expect(Self.hex(BrandAppearance.tint, style: style, contrast: .high) == 0xC7D2FE,
                    "\(style.rawValue), Increase Contrast")
        }
    }

    /// Each token in Luna's and Mars's themes, dark and under Increase Contrast.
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

    @Test("Each mascot's theme gives every token its own value, and the tint with it", arguments: BrandTheme.allCases)
    func themes(_ theme: BrandTheme) {
        for (name, color, token) in Self.themed {
            #expect(Self.hex(color, style: .dark, theme: theme) == token[theme].dark.hex, "\(name)")
            #expect(Self.hex(color, style: .dark, contrast: .high, theme: theme) == token[theme].darkHC.hex, "\(name), Increase Contrast")
        }
        #expect(Self.hex(BrandAppearance.tint, style: .dark, theme: theme) == NightTheme.accentText[theme].dark.hex)
        // A colour with a meaning is the same in every theme.
        for color in [BrandColor.success, BrandColor.error, BrandColor.successText, BrandColor.errorText,
                      BrandColor.xpGold, BrandColor.streakFlame] {
            #expect(Self.hex(color, style: .dark, theme: theme) == Self.hex(color, style: .dark))
        }
    }

    /// A quiz that never comes: the sheet stays on its waiting page, whose
    /// words are narrower than the screen.
    private struct NoQuiz: ToolsProviding {
        func generateQuiz(sessionId: String) async throws -> Quiz { throw CancellationError() }
        func generateReportCard(sessionId: String) async throws -> ReportCard { throw CancellationError() }
    }

    @Test("The quiz sheet's page is the theme's colour from side to side")
    func quizFillsItsSheet() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 700)
        let model = QuizViewModel(tools: NoQuiz(), sessionIdProvider: { "test" })
        window.rootViewController = UIHostingController(rootView: QuizView(model: model, dismissAction: {}).brandTheme(.luna))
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
        let page = NightTheme.canvasTop.luna.dark.hex
        for x in [3, 40, 196, 352, 389] {
            let at = (560 * 393 + x) * 4
            for (channel, shift) in [(0, 16), (1, 8), (2, 0)] {
                #expect(abs(Int(bytes[at + channel]) - Int(page >> UInt32(shift) & 0xFF)) <= 2, "x \(x)")
            }
        }
    }

    @Test("The fixed brand hues stay fixed")
    func fixedHues() {
        #expect(Self.hex(BrandColor.accent, style: .dark) == 0x6366F1)
        #expect(Self.hex(BrandColor.success, style: .dark) == 0x22C55E)
        #expect(Self.hex(BrandColor.error, style: .dark) == 0xEF4444)
        #expect(Self.hex(BrandColor.mercViolet, style: .light) == 0x7C3AED)
    }
}
