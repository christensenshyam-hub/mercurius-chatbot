import SwiftUI

// The views around Merc that take part in a move: the card he delivers, the
// frosted panel, the seal, the laurel, the wreath, the knot, the peek. Each
// draws its move from `MercMotion.play(_:)` and is complete without one: no
// play means "already in place".

/// Redraws `content` while `play` runs, passing the play and its seconds.
private struct MercPlayReader<Content: View>: View {
    let motion: MercMotion?
    let play: MercPlay?
    @ViewBuilder let content: (MercPlay?, TimeInterval) -> Content

    var body: some View {
        let runs = play != nil && motion?.isActive == true
        TimelineView(.animation(paused: !runs)) { context in
            let now = runs ? (motion?.clock.time(context.date) ?? 0) : (motion?.clock.now() ?? 0)
            content(play, play.map { max(now - $0.startedAt, 0) } ?? 0)
        }
    }
}

// MARK: - The delivered card

private struct MercDeliveryKey: EnvironmentKey {
    static let defaultValue: MercMotion? = nil
}

private extension EnvironmentValues {
    var mercDelivery: MercMotion? {
        get { self[MercDeliveryKey.self] }
        set { self[MercDeliveryKey.self] = newValue }
    }
}

private extension MercMotion {
    /// The delivery on now: beside him after "I'm not sure", or his swoop.
    var delivery: MercPlay? {
        let plays = [play(.sideBySide), play(.specialDelivery)].compactMap { $0 }
        return plays.max { $0.startedAt < $1.startedAt }
    }
}

/// The card unfolding: 0.96 to 1, up 12 pt, or sliding out from beside Merc.
///
/// The card is there from the first frame. It starts partly visible (a view
/// at zero opacity takes no touches), so an option can be tapped before the
/// unfolding is over.
public struct MercCardDelivery: ViewModifier {
    let motion: MercMotion?
    /// Only the newest card of a conversation is delivered.
    let isCurrent: Bool
    let spaceAbove: CGFloat

    static let firstOpacity = 0.35

    public func body(content: Content) -> some View {
        MercPlayReader(motion: motion, play: isCurrent ? motion?.delivery : nil) { play, t in
            let look = Self.look(play, t)
            content
                .scaleEffect(look.scale, anchor: .topLeading)
                .offset(look.offset)
                .opacity(look.opacity)
        }
        .environment(\.mercDelivery, isCurrent ? motion : nil)
        .mercSpot(.card, when: isCurrent && motion != nil)
        .modifier(MercHeadroom(isOn: isCurrent && motion != nil, spaceAbove: spaceAbove))
    }

    static func look(_ play: MercPlay?, _ t: TimeInterval) -> (scale: CGFloat, offset: CGSize, opacity: Double) {
        guard let play else { return (1, .zero, 1) }
        if play.variant == .reduced { return (1, .zero, fade(t / play.duration)) }
        let s = CGFloat(MercChoreography.spring(t, response: play.variant == .short ? 0.24 : 0.32))
        let opacity = fade(t / 0.14)
        if play.move == .sideBySide { return (1, CGSize(width: -18 * (1 - s), height: 0), opacity) }
        return (0.96 + 0.04 * s, CGSize(width: 0, height: 12 * (1 - s)), opacity)
    }

    static func fade(_ u: Double) -> Double { firstOpacity + (1 - firstOpacity) * MercChoreography.ease(u) }
}

/// One option of a delivered card, 60 ms after the one above it.
struct MercOptionArrival: ViewModifier {
    let index: Int
    @Environment(\.mercDelivery) private var motion

    func body(content: Content) -> some View {
        MercPlayReader(motion: motion, play: motion?.delivery) { play, t in
            let u = Self.arrival(play, t, index: index)
            content
                .offset(y: 6 * (1 - CGFloat(u)))
                .opacity(MercCardDelivery.fade(u))
        }
    }

    /// 0 to 1. The whole list is in before the move ends.
    static func arrival(_ play: MercPlay?, _ t: TimeInterval, index: Int) -> Double {
        guard let play, play.variant != .reduced else { return 1 }
        let last = max(play.duration - 0.16, 0)
        return MercChoreography.ease((t - min(Motion.staggerDelay(index), last)) / 0.16)
    }
}

public extension View {
    /// Merc delivers this card. `isCurrent` is true for the newest card only
    /// (or pass no motion for the others).
    ///
    /// He stands on the card's top edge, so inside a `mercStage` it leaves
    /// room for him there. `spaceAbove` is what the layout already keeps clear
    /// over the card, such as the spacing of its stack; pass `.infinity` when
    /// he has a slot of his own beside it (`.besideCard`).
    func mercCardDelivery(_ motion: MercMotion?, isCurrent: Bool = true, spaceAbove: CGFloat = 0) -> some View {
        modifier(MercCardDelivery(motion: motion, isCurrent: isCurrent, spaceAbove: spaceAbove))
    }

    /// Keeps the same room over anything else he stands on (`.perch`).
    func mercHeadroom(when isOn: Bool = true, spaceAbove: CGFloat = 0) -> some View {
        modifier(MercHeadroom(isOn: isOn, spaceAbove: spaceAbove))
    }

    /// An option inside a delivered card, by its place in the list.
    func mercOption(_ index: Int) -> some View { modifier(MercOptionArrival(index: index)) }
}

/// Room over a card for Merc to stand in, so he never covers the end of the
/// answer. Once given it stays: an older card must not pull the text up when
/// the next one arrives.
struct MercHeadroom: ViewModifier {
    let isOn: Bool
    let spaceAbove: CGFloat
    @Environment(\.mercStageSize) private var size
    @State private var wasOn = false

    func body(content: Content) -> some View {
        content
            .padding(.top, isOn || wasOn ? Self.room(size: size, spaceAbove: spaceAbove) : 0)
            .onChange(of: isOn, initial: true) { _, on in if on { wasOn = true } }
    }

    static func room(size: CGFloat, spaceAbove: CGFloat) -> CGFloat {
        size > 0 ? max(MercStageMap.headroom(size: size) - spaceAbove, 0) : 0
    }
}

// MARK: - The peek

/// Merc's head over the bottom edge, beside the "Jump to latest" pill, while
/// a card waits below the fold. Tapping him goes to it.
public struct MercPeek: View {
    private let motion: MercMotion
    private let size: CGFloat
    private let label: String
    private let action: () -> Void

    public init(_ motion: MercMotion, size: CGFloat = 52, label: String, action: @escaping () -> Void) {
        self.motion = motion
        self.size = size
        self.label = label
        self.action = action
    }

    public var body: some View {
        let isUp = motion.state.phase == .peeking && motion.state.reaction == nil
        let width = size * 160 / 180
        Button(action: action) {
            Group {
                if isUp {
                    MercLayer(motion: motion, map: map(width), margin: 0)
                        .frame(width: width, height: size, alignment: .topLeading)
                } else {
                    Color.clear.frame(width: width, height: size)
                }
            }
            .frame(height: size * 0.62, alignment: .top)
            .clipped()
            .frame(minWidth: 44, minHeight: 44, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("merc.peek")
        .disabled(!isUp)
        .accessibilityHidden(!isUp)
        .allowsHitTesting(isUp)
        .mercSpot(.pill)
    }

    private func map(_ width: CGFloat) -> MercStageMap {
        let frame = CGRect(x: 0, y: 0, width: width, height: size)
        return MercStageMap(bounds: frame, rects: [.home: frame, .pill: frame], size: size)
    }
}

// MARK: - The commit prompt's frosted panel

/// The answer behind soft frosted glass while the student commits, then sharp
/// in 200 ms. The answer keeps loading underneath.
public struct FrostedCommit: ViewModifier {
    let motion: MercMotion
    let isCovered: Bool
    /// Only the newest answer's panel clears when `committed` is sent.
    let isCurrent: Bool
    let label: String
    let onTap: () -> Void

    static let clearing: TimeInterval = 0.2

    public func body(content: Content) -> some View {
        MercPlayReader(motion: motion, play: isCovered || !isCurrent ? nil : motion.play(.stepAside)) { play, t in
            let frost = isCovered ? 1 : Self.frost(play, t)
            content
                // Under Reduce Motion only the panel's opacity changes.
                .blur(radius: play?.variant == .reduced ? 0 : 7 * frost)
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.ultraThinMaterial)
                        .opacity(frost).allowsHitTesting(false) }
        }
        .accessibilityHidden(isCovered)
        .overlay {
            if isCovered {
                Button(action: onTap) { Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(label)
                    .accessibilityIdentifier("merc.commitPanel")
            }
        }
        .mercSpot(.panel, when: isCovered)
    }

    /// 1 covered, 0 clear.
    static func frost(_ play: MercPlay?, _ t: TimeInterval) -> Double {
        guard play != nil else { return 0 }
        return 1 - MercChoreography.ease(t / clearing)
    }
}

public extension View {
    /// `isCurrent` is true for the newest answer only.
    func mercFrostedCommit(_ motion: MercMotion, isCovered: Bool, isCurrent: Bool = true, label: String,
                           onTap: @escaping () -> Void) -> some View {
        modifier(FrostedCommit(motion: motion, isCovered: isCovered, isCurrent: isCurrent, label: label, onTap: onTap))
    }
}

// MARK: - The seal

/// The gold seal beside "Checked". Show it only when the audit passed.
public struct CheckedSeal: View {
    private let motion: MercMotion
    private let label: String
    private let isCurrent: Bool

    /// `isCurrent`: this is the explanation whose audit just passed.
    public init(_ motion: MercMotion, label: String, isCurrent: Bool = true) {
        self.motion = motion
        self.label = label
        self.isCurrent = isCurrent
    }

    public var body: some View {
        HStack(spacing: 5) {
            MercPlayReader(motion: motion, play: isCurrent ? motion.play(.seal) : nil) { play, t in
                let look = Self.look(play, t)
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(MercGold.base)
                    .scaleEffect(x: look.x, y: look.y)
                    .opacity(look.opacity)
            }
            Text(label).foregroundStyle(BrandColor.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isStaticText)
    }

    /// Stamped: 1.15 to 1, a slight squash as it lands.
    static func look(_ play: MercPlay?, _ t: TimeInterval) -> (x: CGFloat, y: CGFloat, opacity: Double) {
        guard let play, play.variant != .reduced else { return (1, 1, 1) }
        let u = MercChoreography.clamp(t / play.duration)
        let scale = 1.15 - 0.15 * MercChoreography.easeOut(u / 0.6)
        let squash = 0.06 * MercChoreography.bump((u - 0.45) / 0.55)
        return (CGFloat(scale + squash), CGFloat(scale - squash), MercChoreography.ease(u / 0.3))
    }
}

// MARK: - The laurel

/// A skill name with a gold laurel around it once it is kept.
public struct LaurelBadge<Label: View>: View {
    private let motion: MercMotion
    private let skill: String
    private let isKept: Bool
    private let label: Label

    /// `skill` is the id sent with `MercEvent.keptIt(skill:)`.
    public init(_ motion: MercMotion, skill: String, isKept: Bool, @ViewBuilder label: () -> Label) {
        self.motion = motion
        self.skill = skill
        self.isKept = isKept
        self.label = label()
    }

    public var body: some View {
        let play = motion.play(.laurelFlight).flatMap { $0.skill == skill ? $0 : nil }
        let waits = motion.state.laurelWaits(for: skill)
        // The room for the branches is always there, so nothing shifts when
        // they arrive.
        label
            .padding(.horizontal, MercLaurel.room)
            .padding(.vertical, 6)
            .overlay {
                if isKept {
                    MercPlayReader(motion: motion, play: play) { play, t in
                        Canvas { context, size in Self.draw(in: context, CGRect(origin: .zero, size: size)) }
                            .opacity(waits ? 0 : Self.opacity(play, t))
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .mercSpot(.skill, when: play != nil)
    }

    /// The flying feathers land as the drawn leaves come up under them.
    static func opacity(_ play: MercPlay?, _ t: TimeInterval) -> Double {
        guard let play else { return 1 }
        let u = t / max(play.duration, 0.01)
        let landed = MercChoreography.laurelLands / play.move.duration(.full)
        return MercChoreography.ease(play.variant == .reduced ? u : (u - landed) / (0.98 - landed))
    }

    private static func draw(in context: GraphicsContext, _ rect: CGRect) {
        for left in [true, false] {
            context.stroke(MercLaurel.stem(in: rect, left: left), with: .color(MercGold.deep), lineWidth: 1.2)
        }
        for leaf in MercLaurel.leaves(around: rect) {
            var context = context
            context.translateBy(x: leaf.x, y: leaf.y)
            context.rotate(by: .degrees(leaf.rotation))
            MercEffectsCanvas.fillLeaf(size: leaf.size, in: context)
        }
    }
}

// MARK: - The week's wreath

/// One leaf for each study day this week. It only grows: a new week is a new,
/// smaller sprig, and nothing on it falls, fades or marks a day without one.
public struct WeekWreath: View {
    private let motion: MercMotion
    private let days: Int
    private let size: CGFloat
    private let label: String

    static let leafCount = 7

    /// `label` is what VoiceOver says, for example "3 study days this week".
    public init(_ motion: MercMotion, days: Int, size: CGFloat = 88, label: String) {
        self.motion = motion
        self.days = min(max(days, 0), Self.leafCount)
        self.size = size
        self.label = label
    }

    public var body: some View {
        MercPlayReader(motion: motion, play: motion.play(.weekWreath)) { play, t in
            let grown = Self.grown(days: days, play, t)
            Canvas { context, size in Self.draw(grown, in: context, size) }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    /// Leaves out, the newest as a fraction while it opens.
    static func grown(days: Int, _ play: MercPlay?, _ t: TimeInterval) -> Double {
        guard days > 0, let play, play.variant != .reduced else { return Double(days) }
        let s = MercChoreography.spring(t, response: play.duration)
        return Double(days - 1) + min(max(s, 0.02), 1.08)
    }

    /// The angle along the wreath, in degrees clockwise from the bottom. The
    /// two sides fill in turn and the seventh closes it at the top.
    static func angle(_ i: Int) -> Double {
        guard i < leafCount - 1 else { return 180 }
        return (i % 2 == 0 ? 1 : -1) * (30 + Double(i / 2) * 46)
    }

    private static func draw(_ grown: Double, in context: GraphicsContext, _ size: CGSize) {
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) * 0.33
        func point(_ degrees: Double, _ r: CGFloat) -> CGPoint {
            let a = CGFloat((degrees + 90) * .pi / 180)
            return CGPoint(x: centre.x + r * cos(a), y: centre.y + r * sin(a))
        }
        // The stem reaches as far as the last leaf; a fresh sprig is short.
        for side in [1.0, -1.0] {
            var reach = 14.0
            for i in 0..<leafCount where i == leafCount - 1 || angle(i) * side > 0 {
                reach = max(reach, 14 + (abs(angle(i)) - 14) * min(max(grown - Double(i), 0), 1))
            }
            let steps = 24
            var stem = Path()
            for step in 0...steps {
                let p = point(side * reach * Double(step) / Double(steps), radius)
                if step == 0 { stem.move(to: p) } else { stem.addLine(to: p) }
            }
            context.stroke(stem, with: .color(MercGold.deep), style: StrokeStyle(lineWidth: max(size.width * 0.018, 1.2), lineCap: .round))
        }
        func leaf(_ degrees: Double, _ outward: Double, _ scale: Double) {
            let length = radius * 0.62 * CGFloat(scale)
            guard length > 0.5 else { return }
            var context = context
            let base = point(degrees, radius)
            context.translateBy(x: base.x, y: base.y)
            // Along the stem, away from the bottom, tipped outward. The last
            // one stands straight up where the two sides meet.
            let along = degrees == 180 ? -90 : degrees + (degrees >= 0 ? 180 + outward : -outward)
            context.rotate(by: .degrees(along))
            context.translateBy(x: length * 0.5, y: 0)
            MercEffectsCanvas.fillLeaf(size: length, in: context)
        }
        if grown < 1 { leaf(13, 30, 0.42); leaf(-13, 30, 0.42) }   // the sprig's two buds
        for i in 0..<leafCount {
            let scale = min(max(grown - Double(i), 0), 1.08)
            if scale > 0 { leaf(angle(i), 34, i == leafCount - 1 ? scale * 0.75 : scale) }
        }
    }
}

// MARK: - The knot

/// The tangled scroll beside Try again, where Merc himself isn't on screen.
/// It pulls straight when the retry works.
public struct KnotView: View {
    private let motion: MercMotion
    private let isTied: Bool
    private let width: CGFloat

    public init(_ motion: MercMotion, isTied: Bool, width: CGFloat = 40) {
        self.motion = motion
        self.isTied = isTied
        self.width = width
    }

    public var body: some View {
        MercPlayReader(motion: motion, play: isTied ? nil : motion.play(.knotPull)) { play, t in
            let look = Self.look(isTied: isTied, play, t)
            Canvas { context, size in
                MercEffectsCanvas.strokeKnot(in: CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3), pull: look.pull, context)
            }
            .opacity(look.opacity)
        }
        .frame(width: width, height: width * MercShapes.knotAspect)
        .accessibilityHidden(true)
    }

    static func look(isTied: Bool, _ play: MercPlay?, _ t: TimeInterval) -> (pull: Double, opacity: Double) {
        if isTied { return (0, 1) }
        guard let play else { return (1, 0) }
        let p = MercChoreography.clamp(t / max(play.duration, 0.01))
        if play.variant == .reduced { return (0, 1 - p) }
        return (MercChoreography.ease(p / 0.7), 1 - MercChoreography.ease((p - 0.7) / 0.3))
    }
}
