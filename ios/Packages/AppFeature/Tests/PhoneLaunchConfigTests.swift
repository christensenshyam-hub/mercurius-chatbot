import Foundation
import Testing
@testable import DesignSystem

/// The part of the iPhone's look that is fixed when the app is built: the
/// launch screen, and the style of the system's own sheets. They have to go
/// with `BrandAppearance.iPhoneLook`, or the app opens on the other look's
/// colour. Reads the repo's own files, so it runs when the package is built
/// inside the repo (CI and local).
@Suite("The iPhone's launch goes with its look")
struct PhoneLaunchConfigTests {
    private static let iosDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // AppFeature
        .deletingLastPathComponent()   // Packages
        .deletingLastPathComponent()   // ios

    private static func plist(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: iosDir.appendingPathComponent(path))
        return try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    /// The page as the iPhone draws it in `look`.
    private static func page(_ look: BrandLook) -> UInt32 {
        BrandToken.background.shade(look: look, theme: .merc, helper: nil, increasedContrast: false).hex
    }

    @Test("Info.plist's style is the look's: launch, alerts, the keyboard, the share and print sheets")
    func style() throws {
        let style = try Self.plist("Mercurius/Resources/Info.plist")["UIUserInterfaceStyle"] as? String
        #expect(style == (BrandAppearance.iPhoneLook == .white ? "Light" : "Dark"))
    }

    @Test("The launch screen is the page's colour")
    func launchColour() throws {
        let launch = try #require(try Self.plist("Mercurius/Resources/Info.plist")["UILaunchScreen"] as? [String: Any])
        switch BrandAppearance.iPhoneLook {
        case .white:
            // Nothing named: the system's own background, white in Light.
            #expect(launch.isEmpty, "\(launch)")
            #expect(Self.page(.white) == 0xFFFFFF)
        case .night:
            #expect(launch["UIColorName"] as? String == "LaunchBackground")
            #expect(try Self.launchBackground() == Self.page(.night))
        }
    }

    @Test("The night look's launch colour is still there, for a build that goes back to it")
    func nightLaunchColour() throws {
        #expect(try Self.launchBackground() == Self.page(.night))
    }

    /// The asset catalogue's `LaunchBackground`, as 0xRRGGBB.
    private static func launchBackground() throws -> UInt32 {
        let set = try json("Mercurius/Resources/Assets.xcassets/LaunchBackground.colorset/Contents.json")
        let colors = try #require(set["colors"] as? [[String: Any]])
        #expect(colors.count == 1, "one colour, whatever the phone's own appearance")
        let color = try #require(colors.first?["color"] as? [String: Any])
        let parts = try #require(color["components"] as? [String: String])
        return try ["red", "green", "blue"].reduce(0) { sum, name in
            let hex = try #require(parts[name]?.replacingOccurrences(of: "0x", with: ""))
            return sum << 8 | (try #require(UInt32(hex, radix: 16)))
        }
    }

    private static func json(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: iosDir.appendingPathComponent(path))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("project.yml, which writes the plist, says the same")
    func project() throws {
        let yml = try String(contentsOf: Self.iosDir.appendingPathComponent("project.yml"), encoding: .utf8)
        let styles = yml.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("UIUserInterfaceStyle:") }
        #expect(styles == ["UIUserInterfaceStyle: \(BrandAppearance.iPhoneLook == .white ? "Light" : "Dark")"])
    }

    @Test("The Mac sets its own appearance, and the Live Activity follows the phone: neither plist names a style",
          arguments: ["MercuriusMac/Info.plist", "MercuriusWidgets/Info.plist"])
    func others(path: String) throws {
        let keys = try Self.plist(path).keys
        #expect(!keys.contains("UIUserInterfaceStyle") && !keys.contains("NSRequiresAquaSystemAppearance"))
    }
}
