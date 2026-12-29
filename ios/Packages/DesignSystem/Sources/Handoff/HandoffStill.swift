import Foundation

/// The last page of a scene, for Reduce Motion: it fades in and out, and
/// nothing on it moves. Also what a scene looks like while its button waits.
enum HandoffStill {
    static let fade = 0.2
    /// The fade, and the time for a title and a line of eight words.
    static let read = 3.0

    static func frame(_ moment: HandoffMoment, _ stage: HandoffStage) -> HandoffFrame {
        var f = HandoffFrame()
        let shown = HandoffCurve.part(moment.time, 0, fade) * (1 - HandoffCurve.part(moment.left ?? 0, 0, fade))
        f.page = shown
        var host = HandoffFrame.Figure(stage.script.to, x: stage.ground.x, feet: stage.ground.y, height: stage.arriver)
        host.opacity = shown
        host.rig = MercSpec.Pose.waving
        host.rig.shadowOpacity = 0
        host.pose.gesture = 1
        f.arriver = host
        f.arriverShadow = .init(x: host.x, y: host.feet, width: host.height * 0.45, opacity: shown)
        f.title = stage.title.lettering.pieces.map { _ in .init(opacity: shown) }
        f.line = stage.line.lettering.pieces.map { _ in .init(opacity: shown) }
        f.button.opacity = stage.script.waits ? shown : 0
        f.skip = shown
        return f
    }
}

extension HandoffFrame {
    /// Whoever arrives has a light edge while the flood of their own colour is
    /// behind them. It goes as the last of the flood goes into them.
    mutating func setApart() {
        guard let flood, let host = arriver else { return }
        switch flood.area {
        case .path: arriver?.rim = flood.opacity
        case .circle(_, let radius): arriver?.rim = flood.opacity * HandoffCurve.ramp(radius, host.height * 0.15, host.height * 0.6)
        }
    }
}

extension HandoffStage {
    /// The one way to a frame: the script says which scene, the time which
    /// moment of it.
    func frame(_ moment: HandoffMoment) -> HandoffFrame {
        var frame = switch script.kind {
        case .full: script.scene.full(moment, self)
        case .short: script.scene.short(moment, self)
        case .still: HandoffStill.frame(moment, self)
        }
        frame.setApart()
        return frame
    }

    /// Moments worth drawing once before the clock starts.
    var loudest: [Double] {
        switch script.kind {
        case .full: return script.scene.loudest
        case .short: return [0.1, 0.44]
        case .still: return []
        }
    }
}
