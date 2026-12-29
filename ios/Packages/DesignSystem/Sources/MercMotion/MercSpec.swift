import CoreGraphics
import Foundation

/// What Merc is there for, which decides how big he is.
public enum MercRole: String, CaseIterable, Sendable {
    /// Meet Merc and the other first-run screens.
    case onboarding
    /// Over the empty chat.
    case landing
    case thinking
    /// Writing an answer, and standing by it afterwards.
    case writing
    /// Asking a question, or waiting for the student.
    case asking
    /// A right answer in the ordinary run of things.
    case correct
    /// A lesson, a unit, a kept skill.
    case milestone
    /// The badge beside an earlier message.
    case history
}

/// Merc's sizes, timings and poses: the one place any of them is set.
public enum MercSpec {
    // MARK: Sizes

    /// Every size is of the visible drawing, from the tip of his higher wing
    /// to his soles, standing at rest. Padding, trails and the shadow don't
    /// count.
    public struct Size: Equatable, Sendable {
        public let target: CGFloat
        public let range: ClosedRange<CGFloat>
    }

    public static func size(_ role: MercRole) -> Size {
        switch role {
        case .onboarding: return Size(target: 130, range: 120...140)
        case .landing: return Size(target: 126, range: 120...132)
        case .thinking: return Size(target: 56, range: 52...60)
        case .writing: return Size(target: 46, range: 44...48)
        case .asking: return Size(target: 60, range: 56...64)
        case .correct: return Size(target: 62, range: 60...64)
        case .milestone: return Size(target: 120, range: 110...130)
        case .history: return Size(target: 26, range: 24...28)
        }
    }

    /// Beside a reply on the white iPhone page (`MercFit.steady`): one size for
    /// everything he does there, so a reply that is thought about, written and
    /// done has him as tall throughout. The three who stand there with a shield,
    /// a book or a star have more to show, and need more of the page for it.
    public static func besideReply(_ member: CastMember) -> CGFloat {
        switch member {
        case .merc, .sol: return 48
        case .mina, .mars, .luna: return 68
        }
    }

    /// The still drawing covers 169 of the art box's 180 units
    /// (`MercSizeTests` measures it).
    static let visibleShare: CGFloat = 169.0 / 180
    /// His soles, from the top of the art box.
    static let solesShare: CGFloat = 177.0 / 180

    /// The art box's height for a visible one: what `Merc(size:)` takes.
    public static func artHeight(visible: CGFloat) -> CGFloat { visible / visibleShare }
    public static func visibleHeight(art: CGFloat) -> CGFloat { art * visibleShare }

    /// The size for a role where only `room` points are free: the target, or
    /// all the room there is. A flap or a crouch never changes it.
    public static func visible(_ role: MercRole, room: CGFloat = .infinity) -> CGFloat {
        min(size(role).target, max(room, 0))
    }

    public static func artHeight(_ role: MercRole, room: CGFloat = .infinity) -> CGFloat {
        artHeight(visible: visible(role, room: room))
    }

    /// How far a pose may reach past the visible height, as a share of it: a
    /// raised wing, a stretch, the top of a nod.
    static let reachAbove: CGFloat = 0.07
    /// Half of what he covers from side to side with an arm out, as a share
    /// of the visible height.
    static let halfWidth: CGFloat = 0.37

    /// The room above an edge he stands on, for the size he waits at there.
    public static let headroom: CGFloat = (size(.asking).target * (1 + reachAbove)).rounded(.up)

    // MARK: Timing

    /// A change of size: one gentle spring, settled in this long.
    static let resize: TimeInterval = 0.24
    /// The feather tips follow the root this much later.
    static let wingLag: TimeInterval = 0.06
    /// How long a page keeps still for a right answer.
    public static let celebration: TimeInterval = 0.5
    /// The second wing perks this long after the first: his habit when
    /// something clicks.
    static let click: TimeInterval = 0.09

    /// The keys of a trip, in seconds: he sights the place and dips, pushes
    /// off, opens his wings to brake, touches down, and is still.
    struct Trip: Equatable, Sendable {
        var push: Double
        var brake: Double
        var land: Double
        var still: Double
    }

    static func trip(_ move: MercMove) -> Trip {
        switch move {
        case .dash: return Trip(push: 0.08, brake: 0.25, land: 0.33, still: 0.45)
        case .specialDelivery, .sideBySide: return Trip(push: 0.08, brake: 0.27, land: 0.35, still: 0.46)
        case .perch: return Trip(push: 0.08, brake: 0.27, land: 0.35, still: 0.46)
        case .hopDown: return Trip(push: 0.05, brake: 0.2, land: 0.27, still: 0.38)
        case .stepAside: return Trip(push: 0.03, brake: 0.16, land: 0.22, still: 0.32)
        case .handsBehindBack: return Trip(push: 0.05, brake: 0.18, land: 0.26, still: 0.36)
        case .flyIn: return Trip(push: 0, brake: 0.28, land: 0.4, still: 0.52)
        default: return Trip(push: 0, brake: 0, land: 0, still: 0)
        }
    }

    /// How long a move takes to come out of whatever he was doing.
    static func blend(into move: MercMove) -> TimeInterval {
        switch move {
        case .thinking: return 0.26
        case .writing: return 0.22
        case .hover: return 0.3
        case .checking, .leanIn, .tangledScroll: return 0.24
        // Where he stands he is already in the pose the greeting starts from.
        case .glance: return 0.04
        default: return 0.2
        }
    }

    // MARK: Poses

    /// Each is a held still. At 46 points the outline has to say it alone:
    /// where the head tips, where the hands are, how the wings stand. People
    /// who saw only the outlines chose what each one says (REVIEW.md); ask
    /// again before changing where the hands are.
    enum Pose {
        private static let onHip = MercArm.reach(CGPoint(x: 107, y: 127), from: CGPoint(x: 105, y: 103), bend: -1, wrist: -30, depth: .front)

        /// Relaxed, both arms down, eyes on the student.
        static let listening: MercRig = {
            var r = MercRig()
            r.look = CGSize(width: 0, height: 1)
            r.brow = 1
            r.smile = 0.65
            r.wings = 2
            return r
        }()

        /// Up toward the question, his chin on his hand, wings back. The tip
        /// of the head carries the "up": slid any higher, the eyes go under
        /// the headband and he looks annoyed.
        static let thinking: MercRig = {
            var r = MercRig()
            r.head = -10
            r.headShift = CGSize(width: -1.5, height: -1.5)
            r.look = CGSize(width: 3.5, height: 1.5)
            r.gaze = CGSize(width: 3, height: -1.2)
            r.lean = -2
            r.wings = 34
            r.brow = 0.4
            r.browTilt = 8
            r.smile = 0.1
            r.rightArm = .reach(CGPoint(x: 89, y: 83), from: CGPoint(x: 103, y: 108), bend: -1, depth: .overFace)
            // The short way round, so it comes up past his ribs.
            r.rightArm.fore += 360
            // The other arm lies across to hold up that elbow.
            r.leftArm = MercArm(shoulder: CGPoint(x: 105, y: 104), upper: 30, fore: -92, depth: .front)
            return r
        }()

        /// Leaning over the reply, wings up, a hand on his hip and the other
        /// showing the words.
        static let writing: MercRig = {
            var r = MercRig()
            r.lean = 8
            r.head = 8
            r.look = CGSize(width: 4, height: 3.5)
            r.gaze = CGSize(width: 2.6, height: 2.8)
            r.wings = -4
            r.smile = 0.4
            r.rightArm = .reach(CGPoint(x: 131, y: 119), from: CGPoint(x: 103, y: 105), wrist: 6, open: 1)
            r.leftArm = onHip
            return r
        }()

        /// Upright, one open hand to the question and the other turned up:
        /// what do you think?
        static let asking: MercRig = {
            var r = MercRig()
            r.head = -6
            r.look = CGSize(width: 3, height: 3)
            r.gaze = CGSize(width: 2.4, height: 3)
            r.wings = 17
            r.brow = 1.5
            r.smile = 0.75
            r.rightArm = .reach(CGPoint(x: 131, y: 110), from: CGPoint(x: 104, y: 106), wrist: -32, open: 1)
            r.leftArm = .reach(CGPoint(x: 127, y: 115), from: CGPoint(x: 104, y: 106), wrist: -30, open: 1)
            return r
        }()

        /// After a miss: knees bent, down to the student's level, wings low
        /// and a hand held down to them.
        static let helping: MercRig = {
            var r = MercRig()
            r.head = 11
            r.lean = 9
            r.crouch = 7
            r.look = CGSize(width: 3, height: 2.5)
            r.gaze = CGSize(width: 1.8, height: 1.8)
            r.eyeOpen = 0.72
            r.brow = 1.2
            r.browTilt = 14
            r.wings = 40
            r.smile = 0.5
            r.rightArm = .reach(CGPoint(x: 127, y: 127), from: CGPoint(x: 103, y: 105), wrist: 10, open: 1)
            return r
        }()

        /// Pleased for them: chin up, chest out, hands on his hips.
        static let proud: MercRig = {
            var r = MercRig()
            r.head = 3
            r.happy = 1
            r.smile = 1
            r.mouthOpen = 0.7
            r.brow = 1.5
            r.crouch = -1.5
            r.wings = 6
            r.rightArm = onHip
            r.leftArm = r.rightArm
            return r
        }()

        /// Both arms up, for something earned.
        static let cheering: MercRig = {
            var r = proud
            r.crouch = -3
            r.wings = 22
            r.rightArm = .reach(CGPoint(x: 128, y: 74), from: CGPoint(x: 105, y: 102), wrist: 0, open: 1)
            r.leftArm = r.rightArm
            return r
        }()

        /// Once the celebration is over: still pleased, eyes on the student.
        static let pleased: MercRig = {
            var r = proud
            r.happy = 0
            r.mouthOpen = 0
            r.crouch = 0
            r.head = -3
            return r
        }()

        /// Hands behind his back.
        static let guarding: MercRig = {
            var r = MercRig()
            r.head = -7
            r.look = CGSize(width: 2, height: 1.5)
            r.gaze = CGSize(width: 1.4, height: 1.4)
            r.wings = 8
            r.brow = 1.8
            r.smile = 0.7
            r.rightArm = MercArm(shoulder: CGPoint(x: 105, y: 102), upper: 34, fore: -52)
            r.leftArm = r.rightArm
            return r
        }()

        /// On the edge of the student's own problem, looking elsewhere.
        static let perched: MercRig = {
            var r = MercRig()
            r.head = -7
            r.look = CGSize(width: -4.5, height: -1.5)
            r.gaze = CGSize(width: -3, height: -1.8)
            r.wings = 10
            r.smile = 0.4
            r.rightArm = MercArm(shoulder: CGPoint(x: 105, y: 102), upper: 34, fore: -52)
            r.leftArm = r.rightArm
            return r
        }()

        /// Bent to the work, a hand behind the lens.
        static let checking: MercRig = {
            var r = MercRig()
            r.lean = 5
            r.head = 5
            r.look = CGSize(width: 4, height: 2)
            r.gaze = CGSize(width: 2, height: 1.8)
            r.wings = 24
            r.brow = -0.8
            r.rightArm = .reach(CGPoint(x: 125, y: 104), from: CGPoint(x: 103, y: 107))
            return r
        }()

        /// Over the composer while the student types.
        static let leaning: MercRig = {
            var r = MercRig()
            r.lean = 5
            r.head = 8
            r.look = CGSize(width: 3.5, height: 2.5)
            r.gaze = CGSize(width: 2, height: 2)
            r.wings = -8
            r.smile = 0.45
            return r
        }()

        /// Looking up at the knot he made, a hand at the back of his head.
        static let tangled: MercRig = {
            var r = MercRig()
            r.head = -8
            r.headShift = CGSize(width: 0, height: -1.5)
            r.look = CGSize(width: 2, height: 0)
            r.gaze = CGSize(width: 1.6, height: -1.4)
            r.wings = 26
            r.browTilt = 12
            r.smile = -0.45
            r.rightArm = .reach(CGPoint(x: 113, y: 72), from: CGPoint(x: 107, y: 103))
            return r
        }()

        /// The top of the greeting: arm up beside his face.
        static let waving: MercRig = {
            var r = MercRig()
            r.head = -5
            r.look = CGSize(width: 1, height: 0)
            r.brow = 1.8
            r.smile = 1
            r.mouthOpen = 0.55
            r.wings = 10
            r.rightArm = .reach(CGPoint(x: 133, y: 85), from: CGPoint(x: 106, y: 103), wrist: 0, open: 1)
            return r
        }()

        /// In the air toward the viewer's right (`side` 1) or left (-1).
        /// The flight turns the whole of him; this is what trails.
        static func flying(_ side: Double) -> MercRig {
            var r = MercRig()
            r.look = CGSize(width: 4 * side, height: 1)
            r.gaze = CGSize(width: 2.6 * side, height: 1.4)
            r.head = -6 * side
            r.wings = 40
            r.smile = 0.6
            r.brow = 1
            let back = MercArm(shoulder: CGPoint(x: 105, y: 102), upper: 46, fore: 62)
            let across = MercArm(shoulder: CGPoint(x: 104, y: 103), upper: 8, fore: -14)
            r.rightArm = side > 0 ? across : back
            r.leftArm = side > 0 ? back : across
            r.leftLeg = -26 * side
            r.rightLeg = -34 * side
            r.shadowOpacity = 0
            return r
        }
    }
}
