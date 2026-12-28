import SwiftUI

/// The night, the planet and the sun coming up behind it. Each layer is drawn
/// once; from then on it only moves, turns and fades.
struct FirstLightSky: View {
    let stage: FirstLightStage
    let time: Double

    private typealias Sky = FirstLightNight

    var body: some View {
        let t = time, k = stage.sky.scale
        let drift = 1 - exp(-0.63 * t)
        let rise = FirstLight.ramp(t, 0.02, 2.42)
        let strength = 0.56 + 0.32 * rise + 0.34 * FirstLight.pulse(t, 0.08, 0.66, 0.74, 1.94)
        // The planet's middle and top, and the place on its edge where the
        // sun is.
        let x = 83 + 28 * drift, top = 633 + 29 * drift + 1.1 * t, sun = 53 + 23 * rise
        let sunY = Sky.rim(sun, planet: x, top: top), angle = asin((sun - x) / Sky.radius)
        ZStack(alignment: .topLeading) {
            FirstLightSkyLayer(kind: .air, stage: stage).equatable().offset(y: 8 * drift * k)
            ForEach(0..<3, id: \.self) { i in
                let speed = Sky.speeds[i]
                FirstLightSkyLayer(kind: .stars(i), stage: stage).equatable()
                    .scaleEffect(1 + 0.055 * speed * drift, anchor: FirstLightSkyLayer.anchor(195, 310, stage))
                    .offset(x: speed * (10 * drift + 0.5 * t) * k, y: speed * (27 * drift + 1.14 * t) * k)
                    .opacity(0.8 + 0.2 * sin(2.45 * t + 2.1 * Double(i)))
            }
            FirstLightSkyLayer(kind: .halo, stage: stage).equatable()
                .offset(x: (x - 83) * k, y: (top - 633) * k)
            glow(.sunBehind, x: sun, y: sunY, angle: angle).opacity(strength)
            glow(.sun, x: sun - sin(angle) * (9 - 6 * rise), y: sunY + cos(angle) * (9 - 6 * rise), angle: 0, scale: strength)
            FirstLightSkyLayer(kind: .planet, stage: stage).equatable()
                .rotationEffect(.radians(-(58 * drift + 0.88 * t) / Sky.radius), anchor: FirstLightSkyLayer.anchor(83, 633 + Sky.radius, stage))
                .offset(x: (x - 83) * k, y: (top - 633) * k)
            glow(.sunInFront, x: sun, y: sunY, angle: angle).opacity(strength)
        }
        .frame(width: stage.size.width, height: stage.size.height, alignment: .topLeading)
        .clipped()
        .accessibilityHidden(true)
    }

    /// A light about its own middle.
    private func glow(_ light: FirstLightGlow.Light, x: Double, y: Double, angle: Double, scale: Double = 1) -> some View {
        FirstLightGlow(light: light, scale: stage.sky.scale).equatable()
            .scaleEffect(scale)
            .rotationEffect(.radians(angle))
            .position(x: x * stage.sky.scale, y: stage.sky.top + y * stage.sky.scale)
    }
}

/// The same numbers the design draws from.
enum FirstLightNight {
    static let radius = 754.0
    /// How near each third of the stars is, by how fast it goes by.
    static let speeds = [0.21, 0.4, 0.85]

    /// How high the planet's edge is at `x`.
    static func rim(_ x: Double, planet: Double = 83, top: Double = 633) -> Double {
        top + radius - (radius * radius - (x - planet) * (x - planet)).squareRoot()
    }

    struct Star: Equatable, Sendable {
        var x: Double, y: Double, radius: Double, opacity: Double
        var hue: UInt
        var speed: Double
    }

    /// The same sky every time.
    struct Chance {
        private var seed = 478
        mutating func next() -> Double {
            seed = seed * 16807 % 2147483647
            return Double(seed) / 2147483647
        }
    }

    static let stars: [Star] = {
        var chance = Chance()
        return (0..<240).compactMap { i in
            let x = chance.next() * 432 - 22, y = chance.next() * 717, k = chance.next()
            var a = (0.34 + 0.4 * chance.next()) * 0.95
            // Dim where the words will be, and none near the horizon.
            a *= 1 - 0.82 * FirstLight.pulse(x, 20, 64, 308, 370) * FirstLight.pulse(y, 404, 447, 575, 590)
            a *= 1 - FirstLight.ramp(y, 550, 713)
            guard y < rim(x) - 2 else { return nil }
            return Star(x: x, y: y, radius: 0.23 + 0.68 * k * k + (i % 42 == 0 ? 0.36 : 0), opacity: a,
                        hue: i % 8 == 0 ? 0xFFECC4 : i % 3 == 0 ? 0x96B4FF : 0xF0F4FF, speed: 0.16 + 0.95 * k * k)
        }
    }()

    /// The few that have points.
    static let bright: [(x: Double, y: Double, size: Double)] = [
        (52, 216, 3.6), (291, 133, 2.7), (329, 402, 3.9), (256, 565, 2.5), (95, 107, 2.5), (130, 174, 2.4), (353, 285, 1.7),
        (40, 444, 2.8), (155, 585, 2.6), (230, 250, 1.8), (308, 99, 1.9),
    ]
}

/// One layer as wide as the screen, with some to spare for its way.
private struct FirstLightSkyLayer: View, Equatable {
    enum Kind: Equatable { case air, stars(Int), halo, planet }
    let kind: Kind
    let stage: FirstLightStage

    /// Beyond the screen on every side, in the design's points.
    private static let spare = 76.0

    /// A place of the design, in the unit space of a layer.
    static func anchor(_ x: Double, _ y: Double, _ stage: FirstLightStage) -> UnitPoint {
        let k = stage.sky.scale, spare = spare * k
        return UnitPoint(x: (x * k + spare) / (stage.size.width + 2 * spare),
                         y: (stage.sky.top + y * k + spare) / (stage.size.height + 2 * spare))
    }

    var body: some View {
        let k = stage.sky.scale, spare = Self.spare * k
        Canvas { context, _ in
            var pen = CastPen(context)
            pen.move(spare, spare + stage.sky.top)
            pen.scale(k, k)
            switch kind {
            case .air: air(pen)
            case .stars(let i): stars(pen, i)
            case .halo: halo(pen)
            case .planet: planet(pen)
            }
        }
        .frame(width: stage.size.width + 2 * spare, height: stage.size.height + 2 * spare)
        .offset(x: -spare, y: -spare)
        .frame(width: stage.size.width, height: stage.size.height, alignment: .topLeading)
    }

    /// All of the layer, in the design's points.
    private var all: Path {
        let k = stage.sky.scale
        return Path(CGRect(x: -Self.spare, y: -stage.sky.top / k - Self.spare,
                           width: stage.size.width / k + 2 * Self.spare, height: stage.size.height / k + 2 * Self.spare))
    }

    private func air(_ pen: CastPen) {
        pen.fill(all, .linearGradient(Gradient(stops: [
            .init(color: Color(hex: 0x060821), location: 0), .init(color: Color(hex: 0x11113E), location: 0.25),
            .init(color: Color(hex: 0x111340), location: 0.62), .init(color: Color(hex: 0x191B4B), location: 0.8),
            .init(color: Color(hex: 0x080D26), location: 1),
        ]), startPoint: .zero, endPoint: CGPoint(x: 160, y: 870)))
        pen.glow(201, 316, 255, 263, 0x4E32B9, 0.45)
        pen.glow(66, 246, 178, 237, 0x234BB6, 0.18)
        pen.glow(337, 378, 163, 232, 0x741EB9, 0.13)
        pen.glow(87, 685, 390, 170, 0x355CE2, 0.28)
    }

    private func stars(_ pen: CastPen, _ group: Int) {
        func isHere(_ speed: Double) -> Bool { (speed < 0.27 ? 0 : speed < 0.58 ? 1 : 2) == group }
        for star in FirstLightNight.stars where isHere(star.speed) {
            if star.radius > 0.83 { pen.glow(star.x, star.y, 3.8, 3.8, 0x89AAFF, 0.23 * star.opacity) }
            pen.oval(star.x, star.y, star.radius, star.radius, CastPen.color(star.hue, star.opacity))
        }
        for star in FirstLightNight.bright where isHere(star.size * 0.18) {
            pen.glow(star.x, star.y, star.size * 3, star.size * 3, 0x8CA5FF, 0.2)
            pen.star(star.x, star.y, star.size, 0xD8E2FF, 0.92, turned: -0.16)
        }
    }

    /// A ring of light about the planet's middle: how far from its edge, and
    /// what it is there.
    private func disk(_ pen: CastPen, _ outer: Double, _ stops: [(Double, UInt, Double)]) {
        let r = FirstLightNight.radius, size = r + outer
        let middle = CGPoint(x: 83, y: 633 + r)
        pen.fill(Path(ellipseIn: CGRect(x: middle.x - size, y: middle.y - size, width: size * 2, height: size * 2)), .radialGradient(
            Gradient(stops: stops.map { .init(color: Color(hex: $0.1).opacity($0.2), location: ($0.0 + r) / size) }),
            center: middle, startRadius: 0, endRadius: size))
    }

    private func halo(_ pen: CastPen) {
        disk(pen, 151, [(-754, 0x1E48E8, 1), (-28, 0x4267ED, 1), (-7, 0x619EFF, 1), (-2, 0x89C9FF, 1), (-0.4, 0xF5F0FF, 1), (0.5, 0xE6D9FF, 1),
                        (2, 0xB4ACFF, 1), (7, 0x654CFF, 1), (19, 0x583CEA, 0.67), (47, 0x6530CE, 0.32), (91, 0x322AAB, 0.133), (151, 0x294EC3, 0)])
    }

    private func planet(_ pen: CastPen) {
        disk(pen, 0, [(-754, 0x030516, 1), (-190, 0x06071E, 1), (-122, 0x090C2A, 1), (-74, 0x10153E, 1), (-40, 0x1D2864, 1), (-20, 0x2D4594, 1),
                      (-8, 0x4C74DC, 1), (-3, 0x87B5FF, 1), (-0.55, 0xC6E4FF, 1), (0, 0xF4F8FF, 1)])
        var pen = pen
        let r = FirstLightNight.radius
        pen.context.clip(to: Path(ellipseIn: CGRect(x: 83 - r, y: 633, width: r * 2, height: r * 2)))
        var chance = FirstLightNight.Chance()
        for _ in 0..<960 { _ = chance.next() }
        // Thin cloud along the curve.
        for j in 0..<85 {
            let x = chance.next() * 535 - 60, d = pow(chance.next(), 1.68) * 157 + 4, length = 9 + chance.next() * 83
            let wave = 3 + chance.next() * 11, thick = (d / 113 + 1) * (0.2 + 0.92 * chance.next())
            func base(_ x: Double) -> Double { FirstLightNight.rim(x) + d + sin(Double(j) * 4 + x * 0.035) * wave * 0.29 }
            let a = CGPoint(x: x, y: base(x)), b = CGPoint(x: x + length, y: base(x + length)), middle = base(x + length / 2)
            pen.fill(Path {
                $0.move(to: a)
                $0.addQuadCurve(to: b, control: CGPoint(x: x + length / 2, y: middle + thick * 2))
                $0.addQuadCurve(to: a, control: CGPoint(x: x + length / 2, y: middle - thick * 2))
            }, j % 4 == 0 ? CastPen.color(0x131850, 0.22) : CastPen.color(0x849EFA, 0.09))
        }
        // Towns.
        for _ in 0..<13 {
            let x = 52 + chance.next() * 390, depth = 13 + 119 * pow(chance.next(), 1.46), dots = Int(13 + chance.next() * 27)
            let size = 0.32 + depth * 0.0039, slope = chance.next() - 0.6, strength = 0.39 + 0.33 * chance.next()
            pen.glow(x, FirstLightNight.rim(x) + depth, 25, 9, 0xFA9C50, 0.085)
            for n in 0..<dots {
                let far = pow(chance.next(), 1.2), at = x + (chance.next() - 0.5) * 85 * far
                let y = FirstLightNight.rim(at) + depth + (chance.next() - 0.5) * 22 * far + slope * (at - x) * 0.66 + sin((at - x) * 0.18) * 1.5
                let r = size * (0.37 + 0.72 * chance.next())
                pen.oval(at, y, 1.23 * r, 0.74 * r, CastPen.color(n % 4 == 0 ? 0xA1D5FF : 0xFFCD87, strength * (0.38 + 0.62 * chance.next())),
                         turned: (at - 83) * 0.074)
            }
        }
    }
}

/// The sun's light on the planet's edge, with the edge level.
private struct FirstLightGlow: View, Equatable {
    enum Light { case sunBehind, sun, sunInFront }
    let light: Light
    let scale: CGFloat

    private var half: CGSize {
        switch light {
        case .sunBehind: return CGSize(width: 216, height: 150)
        case .sun: return CGSize(width: 18, height: 18)
        case .sunInFront: return CGSize(width: 178, height: 88)
        }
    }

    var body: some View {
        Canvas { context, size in
            var pen = CastPen(context)
            pen.move(size.width / 2, size.height / 2)
            pen.scale(scale, scale)
            switch light {
            case .sunBehind:
                pen.glow(0, 0, 214, 147, 0xF252AC, 0.48)
                pen.glow(0, 1, 186, 76, 0xFF9558, 0.65)
                pen.glow(0, 1, 98, 56, 0xFFB94F, 0.79)
                pen.glow(0, 0, 43, 42, 0xFFDA8D, 0.87)
                pen.glow(0, 0, 166, 8, 0xFFB655, 0.43)
            case .sun:
                pen.oval(0, 0, 16.5, 16.5, CastPen.linear(0, -16.5, 0, 16.5, 0xFFFBDA, 0xFFDF92))
            case .sunInFront:
                pen.saved {
                    let r = FirstLightNight.radius
                    $0.context.clip(to: Path(ellipseIn: CGRect(x: -r, y: 0, width: r * 2, height: r * 2)))
                    $0.glow(0, 0, 175, 85, 0xFF874E, 0.72)
                    $0.glow(0, 0, 88, 34, 0xFCC46C, 0.67)
                }
                pen.glow(0, 0, 68, 18, 0xFFCE77, 0.92)
                pen.glow(0, 0, 103, 3, 0xFFFFD3, 0.82)
                pen.glow(0, 0, 36, 9, 0xFFEFB0, 0.95)
            }
        }
        .frame(width: half.width * 2 * scale, height: half.height * 2 * scale)
    }
}
