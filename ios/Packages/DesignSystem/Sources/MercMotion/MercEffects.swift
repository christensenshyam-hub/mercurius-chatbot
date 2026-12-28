import SwiftUI

/// The gold of Merc's belt, for everything drawn around him.
enum MercGold {
    static let light = Color(hex: 0xF3D784)
    static let base = Color(hex: 0xE9C768)
    static let deep = Color(hex: 0xCAA23A)

    /// From `deep` at 0 to nearly white at 1.
    static func glow(_ u: Double) -> Color {
        Color(red: 0.79 + 0.21 * u, green: 0.63 + 0.31 * u, blue: 0.23 + 0.47 * u)
    }
}

/// A laurel round a label: six leaves up each side.
enum MercLaurel {
    static let leafCount = 12

    struct Leaf: Equatable, Sendable {
        var x: CGFloat
        var y: CGFloat
        var size: CGFloat
        /// Degrees; 0 points right.
        var rotation: Double
    }

    /// The width a branch takes beside a label `height` tall. The badge
    /// leaves `room` for it on each side.
    static func branchWidth(height: CGFloat) -> CGFloat { min(height * 0.5, 20) }
    static let room: CGFloat = 24

    /// `rect` is the whole badge, branches included. Left branch bottom to
    /// top, then the right one.
    static func leaves(around rect: CGRect) -> [Leaf] {
        let width = branchWidth(height: rect.height)
        return (0..<leafCount).map { i in
            let left = i < leafCount / 2
            let k = Double(i % (leafCount / 2)) / Double(leafCount / 2 - 1)   // 0 bottom, 1 top
            // The stem bows outward; leaves alternate either side of it.
            let bow = sin((0.12 + 0.8 * k) * .pi)
            let side = i % 2 == 0 ? 1.0 : -1.0
            let fromEdge = width * CGFloat(0.78 - 0.42 * bow - 0.17 * side)
            // Up the stem, tipped out on one side of it and in on the other,
            // and curling in toward the top.
            let tip = side > 0 ? 34 * (1 - k) + 18 : -(26 + 30 * k)
            let up = -90 - tip
            return Leaf(
                x: left ? rect.minX + fromEdge : rect.maxX - fromEdge,
                y: rect.maxY - rect.height * CGFloat(0.16 + 0.72 * k),
                size: min(rect.height * 0.3, width * 0.62),
                rotation: left ? up : -180 - up
            )
        }
    }

    /// The stem of one side, under the leaves.
    static func stem(in rect: CGRect, left: Bool) -> Path {
        let width = branchWidth(height: rect.height)
        return Path { p in
            for step in 0...12 {
                let k = Double(step) / 12
                let bow = sin((0.12 + 0.8 * k) * .pi)
                let fromEdge = width * CGFloat(0.78 - 0.42 * bow)
                let point = CGPoint(x: left ? rect.minX + fromEdge : rect.maxX - fromEdge,
                                    y: rect.maxY - rect.height * CGFloat(0.06 + 0.8 * k))
                if step == 0 { p.move(to: point) } else { p.addLine(to: point) }
            }
        }
    }
}

/// The shapes drawn around Merc. None is part of his body.
enum MercShapes {
    /// A leaf or a loose feather, `size` long, pointing right, about its middle.
    static func leaf(size: CGFloat) -> Path {
        let half = size / 2, belly = size * 0.24
        return Path { p in
            p.move(to: CGPoint(x: -half, y: 0))
            p.addQuadCurve(to: CGPoint(x: half, y: 0), control: CGPoint(x: -half * 0.1, y: -belly * 2))
            p.addQuadCurve(to: CGPoint(x: -half, y: 0), control: CGPoint(x: -half * 0.1, y: belly * 2))
        }
    }

    /// The knot is this much taller than half its width.
    static let knotAspect: CGFloat = 0.8

    /// A cord in an overhand knot, or straight at `pull` 1, in a 1 by 1 box.
    static func knotLine(pull: Double) -> [CGPoint] {
        // In from the left, up round the right-hand loop, under the bottom,
        // up round the left-hand one and out to the right.
        let tied: [(Double, Double)] = [
            (0.02, 0.98), (0.25, 0.80), (0.46, 0.55), (0.72, 0.16), (0.90, 0.10), (0.99, 0.36), (0.80, 0.68),
            (0.50, 0.78),
            (0.20, 0.68), (0.01, 0.36), (0.10, 0.10), (0.28, 0.16), (0.54, 0.55), (0.75, 0.80), (0.98, 0.98),
        ]
        let last = Double(tied.count - 1)
        let points = tied.enumerated().map { i, p in
            (x: p.0 + (Double(i) / last - p.0) * pull, y: p.1 + (0.5 - p.1) * pull)
        }
        func through(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ t: Double) -> Double {
            let first = 2 * b + (c - a) * t
            let second = (2 * a - 5 * b + 4 * c - d) * t * t
            let third = (3 * b - a - 3 * c + d) * t * t * t
            return (first + second + third) / 2
        }
        var line: [CGPoint] = []
        let steps = 8
        for i in 0..<(points.count - 1) {
            let a = points[max(i - 1, 0)], b = points[i], c = points[i + 1], d = points[min(i + 2, points.count - 1)]
            for step in 0..<steps {
                let t = Double(step) / Double(steps)
                line.append(CGPoint(x: through(a.x, b.x, c.x, d.x, t), y: through(a.y, b.y, c.y, d.y, t)))
            }
        }
        if let end = points.last { line.append(CGPoint(x: end.x, y: end.y)) }
        return line
    }

    /// The places along `line` where it goes over itself. A cord in a knot
    /// goes under and over in turn, so these are every second crossing it
    /// meets.
    static func overs(_ line: [CGPoint]) -> [Int] {
        guard line.count > 3 else { return [] }
        func side(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        var met: [Int] = []
        for i in 0..<(line.count - 3) {
            for j in (i + 2)..<(line.count - 1) {
                let a = line[i], b = line[i + 1], c = line[j], d = line[j + 1]
                if side(a, b, c) * side(a, b, d) < 0, side(c, d, a) * side(c, d, b) < 0 { met += [i, j] }
            }
        }
        return met.sorted().enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
    }
}

/// The comet trail, under Merc.
struct MercTrailCanvas: View, Equatable {
    let trail: MercTrail
    var inset: CGFloat = 0

    /// Drawn while there is no trail: a speck too faint to see. The first one
    /// after an install makes the system compile its shaders, which held the
    /// first dash up for 300 ms. This does it before he sets off.
    static let speck = MercTrail(points: [.init(x: 0, y: 0, width: 1, life: 0.03), .init(x: 1, y: 0, width: 1, life: 0.03)])

    var body: some View {
        Canvas { context, _ in
            context.translateBy(x: inset, y: inset)
            let trail = trail.points.count > 1 ? trail : Self.speck
            // A soft glow, then the bright middle.
            draw(trail, in: context, widen: 2.4, opacity: 0.5, blur: 4)
            draw(trail, in: context, widen: 1, opacity: 1, blur: 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// In a layer of its own, each piece replaces what it overlaps, so the
    /// joints between them don't show.
    private func draw(_ trail: MercTrail, in context: GraphicsContext, widen: CGFloat, opacity: Double, blur: CGFloat) {
        var context = context
        if blur > 0 { context.addFilter(.blur(radius: blur)) }
        context.drawLayer { layer in
            layer.blendMode = .copy
            for (a, b) in zip(trail.points, trail.points.dropFirst()) {
                var piece = Path()
                piece.move(to: CGPoint(x: a.x, y: a.y))
                piece.addLine(to: CGPoint(x: b.x, y: b.y))
                layer.stroke(piece, with: .color(MercGold.glow(b.life).opacity(opacity * pow(b.life, 1.3))),
                             style: StrokeStyle(lineWidth: b.width * widen, lineCap: .round))
            }
        }
    }
}

/// The one `Canvas` for everything in front of Merc: sparks, feathers, the
/// checking lens and the knot.
struct MercEffectsCanvas: View, Equatable {
    let particles: [MercParticle]
    let lens: MercFrame.Lens?
    let knot: MercFrame.Knot?
    /// How far this canvas reaches past the frame's origin.
    var inset: CGFloat = 0

    var body: some View {
        Canvas { context, _ in
            context.translateBy(x: inset, y: inset)
            if particles.isEmpty, lens == nil, knot == nil { warmUp(context) }
            for particle in particles { draw(particle, in: context) }
            if let lens { draw(lens: lens, in: context) }
            if let knot { draw(knot: knot, in: context) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// As `MercTrailCanvas.speck`: the first feather and the first knot each
    /// held their move up. One of each, too small and faint to see.
    private func warmUp(_ context: GraphicsContext) {
        var context = context
        context.opacity = 0.01
        Self.fillLeaf(size: 1, in: context)
        context.fill(SparkleStar().path(in: CGRect(x: 0, y: 0, width: 1, height: 1)), with: .color(MercGold.light))
        Self.strokeKnot(in: CGRect(x: 0, y: 0, width: 1, height: 1), pull: 0, context)
    }

    private func draw(_ particle: MercParticle, in context: GraphicsContext) {
        var context = context
        context.opacity = particle.opacity
        let at = CGPoint(x: particle.x, y: particle.y)
        let size = CGFloat(particle.size)
        switch particle.shape {
        case .spark:
            context.translateBy(x: at.x, y: at.y)
            context.rotate(by: .degrees(particle.rotation))
            context.fill(SparkleStar().path(in: CGRect(x: -size / 2, y: -size / 2, width: size, height: size)),
                         with: .color(MercGold.light))
        case .feather:
            context.translateBy(x: at.x, y: at.y)
            context.rotate(by: .degrees(particle.rotation))
            MercEffectsCanvas.fillLeaf(size: size, in: context)
        case .light:
            // Sol's light, small: the same star as in First Light.
            var pen = CastPen(context)
            let r = particle.size / 2.18
            pen.move(particle.x, particle.y)
            pen.glow(0, 0, r * 4.7, r * 4.7, 0xFFAB1B, 0.52)
            pen.glow(0, 0, r * 2.15, r * 2.1, 0xFFC543, 0.87)
            pen.star(0, 0, r * 1.09, 0xFFCB56, turned: 0.08)
            pen.star(0, 0, r * 0.78, 0xFFFAD9, turned: 0.08)
        }
    }

    static func fillLeaf(size: CGFloat, in context: GraphicsContext) {
        context.fill(MercShapes.leaf(size: size),
                     with: .linearGradient(Gradient(colors: [MercGold.deep, MercGold.light]),
                                           startPoint: CGPoint(x: -size / 2, y: 0), endPoint: CGPoint(x: size / 2, y: 0)))
    }

    private func draw(lens: MercFrame.Lens, in context: GraphicsContext) {
        let r = CGFloat(lens.radius)
        let ring = CGRect(x: CGFloat(lens.x) - r, y: CGFloat(lens.y) - r, width: r * 2, height: r * 2)
        var handle = Path()
        handle.move(to: CGPoint(x: ring.midX + r * 0.74, y: ring.midY + r * 0.74))
        handle.addLine(to: CGPoint(x: ring.midX + r * 1.5, y: ring.midY + r * 1.5))
        context.stroke(handle, with: .color(MercGold.deep), style: StrokeStyle(lineWidth: max(r * 0.26, 2.5), lineCap: .round))
        context.fill(Path(ellipseIn: ring), with: .color(MercGold.light.opacity(0.16)))
        context.stroke(Path(ellipseIn: ring), with: .color(MercGold.base), lineWidth: max(r * 0.17, 2))
    }

    private func draw(knot: MercFrame.Knot, in context: GraphicsContext) {
        var context = context
        context.opacity = knot.opacity
        MercEffectsCanvas.strokeKnot(
            in: CGRect(x: knot.x - knot.width / 2, y: knot.y - knot.width * MercShapes.knotAspect / 2,
                       width: knot.width, height: knot.width * MercShapes.knotAspect),
            pull: knot.pull, context)
    }

    static func strokeKnot(in rect: CGRect, pull: Double, _ context: GraphicsContext) {
        let line = MercShapes.knotLine(pull: pull)
        // A few degrees off level: tangled, not placed.
        let turn = CGFloat(-8 * (1 - pull) * .pi / 180)
        let points = line.map { p -> CGPoint in
            let x = (p.x - 0.5) * rect.width, y = (p.y - 0.5) * rect.height
            return CGPoint(x: rect.midX + x * cos(turn) - y * sin(turn), y: rect.midY + x * sin(turn) + y * cos(turn))
        }
        let width = max(rect.width * 0.075, 1.6)
        func path(_ range: ClosedRange<Int>) -> Path {
            Path { p in p.addLines(Array(points[range])) }
        }
        func cord(_ path: Path, _ cap: CGLineCap, _ layer: GraphicsContext) {
            layer.stroke(path, with: .color(MercGold.deep), style: StrokeStyle(lineWidth: width * 1.4, lineCap: cap, lineJoin: .round))
            layer.stroke(path, with: .color(MercGold.light), style: StrokeStyle(lineWidth: width * 0.85, lineCap: cap, lineJoin: .round))
        }
        context.drawLayer { layer in
            cord(path(0...(points.count - 1)), .round, layer)
            // Where it passes over itself, cut a gap in what lies under. The
            // gaps close as it is pulled tight.
            let gap = 1.5 * CGFloat(1 - pull / 0.5)
            guard gap > 0 else { return }
            for i in MercShapes.overs(line) {
                let near = max(i - 3, 0)...min(i + 4, points.count - 1)
                var eraser = layer
                eraser.blendMode = .destinationOut
                eraser.stroke(path(near), with: .color(.black), style: StrokeStyle(lineWidth: width * (1.4 + gap), lineCap: .butt, lineJoin: .round))
                cord(path(max(near.lowerBound - 1, 0)...min(near.upperBound + 1, points.count - 1)), .butt, layer)
            }
        }
    }
}
