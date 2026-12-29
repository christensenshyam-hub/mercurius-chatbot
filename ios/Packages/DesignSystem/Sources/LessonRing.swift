import SwiftUI

/// Lessons done in the unit, before and after this lesson.
public struct UnitShare: Equatable, Sendable {
    public let before: Int
    public let done: Int
    public let total: Int

    /// nil for a unit with no lessons. Clamps: 0 <= before <= done <= total.
    public init?(before: Int, done: Int, total: Int) {
        guard total > 0 else { return nil }
        self.total = total
        self.done = min(max(done, 0), total)
        self.before = min(max(before, 0), self.done)
    }

    /// The parts of the ring that are filled before and after.
    public var from: Double { Double(before) / Double(total) }
    public var to: Double { Double(done) / Double(total) }

    /// This lesson counted for the first time.
    public var hasGrown: Bool { done > before }

    /// The unit header's words, and what it says to VoiceOver.
    public var line: String { "\(done) / \(total) lessons" }
    public var spoken: String { "\(done) of \(total) lessons complete" }
}

/// A finished lesson on white: the unit's ring, Merc inside it, and confetti.
/// All of it is drawn from the seconds since the page came up, so a redraw or
/// another layout goes on from where it was.
enum LessonFinish {
    static let ringStarts = 0.8, ringEnds = 1.6
    static let confettiStarts = 0.7
    static let confettiLength = 2.6, confettiFades = 2.0
    static var confettiEnds: Double { confettiStarts + confettiLength }

    /// How much of the ring is filled at `t`.
    static func filled(_ share: UnitShare, at t: Double) -> Double {
        let u = min(max((t - ringStarts) / (ringEnds - ringStarts), 0), 1)
        return share.from + (share.to - share.from) * u * u * (3 - 2 * u)
    }

    static let stroke: CGFloat = 12

    static func mercHeight(diameter: CGFloat) -> CGFloat { 0.64 * (diameter - 2 * stroke) }

    /// Where he stands, from the ring's top.
    static func soles(diameter: CGFloat) -> CGFloat { stroke + 0.85 * (diameter - 2 * stroke) }

    struct Piece: Equatable {
        var x: Double
        var y: Double
        var turn: Double
        var opacity: Double
        var color: Int
    }

    static let pieceCount = 46
    static let pieceSize = CGSize(width: 8, height: 12)
    /// The five hosts' colours. Decoration: nothing is read on them.
    static let colors: [UInt] = [0x6D3BE8, 0xCF1F43, 0x4F63CC, 0x17B39B, 0xFFC83D]

    /// The confetti at `t`, as offsets from where it starts. The same time is
    /// always the same picture.
    static func confetti(at t: Double) -> [Piece] {
        guard t >= confettiStarts, t < confettiEnds else { return [] }
        let v = t - confettiStarts
        let opacity = min(1, (confettiLength - v) / (confettiLength - confettiFades))
        return throwsOut.enumerated().map { i, start in
            Piece(x: cos(start.angle) * start.speed * v * 0.62 * exp(-0.35 * v),
                  y: sin(start.angle) * start.speed * v * 1.25 * exp(-0.5 * v) + 330 * v * v,
                  turn: 333 * v + 40 * Double(i), opacity: opacity, color: i % colors.count)
        }
    }

    /// Each piece's way out, up and to a side.
    private static let throwsOut: [(angle: Double, speed: Double)] = {
        var seed: UInt64 = 22
        func next() -> Double {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
        return (0..<pieceCount).map { _ in (-Double.pi * (0.05 + 0.9 * next()), 260 + 600 * next()) }
    }()
}

/// The ring with Merc in it: how much of the unit is done, growing by this
/// lesson. `diameter` is the outer edge. Hidden from VoiceOver: the page says
/// the count.
public struct LessonRing: View {
    private let share: UnitShare
    private let merc: MercMotion
    private let diameter: CGFloat
    private let start: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ share: UnitShare, merc: MercMotion, diameter: CGFloat, start: Date) {
        self.share = share
        self.merc = merc
        self.diameter = diameter
        self.start = start
    }

    /// How far under the ring's centre `LessonConfetti` starts: at Merc's
    /// feet, 95 points down in the largest ring.
    public static func confettiDrop(diameter: CGFloat) -> CGFloat {
        LessonFinish.soles(diameter: diameter) - diameter / 2
    }

    public var body: some View {
        let height = LessonFinish.mercHeight(diameter: diameter)
        ZStack(alignment: .top) {
            Circle()
                .inset(by: LessonFinish.stroke / 2)
                .stroke(BrandColor.accentSoft, lineWidth: LessonFinish.stroke)
            LessonClock(start: start, end: share.hasGrown && !reduceMotion ? LessonFinish.ringEnds : 0) { t in
                Circle()
                    .inset(by: LessonFinish.stroke / 2)
                    .trim(from: 0, to: t.map { LessonFinish.filled(share, at: $0) } ?? share.to)
                    .stroke(BrandColor.accent, style: StrokeStyle(lineWidth: LessonFinish.stroke, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            MercHero(merc, .milestone, visible: height, hasGlow: true, after: reduceMotion ? 0 : 0.2)
                .offset(y: LessonFinish.soles(diameter: diameter) - MercSpec.artHeight(visible: height) * MercSpec.solesShare)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

/// Confetti over a whole page, once. Never hit-tested, hidden from VoiceOver,
/// empty under Reduce Motion.
public struct LessonConfetti: View {
    private let start: Date
    private let origin: UnitPoint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(start: Date, origin: UnitPoint) {
        self.start = start
        self.origin = origin
    }

    public var body: some View {
        LessonClock(start: start, end: reduceMotion ? 0 : LessonFinish.confettiEnds) { t in
            if let t {
                Canvas { context, size in
                    for piece in LessonFinish.confetti(at: t) {
                        var one = context
                        one.opacity = piece.opacity
                        one.translateBy(x: origin.x * size.width + piece.x, y: origin.y * size.height + piece.y)
                        one.rotate(by: .degrees(piece.turn))
                        let box = CGRect(origin: CGPoint(x: -LessonFinish.pieceSize.width / 2, y: -LessonFinish.pieceSize.height / 2),
                                         size: LessonFinish.pieceSize)
                        one.fill(Path(roundedRect: box, cornerRadius: 2), with: .color(Color(hex: LessonFinish.colors[piece.color])))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Draws `content` for every frame from `start` until `end` seconds later,
/// then once more with nil: it is over. Leaving the page or the app ends it
/// too, and nothing ticks after that.
private struct LessonClock<Content: View>: View {
    let start: Date
    let end: Double
    @ViewBuilder let content: (Double?) -> Content
    @State private var wasLeft = false
    /// The `end` that has been reached: the share can grow after the page is
    /// up, and then there is something to play.
    @State private var played: Double?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let isOver = wasLeft || end <= 0 || played == end
        TimelineView(.animation(paused: isOver)) { frame in
            let t = frame.date.timeIntervalSince(start)
            content(isOver || t >= end ? nil : max(t, 0))
        }
        .task(id: end) {
            let left = end - Date.now.timeIntervalSince(start)
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            if !Task.isCancelled { played = end }
        }
        .onChange(of: scenePhase) { old, _ in if old == .active { wasLeft = true } }
        .onDisappear { wasLeft = true }
    }
}
