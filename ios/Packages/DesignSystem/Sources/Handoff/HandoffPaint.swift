import SwiftUI

/// One frame of a handoff, drawn: a canvas, a figure, a canvas, a figure, a
/// canvas. Merc is a view of his own, so he can't be in one with the rest.
struct HandoffPicture: View {
    let stage: HandoffStage
    let frame: HandoffFrame

    var body: some View {
        let paint = HandoffPaint(stage: stage, frame: frame)
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in paint.page(context) }
            merc(frame.leaver)
            Canvas { context, _ in paint.middle(context) }
            merc(frame.arriver)
            Canvas { context, _ in paint.front(context) }
        }
        .frame(width: stage.size.width, height: stage.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func merc(_ figure: HandoffFrame.Figure?) -> some View {
        if let figure, figure.member == .merc {
            HandoffMerc(figure: figure, camera: frame.camera, pivot: stage.ground,
                        drawn: max(stage.leaver, stage.arriver) * 1.1)
        }
    }
}

/// Drawn once, at his largest, and scaled: his size changes on every frame
/// and must not lay him out again.
private struct HandoffMerc: View {
    let figure: HandoffFrame.Figure
    let camera: HandoffFrame.Camera
    let pivot: CGPoint
    let drawn: Double

    var body: some View {
        let art = Double(MercSpec.artHeight(visible: drawn)), k = figure.height / drawn * camera.zoom
        let soles = UnitPoint(x: 0.5, y: MercSpec.solesShare)
        let x = pivot.x + (figure.x - pivot.x) * camera.zoom + camera.x
        let y = pivot.y + (figure.feet - pivot.y) * camera.zoom + camera.y
        Merc(state: .idle, size: art, rig: figure.rig)
            .scaleEffect(x: figure.scaleX * k, y: figure.scaleY * k, anchor: soles)
            .rotationEffect(.degrees(figure.turn), anchor: soles)
            .compositingGroup()
            .shadow(color: CastRim.color(figure.rim), radius: CastRim.radius(height: figure.height))
            // Right before the fade: with anything between the two, his
            // layers show through each other.
            .compositingGroup()
            .opacity(figure.opacity)
            .position(x: x, y: y - art * (Double(MercSpec.solesShare) - 0.5))
    }
}

/// What the scene will need all at once in its loudest moments, drawn before
/// it starts, too small and too faint to see. Drawn for the first time in the
/// middle of the landing, the flood and the host held that very moment up for
/// a quarter of a second.
struct HandoffWarmUp: View {
    let stage: HandoffStage

    var body: some View {
        ZStack {
            ForEach(stage.loudest, id: \.self) { time in
                HandoffPicture(stage: stage, frame: stage.frame(HandoffMoment(time)))
            }
        }
        .scaleEffect(0.02)
        .opacity(0.02)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct HandoffPaint {
    let stage: HandoffStage
    let frame: HandoffFrame

    private static let ink = Color(hex: 0x000000)
    private typealias White = WhitePalette

    private func color(_ hex: UInt32, _ opacity: Double = 1) -> GraphicsContext.Shading { .color(Color(hex: UInt(hex), alpha: opacity)) }

    /// What the camera moves.
    private func moved(_ context: GraphicsContext) -> GraphicsContext {
        var c = context
        let camera = frame.camera, p = stage.ground
        c.translateBy(x: p.x + camera.x, y: p.y + camera.y)
        c.scaleBy(x: camera.zoom, y: camera.zoom)
        c.translateBy(x: -p.x, y: -p.y)
        return c
    }

    // MARK: The three canvases

    func page(_ context: GraphicsContext) {
        if frame.page > 0.001 {
            context.fill(Path(CGRect(origin: .zero, size: stage.size)), with: color(White.page.normal.hex, frame.page))
        }
        let c = moved(context)
        shadow(c, frame.leaverShadow)
        figure(c, frame.leaver)
    }

    func middle(_ context: GraphicsContext) {
        let c = moved(context)
        for ring in frame.rings { mark(c, ring) }
        if let flood = frame.flood {
            var inside = c
            let area = flood.area.path
            inside.clip(to: area)
            self.flood(inside, flood)
            words(inside, .color(BrandFlood(flood.host, increasedContrast: stage.increasedContrast).text))
            // The rest of them, where it isn't.
            var outside = c
            outside.clip(to: area, options: .inverse)
            words(outside, .color(Self.ink))
        } else {
            words(c, .color(Self.ink))
        }
        shadow(c, frame.arriverShadow)
        for mark in frame.behind { self.mark(c, mark) }
        figure(c, frame.arriver)
    }

    func front(_ context: GraphicsContext) {
        let c = moved(context)
        for mark in frame.inFront { self.mark(c, mark) }
        let accent = White.accentText[stage.script.from].shade(increasedContrast: stage.increasedContrast)
        pieces(c, stage.name, stage.name.lettering.pieces.map { _ in frame.name }, .color(accent.fixedColor))
        pieces(c, stage.said, frame.said, .color(Self.ink))
    }

    // MARK: Parts

    private func words(_ c: GraphicsContext, _ paint: GraphicsContext.Shading) {
        pieces(c, stage.title, frame.title, paint)
        pieces(c, stage.line, frame.line, paint)
    }

    private func pieces(_ c: GraphicsContext, _ block: HandoffStage.Block, _ states: [HandoffFrame.Piece], _ paint: GraphicsContext.Shading) {
        for (piece, state) in zip(block.lettering.pieces, states) where state.opacity > 0.001 {
            var c = c
            c.opacity *= min(state.opacity, 1)
            c.translateBy(x: block.origin.x + piece.middle.x + state.x, y: block.origin.y + piece.middle.y + state.y)
            if state.turn != 0 { c.rotate(by: .degrees(state.turn)) }
            if state.scale != 1 { c.scaleBy(x: state.scale, y: state.scale) }
            c.fill(piece.outline, with: paint)
        }
    }

    private func flood(_ context: GraphicsContext, _ flood: HandoffFrame.Flood) {
        var c = context
        c.opacity *= flood.opacity
        let paint = BrandFlood(flood.host, increasedContrast: stage.increasedContrast), m = flood.middle
        // Wider than the screen: the camera moves it.
        let whole = Path(CGRect(origin: .zero, size: stage.size).insetBy(dx: -80, dy: -80))
        c.fill(whole, with: .radialGradient(paint.gradient, center: m, startRadius: 0, endRadius: flood.radius))
        guard flood.rays > 0.001, !stage.increasedContrast else { return }
        c.fill(HandoffRays.path(middle: m, radius: stage.reach(from: m) + 80, turn: flood.turn),
               with: .radialGradient(HandoffRays.gradient(flood.host, strength: flood.rays), center: m, startRadius: 0, endRadius: flood.radius))
    }

    private func shadow(_ c: GraphicsContext, _ shadow: HandoffFrame.Shadow?) {
        guard let shadow, shadow.opacity > 0.003, shadow.width > 1 else { return }
        let w = shadow.width / 2
        var c = c
        c.translateBy(x: shadow.x, y: shadow.y)
        c.scaleBy(x: 1, y: 0.13)
        let dark = Color(hex: 0x140028)
        c.fill(Path(ellipseIn: CGRect(x: -w, y: -w, width: w * 2, height: w * 2)), with: .radialGradient(
            Gradient(stops: [.init(color: dark.opacity(0.2 * shadow.opacity), location: 0), .init(color: dark.opacity(0.17 * shadow.opacity), location: 0.45),
                             .init(color: dark.opacity(0.05 * shadow.opacity), location: 0.8), .init(color: dark.opacity(0), location: 1)]),
            center: .zero, startRadius: 0, endRadius: w))
    }

    /// Everyone but Merc.
    private func figure(_ context: GraphicsContext, _ figure: HandoffFrame.Figure?) {
        guard let figure, figure.member != .merc, figure.opacity > 0.001 else { return }
        func draw(_ c: GraphicsContext) {
            var pen = CastPen(c)
            pen.move(figure.x, figure.feet)
            pen.turn(figure.turn)
            pen.scale(figure.scaleX, figure.scaleY)
            // It starts and ends on white, so the stars round Luna and Sol
            // are the deeper gold throughout.
            pen.cast(figure.member, height: figure.height, pose: figure.pose, isOnWhite: true)
        }
        guard figure.opacity < 0.999 || figure.rim > 0.001 else { return draw(context) }
        // As one: without a layer the parts show through each other.
        var c = context
        c.opacity *= figure.opacity
        if figure.rim > 0.001 { c.addFilter(.shadow(color: CastRim.color(figure.rim), radius: CastRim.radius(height: figure.height))) }
        c.drawLayer { draw($0) }
    }

    func mark(_ c: GraphicsContext, _ mark: HandoffFrame.Mark) {
        switch mark {
        case .star(let p, let radius, let turn, let hex, let opacity):
            CastPen(c).star(p.x, p.y, radius, UInt(hex), opacity, turned: turn)
        case .disc(let p, let r, let hex, let opacity):
            guard r > 0.05, opacity > 0.003 else { return }
            c.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: color(hex, opacity))
        case .glow(let p, let r, let hex, let opacity):
            CastPen(c).glow(p.x, p.y, r, r, UInt(hex), opacity)
        case .ring(let p, let size, let width, let hex, let opacity):
            guard width > 0.05, opacity > 0.003 else { return }
            c.stroke(Path(ellipseIn: CGRect(x: p.x - size.width, y: p.y - size.height, width: size.width * 2, height: size.height * 2)),
                     with: color(hex, opacity), lineWidth: width)
        case .bolt(let tip, let down, let scale, let opacity):
            HandoffBolt.draw(c, tip: tip, down: down, scale: scale, opacity: opacity)
        case .shape(let path, let hex, let opacity):
            c.fill(path, with: color(hex, opacity))
        }
    }
}

/// The slow light in a flood: ten wedges of it, from the character outwards.
enum HandoffRays {
    static let count = 20

    static func path(middle m: CGPoint, radius: Double, turn: Double) -> Path {
        Path { path in
            let step = 2 * Double.pi / Double(count)
            for i in 0..<count {
                let a = Double(i) * step + turn * .pi / 180, b = a + step / 2
                path.move(to: m)
                path.addLine(to: CGPoint(x: m.x + radius * cos(a), y: m.y + radius * sin(a)))
                path.addLine(to: CGPoint(x: m.x + radius * cos(b), y: m.y + radius * sin(b)))
                path.closeSubpath()
            }
        }
    }

    /// The light's own colour, and how much of it there is on the way out:
    /// most round the character, and little where words land.
    static func light(_ host: CastMember) -> UInt32 { WhitePalette.flood[host].center }
    static let falloff: [(at: Double, light: Double)] = [(0, 0.27), (0.4, 0.17), (0.62, 0.075), (1, 0.075)]

    static func gradient(_ host: CastMember, strength: Double) -> Gradient {
        let light = NightPalette.Shade(light(host)).fixedColor
        return Gradient(stops: falloff.map { .init(color: light.opacity($0.light * strength), location: $0.at) })
    }

    static func light(at distance: Double) -> Double {
        for (a, b) in zip(falloff, falloff.dropFirst()) where distance <= b.at {
            return HandoffCurve.mix(a.light, b.light, HandoffCurve.part(distance, a.at, b.at))
        }
        return falloff.last?.light ?? 0
    }
}

/// How dark a flood is where words may land, on a ray of light: `BrandFlood`
/// has the same for the gradient alone.
enum HandoffGround {
    /// How far out, as a share of the radius, the flood's words reach
    /// `contrast` to 1, and keep it from there outwards.
    static func start(_ host: CastMember, contrast: Double) -> Double {
        let flood = WhitePalette.flood[host], words = luminance(channels(flood.text))
        var start = 1.0
        for step in stride(from: 100, through: 0, by: -1) {
            let d = Double(step) / 100, middle = WhitePalette.floodMiddle
            let base = d < middle ? mix(channels(flood.center), channels(flood.middle), d / middle)
                : mix(channels(flood.middle), channels(flood.edge), (d - middle) / (1 - middle))
            let lit = mix(base, channels(HandoffRays.light(host)), HandoffRays.light(at: d))
            let ratios = [base, lit].map { ground -> Double in
                let g = luminance(ground)
                return (max(g, words) + 0.05) / (min(g, words) + 0.05)
            }
            guard ratios.allSatisfy({ $0 >= contrast }) else { return start }
            start = d
        }
        return 0
    }

    /// Worked out once: a stage is made for every size and every seat.
    private static let starts: [CastMember: (title: Double, line: Double)] = Dictionary(uniqueKeysWithValues:
        CastMember.allCases.map { ($0, (start($0, contrast: 3.05), start($0, contrast: 4.55))) })

    static func starts(_ host: CastMember) -> (title: Double, line: Double) { starts[host] ?? (1, 1) }

    private static func channels(_ hex: UInt32) -> [Double] {
        let shade = NightPalette.Shade(hex)
        return [shade.red, shade.green, shade.blue]
    }

    private static func mix(_ a: [Double], _ b: [Double], _ u: Double) -> [Double] { zip(a, b).map { HandoffCurve.mix($0, $1, u) } }

    private static func luminance(_ c: [Double]) -> Double {
        let l = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
    }
}

/// Mars's lightning: a gold zigzag with an orange edge on both sides, wide at
/// the top of the page and one point where it lands.
enum HandoffBolt {
    /// From the tip, in points of the kit's phone, going up its left side and
    /// down its right.
    static let outline: [(Double, Double)] = [(0, 0), (30, -249), (-24, -236), (66, -560), (66, -900), (128, -900), (112, -560), (36, -291), (90, -303)]
    static let tall = 900.0

    static func draw(_ context: GraphicsContext, tip: CGPoint, down: Double, scale: Double, opacity: Double) {
        guard down > 0, opacity > 0.003 else { return }
        func zigzag(_ wide: Double) -> Path {
            Path { path in
                for (i, p) in outline.enumerated() {
                    // Wider about its own middle line, so both edges show.
                    let middle = p.1 * -0.115, x = middle + (p.0 - middle) * wide
                    let q = CGPoint(x: tip.x + x * scale, y: tip.y + p.1 * scale)
                    if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
                }
                path.closeSubpath()
            }
        }
        var c = context
        c.opacity *= opacity
        // What hasn't come down yet isn't there.
        c.clip(to: Path(CGRect(x: tip.x - 1000, y: tip.y - tall * scale, width: 2000, height: max(tip.y - (tip.y - tall * scale), 0) * down)))
        c.fill(zigzag(1.42), with: .color(Color(hex: 0xFF7A3C)))
        c.fill(zigzag(1), with: .color(Color(hex: 0xFFE27A)))
    }
}
