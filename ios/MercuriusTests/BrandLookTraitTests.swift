import Testing
import SwiftUI
import UIKit
@testable import DesignSystem

/// The two looks as iOS resolves and draws them: the package tests run on the
/// Mac, where the traits don't exist (`BrandLookTests`, `WhiteContrastTests`).
@Suite("The look, the helper and the theme on the iPhone")
@MainActor
struct BrandLookTraitTests {
    /// Every public token beside the table it should read.
    static let tokens: [(String, Color, BrandToken)] = [
        ("background", BrandColor.background, .background), ("surface", BrandColor.surface, .surface),
        ("surfaceElevated", BrandColor.surfaceElevated, .surfaceElevated), ("text", BrandColor.text, .text),
        ("textSecondary", BrandColor.textSecondary, .textSecondary), ("label", BrandColor.label, .label),
        ("placeholder", BrandColor.placeholder, .placeholder), ("border", BrandColor.border, .border),
        ("controlEdge", BrandColor.controlEdge, .controlEdge), ("accent", BrandColor.accent, .accent),
        ("accentLight", BrandColor.accentLight, .accentLight), ("accentDark", BrandColor.accentDark, .accentDark),
        ("accentText", BrandColor.accentText, .accentText), ("spark", BrandColor.spark, .spark),
        ("accentSoft", BrandColor.accentSoft, .accentSoft), ("onAccent", BrandColor.onAccent, .onAccent),
        ("accentButtonEdge", BrandColor.accentButtonEdge, .accentButtonEdge),
        ("userBubbleTop", BrandColor.userBubbleTop, .userBubbleTop),
        ("userBubbleBottom", BrandColor.userBubbleBottom, .userBubbleBottom),
        ("userBubbleText", BrandColor.userBubbleText, .userBubbleText),
        ("success", BrandColor.success, .success), ("successText", BrandColor.successText, .successText),
        ("successSoft", BrandColor.successSoft, .successSoft), ("error", BrandColor.error, .error),
        ("errorText", BrandColor.errorText, .errorText), ("errorSoft", BrandColor.errorSoft, .errorSoft),
        ("accentWash", BrandColor.accentWash(0.1), .accentWash(0.1)),
        ("successWash", BrandColor.successWash(0.15), .successWash(0.15)),
        ("errorWash", BrandColor.errorWash(0.15), .errorWash(0.15)),
        ("accentEdge", BrandColor.accentEdge(0.4), .accentEdge(0.4, isControl: true)),
        ("accentEdge, a card's", BrandColor.accentEdge(0.4, isControl: false), .accentEdge(0.4, isControl: false)),
        ("the streak", BrandColor.rewardInk(.streak), .streakInk), ("gold", BrandColor.rewardInk(.gold), .goldInk),
        ("deep gold", BrandColor.rewardInk(.deepGold), .deepGoldInk),
    ]

    struct Drawn: Equatable {
        var hex: UInt32
        var alpha: Int
    }

    private static func drawn(_ color: Color, look: BrandLook, theme: BrandTheme, helper: CastMember?, increased: Bool) -> Drawn {
        let traits = UITraitCollection(accessibilityContrast: increased ? .high : .normal).modifyingTraits {
            $0[BrandLookTrait.self] = look
            $0[BrandThemeTrait.self] = theme
            $0[BrandHelperTrait.self] = helper
        }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ c: CGFloat) -> UInt32 { UInt32(max(0, min(255, (c * 255).rounded()))) }
        return Drawn(hex: byte(r) << 16 | byte(g) << 8 | byte(b), alpha: Int((a * 100).rounded()))
    }

    @Test("Every token resolves to its table's value in each look, theme and contrast, and with each helper")
    func resolves() {
        for (name, color, token) in Self.tokens {
            for look in BrandLook.allCases {
                for theme in BrandTheme.allCases {
                    for helper in [nil, CastMember.mina, .sol] {
                        for increased in [false, true] {
                            let shade = token.shade(look: look, theme: theme, helper: helper, increasedContrast: increased)
                            let expected = Drawn(hex: shade.hex, alpha: Int((shade.alpha * 100).rounded()))
                            let got = Self.drawn(color, look: look, theme: theme, helper: helper, increased: increased)
                            // UIKit keeps no hue for a clear colour.
                            if expected.alpha == 0 { #expect(got.alpha == 0, "\(name)") } else {
                                #expect(got == expected, "\(name), \(look), \(theme), \(String(describing: helper)), \(increased)")
                            }
                        }
                    }
                }
            }
        }
    }

    @Test("With nothing asked for, a colour has the app's own look")
    func ownLook() {
        #expect(UITraitCollection().brandLook == BrandAppearance.look)
        #expect(UITraitCollection().brandHelper == nil)
    }

    /// Reads the look the way a view does, beside the colours it draws in.
    private struct Swatch: View {
        @Environment(\.brandLook) private var look
        @Environment(\.colorScheme) private var scheme
        @Environment(\.brandHost) private var host
        @Environment(\.brandButtonShape) private var shape

        var body: some View {
            VStack(spacing: 0) {
                BrandColor.background
                BrandColor.accentText
                BrandColor.accentWash(0.12)
                flag(look == .white)
                flag(scheme == .light)
                flag(host == .sol)
                flag(shape == .classic)
            }
        }

        private func flag(_ on: Bool) -> some View { on ? Color.green : Color.red }
    }

    @Test("A view that asks for a look, a helper or the classic button gets it, and the view beside it doesn't")
    func drawsBesideEachOther() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 90, height: 140)
        window.rootViewController = UIHostingController(rootView: HStack(spacing: 0) {
            Swatch().brandLook(.night)
            Swatch().brandLook(.white)
            Swatch().brandHelper(.sol).brandButtonShape(.classic).brandLook(.white)
        }.ignoresSafeArea())
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(500))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let picture = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        var bytes = [UInt8](repeating: 0, count: 90 * 140 * 4)
        let image = try #require(picture.cgImage)
        let context = try #require(CGContext(data: &bytes, width: 90, height: 140, bitsPerComponent: 8, bytesPerRow: 90 * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 90, height: 140))
        func pixel(_ column: Int, _ row: Int) -> [Int] {
            let at = ((row * 20 + 10) * 90 + column * 30 + 15) * 4
            return bytes[at..<at + 3].map(Int.init)
        }
        func isNear(_ got: [Int], _ hex: UInt32) -> Bool {
            let want = [Int(hex >> 16 & 0xFF), Int(hex >> 8 & 0xFF), Int(hex & 0xFF)]
            return zip(got, want).allSatisfy { abs($0 - $1) <= 2 }
        }
        #expect(isNear(pixel(0, 0), 0x0B0E2E) && isNear(pixel(1, 0), 0xFFFFFF) && isNear(pixel(2, 0), 0xFFFFFF))
        #expect(isNear(pixel(0, 1), 0xA5B4FC) && isNear(pixel(1, 1), 0x6D3BE8) && isNear(pixel(2, 1), 0x8A5200))
        #expect(isNear(pixel(1, 2), 0xF1ECFE) && isNear(pixel(2, 2), 0xFFF3D1))
        // Look, scheme, helper, button: green means yes.
        func isOn(_ column: Int, _ row: Int) -> Bool { pixel(column, row)[1] > pixel(column, row)[0] }
        #expect((3...6).map { isOn(0, $0) } == [false, false, false, false])
        #expect((3...6).map { isOn(1, $0) } == [true, true, false, false])
        #expect((3...6).map { isOn(2, $0) } == [true, true, true, true])
    }
}
