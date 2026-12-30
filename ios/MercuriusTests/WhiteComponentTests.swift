import Testing
import SwiftUI
import UIKit
@testable import DesignSystem

/// The shared parts as the iPhone draws them in each look. The package tests
/// run on the Mac, which compiles none of the white ones.
@Suite("The shared parts in each look")
@MainActor
struct WhiteComponentTests {
    /// What a view draws, one pixel to a point unless `scale` says more.
    @MainActor
    struct Picture: CustomTestStringConvertible, Equatable {
        let width: Int
        let height: Int
        private let bytes: [UInt8]
        nonisolated var testDescription: String { "a picture" }

        init(_ view: some View, look: BrandLook, width: CGFloat = 200, textSize: DynamicTypeSize = .large,
             scale: CGFloat = 1) throws {
            let renderer = ImageRenderer(content: view.fixedSize(horizontal: false, vertical: true).frame(width: width)
                .background(BrandColor.background).dynamicTypeSize(textSize).brandLook(look))
            renderer.scale = scale
            try self.init(#require(renderer.cgImage))
        }

        init(_ image: CGImage) throws {
            (self.width, self.height) = (image.width, image.height)
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                                                 bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            self.bytes = bytes
        }

        func isNear(_ hex: UInt32, _ x: Int, _ y: Int) -> Bool {
            let at = (y * width + x) * 4
            return [16, 8, 0].enumerated().allSatisfy { abs(Int(bytes[at + $0.offset]) - Int(hex >> $0.element & 0xFF)) <= 3 }
        }

        /// How many pixels are that colour.
        func count(_ hex: UInt32) -> Int {
            (0..<height).reduce(0) { sum, y in sum + (0..<width).count { isNear(hex, $0, y) } }
        }

        func countReds() -> Int {
            var reds = 0
            for at in stride(from: 0, to: bytes.count, by: 4) {
                let others: UInt8 = max(bytes[at + 1], bytes[at + 2])
                if Int(bytes[at]) > Int(others) + 90 { reds += 1 }
            }
            return reds
        }

        func luminance(_ x: Int, _ y: Int) -> Int {
            let at = (y * width + x) * 4
            return bytes[at..<at + 3].reduce(0) { $0 + Int($1) }
        }
    }

    // MARK: Buttons

    /// A corner a radius of 16 fills and the pill's 26 leaves out.
    private static let corner = (x: 6, y: 6)

    @Test("On white the main button is a pill 52 tall in the host's accent, with a label made for it")
    func mainButton() throws {
        for (helper, accent, ink) in [(CastMember?.none, UInt32(0x6D3BE8), UInt32(0xFFFFFF)), (.mina, 0x067A74, 0xFFFFFF),
                                      (.sol, 0xFFC83D, 0x2E1C00)] {
            for button in [AnyView(BrandButton("Start") {}), AnyView(DuoButton("Start") {})] {
                let drawn = try Picture(button.brandHelper(helper), look: .white)
                #expect(drawn.height == 52)
                #expect(drawn.isNear(accent, 30, 26) && drawn.isNear(0xFFFFFF, Self.corner.x, Self.corner.y))
                #expect(drawn.count(ink) > 20, "\(String(describing: helper))'s label")
            }
        }
        // Sol's yellow is too pale for the page by itself.
        let sol = try Picture(BrandButton("Start") {}.brandHelper(.sol), look: .white)
        #expect(sol.isNear(0x8A5200, 100, 0))
    }

    @Test("The second one is white with a grey edge, and words alone take no fill")
    func quieterButtons() throws {
        for button in [AnyView(BrandButton("Later", style: .secondary) {}), AnyView(DuoButton("Later", style: .secondary) {})] {
            let drawn = try Picture(button, look: .white)
            #expect(drawn.height == 52 && drawn.isNear(0xFFFFFF, 30, 26) && drawn.isNear(0x8F8F8F, 100, 0))
        }
        let words = try Picture(BrandButton("Later", style: .ghost) {}, look: .white)
        #expect(words.height == 44 && words.isNear(0xFFFFFF, 30, 22) && words.isNear(0xFFFFFF, 100, 0))
        #expect(words.count(0x6D3BE8) > 20)
    }

    @Test("A button that is off is grey words on the quiet fill, not a faded one, in either shape")
    func disabled() throws {
        for shape in [BrandButtonShape.standard, .classic] {
            for button in [AnyView(BrandButton("Start", isEnabled: false) {}), AnyView(DuoButton("Start", isEnabled: false) {})] {
                let drawn = try Picture(button.brandButtonShape(shape), look: .white)
                #expect(drawn.isNear(0xF1F1F4, 30, 26) && drawn.count(0x555555) > 20 && drawn.count(0x6D3BE8) == 0)
            }
        }
    }

    @Test("A safety screen's button keeps its shape and takes white's colours")
    func classicShape() throws {
        let flat = try Picture(BrandButton("Close") {}.brandButtonShape(.classic), look: .white)
        #expect(flat.height == 44 && flat.isNear(0x6D3BE8, Self.corner.x, Self.corner.y))
        let night = try Picture(DuoButton("Continue") {}, look: .night)
        let plated = try Picture(DuoButton("Continue") {}.brandButtonShape(.classic), look: .white)
        #expect(plated.height == night.height && plated.isNear(0x6D3BE8, 30, 24))
        #expect(plated.isNear(0x4F22BD, 100, plated.height - 2), "the plate under it")
    }

    @Test("Pressed, the pill darkens and shrinks")
    func pressed() throws {
        func drawn(_ isPressed: Bool) throws -> Picture {
            try Picture(WhiteButtonFace(style: .primary, isPressed: isPressed) { Text("Start").pillLabel() }, look: .white)
        }
        let up = try drawn(false), down = try drawn(true)
        #expect(up.isNear(0x6D3BE8, 1, 26) && down.isNear(0x4F22BD, 30, 26))
        // 4% of 200 is 4 points at each side; still under Reduce Motion.
        #expect(down.isNear(0xFFFFFF, 2, 26) != UIAccessibility.isReduceMotionEnabled)
    }

    @Test("At the largest text a long title wraps inside its button")
    func largeText() throws {
        let drawn = try Picture(BrandButton("Practice this again tomorrow") {}, look: .white, width: 280, textSize: .accessibility5)
        #expect(drawn.height > 150)
        // The words are white: outside the accent they would be lost, so none
        // may touch the edge.
        for y in stride(from: 30, to: drawn.height - 30, by: 2) {
            #expect(drawn.isNear(0x6D3BE8, 4, y) && drawn.isNear(0x6D3BE8, 275, y))
        }
    }

    @Test("At night both buttons are what they were")
    func nightButtons() throws {
        let brand = try Picture(BrandButton("Start") {}, look: .night)
        #expect(brand.height == 44 && brand.isNear(0x6366F1, Self.corner.x, Self.corner.y))
        let classic = try Picture(BrandButton("Start") {}.brandButtonShape(.classic), look: .night)
        #expect(classic.count(0x6366F1) == brand.count(0x6366F1))
        let off = try Picture(BrandButton("Start", isEnabled: false) {}, look: .night)
        // Half of the indigo over the canvas.
        #expect(off.isNear(0x373A90, 30, 22))
    }

    // MARK: Help

    @Test("Help keeps Merc's colours and the old button beside any helper")
    func crisis() throws {
        for view in [AnyView(CrisisSupportView(onClose: {})), AnyView(CrisisResourcesCard())] {
            let drawn = try Picture(view.brandHelper(.sol), look: .white, width: 360, scale: 2)
            #expect(drawn.count(0x6D3BE8) > 50)
            #expect(drawn.count(0xFFC83D) == 0 && drawn.count(0x8A5200) == 0)
            #expect(drawn.count(0x8F8F8F) > 4 * 2 * 600, "every link has an edge")
        }
    }

    // MARK: The characters

    @Test("A name is in its own readable colour on white, and in its tint at night")
    func names() throws {
        let label = CastLabel(.mars).brandTheme(.luna)
        let white = try Picture(label, look: .white), night = try Picture(label, look: .night)
        #expect(white.count(0xCF1F43) > 5 && white.count(0xFF9074) == 0)
        #expect(night.count(0xFF9074) > 5)
    }

    @Test("The disc behind a face is that one's soft fill on white")
    func faces() throws {
        for (member, fill) in [(CastMember.mars, UInt32(0xFDECEE)), (.luna, 0xEDF1FF), (.merc, 0xF1ECFE)] {
            let drawn = try Picture(CastBadge(member, size: 80).brandTheme(.mars), look: .white, width: 100)
            #expect(drawn.count(fill) > 100, "\(member)")
        }
    }

    @Test("On white Merc's head fills a disc as large as Mars's, and his toga stays out of it")
    func mercsFace() throws {
        let merc = try Picture(CastBadge(.merc, size: 80), look: .white, width: 120)
        // The disc is 80 across: soft fill just inside its top, page outside it.
        let (x, y) = (merc.width / 2, merc.height / 2)
        #expect(merc.isNear(0xF1ECFE, x, y - 37) && !merc.isNear(0xF1ECFE, x, y - 25))
        #expect(merc.isNear(0xFFFFFF, x - 42, y) && merc.isNear(0xFFFFFF, x + 42, y))
        // Less of the disc is left than half of it.
        #expect(merc.count(0xF1ECFE) < 2_500)
    }

    @Test("Behind Merc there is light at night, and on white a shadow under his feet and nothing else")
    func floorShadow() throws {
        let white = try Picture(MercGlow(height: 200), look: .white, width: 280)
        let soles = 140 + Int(200 * (MercSpec.solesShare - 0.5))
        #expect(white.luminance(140, soles) < 700)
        #expect(white.isNear(0xFFFFFF, 140, 140) && white.isNear(0xFFFFFF, 140, soles - 20) && white.isNear(0xFFFFFF, 140, soles + 20))
        #expect(white.isNear(0xFFFFFF, 140 - 70, soles) && white.isNear(0xFFFFFF, 140 + 70, soles))
        let night = try Picture(MercGlow(height: 200), look: .night, width: 280)
        #expect(night.width == white.width && night.height == white.height)
        #expect(night.luminance(140, 140) > night.luminance(2, 2) + 60)
        // Beside him, over the floor, and the same through the mascot.
        func mascot(_ look: BrandLook, _ emphasis: MercMascot.Emphasis) throws -> Picture {
            try Picture(MercMascot(size: 200, emphasis: emphasis, idleLife: false), look: look, width: 280)
        }
        #expect(try mascot(.night, .softGlow).luminance(225, 90) > mascot(.night, .none).luminance(225, 90) + 20)
        #expect(try mascot(.white, .softGlow).luminance(190, 197) < mascot(.white, .none).luminance(190, 197) - 10)
        let head = try Picture(MercMascot(size: 100, presentation: .bust, emphasis: .softGlow, idleLife: false), look: .white)
        #expect(head.isNear(0xFFFFFF, 20, 98))
    }

    @Test("On white Merc has one shadow: with a floor behind him his drawing leaves its own out")
    func oneShadow() throws {
        // In the small shadow, left of his feet and above the wide one's reach.
        func drawn(_ look: BrandLook, _ emphasis: MercMascot.Emphasis) throws -> Picture {
            try Picture(MercMascot(size: 360, emphasis: emphasis, idleLife: false), look: look, width: 400, scale: 2)
        }
        func at(_ picture: Picture) -> Int { picture.luminance(picture.width / 2, Int(0.923 * 720)) }
        let own = try drawn(.white, .none), floor = try drawn(.white, .softGlow)
        #expect(at(own) < at(floor) - 10, "only his own is that high up between his feet")
        // The Live Activity, the share picture and the notification draw him
        // plainly, and at night nothing changes with a glow behind him.
        let plain = try Picture(Merc(ambient: false), look: .white, scale: 2)
        let told = try Picture(Merc(ambient: false).environment(\.mercHasFloor, true), look: .white, scale: 2)
        let night = try Picture(Merc(ambient: false), look: .night, scale: 2)
        let toldAtNight = try Picture(Merc(ambient: false).environment(\.mercHasFloor, true), look: .night, scale: 2)
        #expect(plain != told && night == toldAtNight)
    }

    // MARK: Apple's own controls

    /// A view in a window of its own: `ImageRenderer` draws no UIKit.
    private static func inWindow<Value>(_ view: some View, look: BrandLook, _ read: (UIWindow) throws -> Value) async throws -> Value {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = look == .white ? .light : .dark
        window.rootViewController = UIHostingController(rootView: ZStack {
            BrandColor.background.ignoresSafeArea()
            view
        }.brandLook(look))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        return try read(window)
    }

    private static func views<Kind: UIView>(_ kind: Kind.Type, in view: UIView) -> [Kind] {
        ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { views(kind, in: $0) }
    }

    /// What is on the screen of a window, two pixels to a point.
    private static func picture(of window: UIWindow) throws -> Picture {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return try Picture(try #require(image.cgImage))
    }

    /// Where a colour is in a window, in points.
    private static func bounds(of hex: UInt32, in window: UIWindow) throws -> CGRect? {
        let picture = try picture(of: window)
        var found: CGRect?
        for y in 0..<picture.height {
            for x in 0..<picture.width where picture.isNear(hex, x, y) {
                let dot = CGRect(x: Double(x) / 2, y: Double(y) / 2, width: 0.5, height: 0.5)
                found = found.map { $0.union(dot) } ?? dot
            }
        }
        return found
    }

    @Test("A switch that is off has a 3:1 line just round its track on white, and none on or at night",
          arguments: [LayoutDirection.leftToRight, .rightToLeft])
    func switchEdge(direction: LayoutDirection) async throws {
        func edge(_ isOn: Bool, _ look: BrandLook) async throws -> (line: CGRect?, track: CGRect) {
            // Clear words: the edge of a letter is any grey.
            let words = Text("Show progress nudges, a label long enough to take two lines").foregroundStyle(.clear)
            let row = Toggle(isOn: .constant(isOn)) { words }
                .tint(BrandColor.accent).brandSwitch().padding(24).environment(\.layoutDirection, direction)
            return try await Self.inWindow(row, look: look) { window in
                let found = Self.views(UISwitch.self, in: window)
                #expect(found.count == 1)
                let control = try #require(found.first)
                return (try Self.bounds(of: 0x8F8F8F, in: window), control.convert(control.bounds, to: window))
            }
        }
        let off = try await edge(false, .white)
        let line = try #require(off.line), want = off.track.insetBy(dx: -1, dy: -1)
        for (got, side) in [(line.minX, want.minX), (line.maxX, want.maxX), (line.minY, want.minY), (line.maxY, want.maxY)] {
            #expect(abs(got - side) <= 0.75, "\(line) round \(off.track)")
        }
        #expect(try await edge(true, .white).line == nil)
        #expect(try await edge(false, .night).line == nil)
    }

    @Test("The buttons of an alert are in the page's text colour on white, and Delete stays Apple's red")
    func promptButtons() async throws {
        /// Pixels in the accent, and in a red.
        func words(_ look: BrandLook, isShared: Bool) async throws -> (accent: Int, red: Int) {
            @ViewBuilder var asks: some View {
                Button("Keep", role: .cancel) {}
                Button("Delete", role: .destructive) {}
            }
            let page = Color.clear
            let view = isShared
                ? AnyView(page.brandPrompts { $0.alert("Sure?", isPresented: .constant(true)) { asks } })
                : AnyView(page.alert("Sure?", isPresented: .constant(true)) { asks })
            return try await Self.inWindow(view.tint(BrandAppearance.tint), look: look) { window in
                let drawn = try Self.picture(of: window)
                return (drawn.count(look == .white ? 0x6D3BE8 : 0xA5B4FC), drawn.countReds())
            }
        }
        let shared = try await words(.white, isShared: true), plain = try await words(.white, isShared: false)
        #expect(shared.accent == 0 && plain.accent > 20, "\(shared), \(plain)")
        #expect(shared.red == plain.red && plain.red > 20, "\(shared), \(plain)")
        let night = try await words(.night, isShared: true), old = try await words(.night, isShared: false)
        #expect(night == old && old.accent > 20, "\(night), \(old)")
    }

    // MARK: First Light

    @Test("First Light's words are light on its night in the white app, and it goes into a white page")
    func firstLight() throws {
        let page = FirstLightPage(screen: CGSize(width: 390, height: 844), room: CGRect(x: 0, y: 59, width: 390, height: 751),
                                  words: 20, header: nil)
        func drawn(_ time: TimeInterval, _ look: BrandLook) throws -> Picture {
            try Picture(FirstLightPicture(page: page, time: time) { Text("Get the answer.").foregroundStyle(BrandColor.text) },
                              look: look, width: 390)
        }
        let white = try drawn(6.6, .white), night = try drawn(6.6, .night)
        #expect(abs(white.count(0xF1F2FF) - night.count(0xF1F2FF)) < 20 && white.count(0xF1F2FF) > 400)
        #expect(white.count(0x000000) == night.count(0x000000))
        let page0 = try drawn(7.5, .white), page1 = try drawn(7.5, .night)
        #expect(page0.isNear(0xFFFFFF, 20, 300) && page1.isNear(0x0B0E2E, 20, 300))
    }
}
