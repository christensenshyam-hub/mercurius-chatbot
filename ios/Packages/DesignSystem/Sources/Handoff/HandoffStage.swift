import SwiftUI

/// Where a handoff happens on a screen of this size: who stands where, how
/// tall, and where the words land. Worked out when the page is laid out, not
/// for every frame.
struct HandoffStage: Equatable, Sendable {
    /// The kit's phone, which the scenes were timed and measured on.
    static let reference = CGSize(width: 390, height: 844)

    /// Words and the corner of their block.
    struct Block: Equatable, Sendable {
        var lettering = HandoffLettering.none
        var origin = CGPoint.zero

        var frame: CGRect { CGRect(origin: origin, size: lettering.size) }
        /// Each piece's ink on the screen.
        var boxes: [CGRect] { lettering.pieces.map { $0.box.offsetBy(dx: origin.x, dy: origin.y) } }
    }

    /// Text sizes as the student has them.
    struct TextSizes: Equatable, Sendable {
        var title: CGFloat = 56
        var line: CGFloat = 19
        var said: CGFloat = 22
        var name: CGFloat = 14
        var button: CGFloat = 52
        /// Bold Text is on.
        var isBold = false
    }

    let script: HandoffScript
    /// All of it, and the part without its bars.
    let size: CGSize
    let room: CGRect
    /// 1 on the kit's phone.
    let scale: Double
    var seats: HandoffSeats
    var hasParticles = true
    var increasedContrast = false

    /// Where a performer's soles are, in the middle of the page.
    let ground: CGPoint
    /// How tall they stand there: the one who leaves (under his words), and
    /// the one who arrives.
    let leaver: Double
    let arriver: Double

    let name: Block
    let said: Block
    let title: Block
    let line: Block
    let button: CGRect

    init(_ script: HandoffScript, size: CGSize, room: CGRect? = nil, seats: HandoffSeats = .init(), text: TextSizes = .init()) {
        let room = room ?? CGRect(origin: .zero, size: size)
        self.script = script
        self.size = size
        self.room = room
        self.seats = seats
        // 59 and 34: the kit's phone without its bars.
        let s = Double(min(room.width / Self.reference.width, room.height / (Self.reference.height - 93), 1.3))
        scale = s

        let margin: CGFloat = 24, width = min(room.width - margin * 2, 620)
        // Text grows with the page, and never shrinks with it.
        let larger = CGFloat(min(max(s, 1), 1.2)), bold: CGFloat = text.isBold ? 0.15 : 0
        func set(_ words: String?, _ style: HandoffLettering.Style, _ unit: HandoffLettering.Pieces) -> HandoffLettering {
            guard script.kind != .short, let words, room.width > 100 else { return .none }
            var style = style
            style.size *= larger
            style.weight += bold
            return HandoffLettering(words, style, width: width, by: unit)
        }
        typealias Style = HandoffLettering.Style
        let title = set(script.words.title, Style(size: text.title, weight: Style.semibold, tracking: -0.04, lineHeight: 1.04, smallest: 0.6), .letters)
        let line = set(script.words.line, Style(size: text.line, weight: Style.regular, lineHeight: 1.35, smallest: 0.94), .words)
        let said = set(script.words.said, Style(size: text.said, weight: Style.medium, tracking: -0.02, lineHeight: 1.28), .words)
        let name = set(script.words.said == nil ? nil : script.from.name, Style(size: text.name, weight: Style.semibold), .words)

        // From the bottom up: the button, the words, and what is left for the
        // two of them.
        let foot = room.maxY - max(12, 11 * CGFloat(s))
        button = CGRect(x: room.midX - min(room.width - margin * 2, 420) / 2, y: foot - text.button,
                        width: min(room.width - margin * 2, 420), height: text.button)
        let under = 34 * CGFloat(s), between: CGFloat = 12 * larger
        let words = title.size.height + between + line.size.height
        let lowest = button.minY - 24 - words - under
        let ground = CGPoint(x: room.midX, y: min(room.minY + 0.623 * room.height, lowest))
        self.ground = ground
        // Skip's row stays free.
        let head = Double(ground.y - room.minY) - 52
        arriver = max(min(308 * s, head), 60)
        let speech = Double(said.size.height + name.size.height + 8 + 22 * CGFloat(s))
        leaver = max(min(247 * s, (Double(ground.y - room.minY) - speech - 12) / 1.08), 60)

        let left = room.midX - width / 2
        self.title = Block(lettering: title, origin: CGPoint(x: left, y: ground.y + under))
        self.line = Block(lettering: line, origin: CGPoint(x: left, y: ground.y + under + title.size.height + between))
        // Over his wings, which open a little past his height.
        let top = ground.y - CGFloat(leaver * 1.08) - 22 * CGFloat(s) - said.size.height
        self.said = Block(lettering: said, origin: CGPoint(x: left, y: top))
        self.name = Block(lettering: name, origin: CGPoint(x: left, y: top - 8 - name.size.height))
    }

    // MARK: The flood

    /// It comes from the middle of whoever arrives.
    var floodMiddle: CGPoint { CGPoint(x: ground.x, y: ground.y - arriver / 2) }

    /// To the gradient's last colour. As far as the furthest corner, but no
    /// further than leaves every word on a part that is dark enough for it.
    var floodRadius: Double {
        let middle = floodMiddle
        var radius = reach(from: middle)
        // Under Increase Contrast it is one flat colour.
        guard !increasedContrast else { return radius }
        let starts = HandoffGround.starts(script.to)
        for (block, start) in [(title, starts.title), (line, starts.line)] where start > 0 {
            for box in block.boxes { radius = min(radius, Self.distance(middle, to: box) / start) }
        }
        return max(radius, 1)
    }

    /// From a point to the furthest corner of the screen.
    func reach(from p: CGPoint) -> Double {
        Double([CGPoint.zero, CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)]
            .map { hypot($0.x - p.x, $0.y - p.y) }.max() ?? 0)
    }

    /// From a point to the nearest part of a box.
    static func distance(_ p: CGPoint, to box: CGRect) -> Double {
        Double(hypot(max(box.minX - p.x, 0, p.x - box.maxX), max(box.minY - p.y, 0, p.y - box.maxY)))
    }
}
