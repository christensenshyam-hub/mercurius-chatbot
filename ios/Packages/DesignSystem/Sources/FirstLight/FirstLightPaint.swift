import SwiftUI

/// Mina, Mars, Sol and the light, in one frame. Merc is a view of his own
/// between the two layers.
struct FirstLightCast: View {
    enum Layer { case behindMerc, inFront }
    let layer: Layer
    let stage: FirstLightStage
    let frame: FirstLightFrame

    var body: some View {
        Canvas { context, _ in
            var pen = CastPen(context)
            pen.move(stage.origin.x, stage.origin.y)
            pen.scale(stage.scale, stage.scale)
            switch layer {
            case .behindMerc:
                if let mina = frame.mina { stand(mina, pen) { MinaArt.draw($0, height: mina.height, pose: mina.pose) } }
                if let mars = frame.mars { stand(mars, pen) { MarsArt.draw($0, height: mars.height, pose: mars.pose) } }
                if let light = frame.light { trail(light.trail, light.trailOpacity, pen) }
                if let merc = frame.merc { ground(under: merc, CastPen(context)) }
            case .inFront:
                trail(frame.solTrail, frame.solTrailOpacity, pen)
                if let sol = frame.sol {
                    faded(sol.opacity, pen) {
                        $0.move(sol.x, sol.y)
                        SolArt.draw($0, height: sol.height, pose: sol.pose)
                    }
                }
                if frame.flashOpacity > 0 {
                    faded(frame.flashOpacity, pen) { pen in
                        for flash in frame.flashes { draw(flash, pen) }
                        if let light = frame.light { draw(light, pen) }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// As one picture, or its parts show through each other.
    private func faded(_ opacity: Double, _ pen: CastPen, _ draw: (inout CastPen) -> Void) {
        guard opacity < 0.999 else { return pen.saved(draw) }
        var context = pen.context
        context.opacity = opacity
        context.drawLayer { layer in
            var pen = CastPen(layer)
            draw(&pen)
        }
    }

    private func stand(_ actor: FirstLightFrame.Actor, _ pen: CastPen, _ draw: (CastPen) -> Void) {
        faded(actor.opacity, pen) {
            $0.glow(actor.x, 444, 53, 5.3, 0x030218, actor.ground)
            $0.move(actor.x, actor.y)
            draw($0)
        }
    }

    private func ground(under merc: MercFigure, _ pen: CastPen) {
        let a = frame.mercGround * merc.opacity, k = merc.visible / 225
        pen.glow(merc.x, merc.feet + 2 * k, 69 * k, 5.25 * k, 0x03021E, 0.76 * a)
        pen.glow(merc.x, merc.feet + k, 47 * k, 3.9 * k, 0x7869EF, 0.33 * a)
    }

    private func draw(_ light: FirstLightFrame.Light, _ pen: CastPen) {
        let r = light.radius, x = light.place.x, y = light.place.y
        guard r > 0.05 else { return }
        pen.glow(x, y, r * 4.7, r * 4.7, 0xFFAB1B, 0.52)
        pen.glow(x, y, r * 2.15, r * 2.1, 0xFFC543, 0.87)
        pen.star(x, y, r * 1.09, 0xFFCB56, turned: light.turn)
        pen.star(x, y, r * 0.78, 0xFFFAD9, turned: light.turn)
    }

    private func draw(_ flash: FirstLightFrame.Flash, _ pen: CastPen) {
        let x = Double(flash.place.x), y = Double(flash.place.y), t = flash.age, r = flash.size
        let a = FirstLight.pulse(t, 0, 0.068, 0.105, 0.515)
        pen.glow(x, y, r * a * 2.4, r * a * 2.4, 0xFFBC47, 0.53 * a)
        pen.saved {
            $0.move(x, y)
            $0.turn(radians: -0.13 + 0.24 * t)
            $0.scale(1, 0.195)
            $0.star(0, 0, a * r * 1.78, 0xFFF9DF)
        }
        let count = flash.isLast ? 9 : 7
        for i in 0..<count {
            let turn = flash.isLast ? .pi + 0.08 + (.pi - 0.16) * Double(i) / Double(count - 1) : 0.12 + 2 * .pi * Double(i) / Double(count)
            let u = FirstLight.part(t, 0.007 * Double(i), 0.35 + 0.023 * Double(i % 4) + 0.007 * Double(i))
            let far = (0.1 + (1 - pow(1 - u, 3)) * (0.53 + 0.16 * Double(i % 4))) * r
            pen.star(x + far * cos(turn), y + far * sin(turn) + 3 * u * u, (i % 3 == 0 ? 4 : 2.25) * sin(.pi * pow(u, 0.6)), 0xFFE4A5, turned: turn)
        }
    }

    /// Gold where it has just been, thin and faint at the far end.
    private func trail(_ points: [CGPoint], _ opacity: Double, _ pen: CastPen) {
        guard opacity > 0.001, var last = points.first else { return }
        for (j, p) in points.enumerated().dropFirst() {
            if abs(p.x - last.x) + abs(p.y - last.y) > 0.021 {
                let u = Double(j) / Double(points.count - 1), a = min(u * u * opacity, 1)
                pen.line(last.x, last.y, p.x, p.y, 12 * u, CastPen.color(0xFFAC19, 0.082 * a))
                pen.line(last.x, last.y, p.x, p.y, 3.7 * u, CastPen.color(0xFFB238, a))
                pen.line(last.x, last.y, p.x, p.y, 1.42 * u, CastPen.color(0xFFFAD2, a))
                if j % 4 == 0 {
                    pen.oval(p.x + sin(Double(j) * 3.6) * 17 * (1 - u), p.y + cos(Double(j) * 6) * 14 * (1 - u), 0.96, 0.96,
                             CastPen.color(0xFFE7A1, min(0.85 * u * opacity, 1)))
                }
            }
            last = p
        }
    }
}

/// Coloured air behind the group, and a thin ring round it. Drawn once.
struct FirstLightAir: View, Equatable {
    let stage: FirstLightStage

    var body: some View {
        Canvas { context, _ in
            var pen = CastPen(context)
            pen.move(stage.origin.x, stage.origin.y)
            pen.scale(stage.scale, stage.scale)
            pen.glow(85, 385, 130, 154, 0x38BACC, 0.17)
            pen.glow(298, 379, 138, 145, 0xEA6266, 0.18)
            pen.glow(201, 455, 168, 32, 0x964BE3, 0.13)
            pen.move(195, 419)
            pen.turn(radians: 0.27)
            for i in 0..<2 {
                let x = 213 + 15 * Double(i), y = 245 + 9 * Double(i)
                let ring = Path { path in
                    for step in 0...60 {
                        let a = 3.29 + (5.83 - 3.29) * Double(step) / 60, p = CGPoint(x: x * cos(a), y: y * sin(a))
                        if step == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    }
                }
                pen.stroke(ring, CastPen.color(i == 0 ? 0x95C1FF : 0xB4ADFF, 0.15), 0.75)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Merc drawn once, at his largest, and scaled: his size changes on every
/// frame and must not lay him out again.
struct FirstLightMerc: View {
    let figure: MercFigure
    /// The visible height he is drawn at.
    let drawn: CGFloat

    var body: some View {
        let size = MercSpec.artHeight(visible: drawn)
        Merc(state: .idle, size: size, rig: figure.rig)
            .rotationEffect(.degrees(figure.spin))
            .scaleEffect(figure.height / size)
            // Right before the fade: with anything between the two, his
            // layers show through each other.
            .compositingGroup()
            .opacity(figure.opacity)
            .position(x: figure.x, y: figure.y)
            .accessibilityHidden(true)
    }
}
