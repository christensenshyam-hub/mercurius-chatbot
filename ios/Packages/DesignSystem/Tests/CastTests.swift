import SwiftUI
import Testing
@testable import DesignSystem

@Suite("The cast: who performs")
struct CastMappingTests {
    @Test("Each task has one owner, a hint goes to Sol, and a quiet screen is Merc's")
    func mapping() {
        #expect(CastMember.performing(.general) == .merc)
        #expect(CastMember.performing(.evidence) == .mina)
        #expect(CastMember.performing(.debate) == .mars)
        #expect(CastMember.performing(.discussion) == .luna)
        for task in [CastTask.general, .evidence, .debate, .discussion] {
            #expect(CastMember.performing(task, showsHint: true) == .sol)
            #expect(CastMember.performing(task, showsHint: true, isQuiet: true) == .merc)
        }
    }

    @Test("A name and nothing after it")
    func names() {
        #expect(CastMember.allCases.map(\.name) == ["Merc", "Mina", "Mars", "Sol", "Luna"])
    }

    @Test("The outlines parse to closed shapes of the design's size")
    func paths() {
        let path = Path(cast: "M-10 -2 Q0 0 10 -2 L8 11 C 1 2 3 4 0 11Z")
        #expect(path.boundingRect.minX == -10 && path.boundingRect.maxX == 10)
    }
}

@Suite("The cast: acting")
struct CastActingTests {
    private static let cues: [CastCue] = [.ready, .act, .working, .speaking, .kind, .pleased]
    private static let helpers: [CastMember] = [.mina, .mars, .sol, .luna]

    @Test("A gesture ends where listening begins, so its end is not a jump")
    func endsAtRest() {
        for member in Self.helpers {
            let end = CastActing.moment(member, .act, t: CastActing.actLength + 0.4, now: 0)
            #expect(end.pose.gesture < 0.001 && end.pose.glint < 0.001 && end.pose.open < 0.001)
            #expect(abs(end.pose.lookX) < 0.001 && abs(end.pose.lookY) < 0.001)
            #expect(end.spark == nil)
        }
    }

    @Test("Mina's glasses glint once, with her hand on them, before she reads")
    func mina() {
        let at = { CastActing.moment(.mina, .act, t: $0, now: 0).pose }
        #expect(at(0.94).glint > 0.99 && at(0.94).gesture > 0.99 && at(0.94).lookY < 0.01)
        #expect(at(1.5).lookX < -0.8 && at(2.25).lookX > 0.5 && at(1.8).lookY > 0.99)
        let peaks = stride(from: 0, to: 4, by: 0.01).map { at($0).glint }
        #expect(zip(peaks, peaks.dropFirst()).filter { $0 < 0.5 && $1 >= 0.5 }.count == 1)
    }

    @Test("Mars puts his hand out, takes it down, and then tilts his head to listen")
    func mars() {
        let at = { CastActing.moment(.mars, .act, t: $0, now: 0).pose }
        #expect(at(1).gesture > 0.99 && at(2.05).gesture < 0.01 && at(2.3).tilt > 6.9)
        #expect(at(0.7).open > 0.6 && at(2).open == 0)
    }

    @Test("Sol sends one glint, toward the clue, and rests")
    func sol() {
        let sparks = stride(from: 0, to: 4, by: 0.02).compactMap { CastActing.moment(.sol, .act, t: $0, now: 0).spark }
        #expect(sparks.count > 20)
        #expect(zip(sparks, sparks.dropFirst()).allSatisfy { $1.x >= $0.x && $1.y >= $0.y })
    }

    /// LunaKit's `LunaPose.rest(for:)`: hand, tilt and eyes, for each picture
    /// in its Poses.png. Its ponytail angles are drawn from -2.3.
    @Test("Luna holds the design's six poses")
    func lunaPoses() {
        func holds(_ p: CastPose, _ hand: Double, _ tilt: Double, _ x: Double, _ y: Double, _ hair: Double) -> Bool {
            zip([p.gesture, p.tilt, p.lookX, p.lookY, p.hair - 2.3], [hand, tilt, x, y, hair]).allSatisfy { abs($0 - $1) < 0.02 }
        }
        let still = { CastActing.still(.luna, $0).pose }
        #expect(holds(still(.act), 0.19, 2, 0.25, 0, -2.3), "welcome")
        #expect(holds(still(.ready), 0, 0, 0, 0, -2.3), "listening")
        #expect(holds(still(.working), 0.5, -4, -1, 0.9, -3.8), "thinking")
        #expect(holds(still(.speaking), 0.7, 6, 0.7, 0.1, -4.4), "replying")
        #expect(holds(still(.kind), 0.36, 8, 0.25, 0, -3.4), "reflection")
        #expect(holds(.still, 0, 0, 0, 0, -2.3), "history")
    }

    @Test("Luna takes every opinion alike: the same quiet reflection, and one smile, for hello")
    func lunaIsNeutral() {
        for t in stride(from: 0, to: 4, by: 0.05) {
            #expect(CastActing.moment(.luna, .kind, t: t, now: t) == CastActing.moment(.luna, .pleased, t: t, now: t))
            for cue in Self.cues where cue != .act { #expect(CastActing.moment(.luna, cue, t: t, now: t).pose.open == 0) }
        }
        #expect(CastActing.moment(.luna, .act, t: 0.42, now: 0).pose.open > 0.6)
    }

    @Test("Luna's lake is in the package")
    func lake() throws {
        let picture = try #require(LunaLake.picture)
        #expect(picture.width == 1404 && picture.height == 1230)
    }

    @Test("Daily Debate's cues are Mars's alone, and no other cue makes anyone hop, lean, squash or guard")
    func debateCues() {
        for member in CastMember.allCases where member != .mars && member != .merc {
            for beat in DebateBeat.allCases {
                #expect(CastActing.still(member, .debate(beat)) == CastActing.still(member, .ready), "\(member) \(beat)")
            }
        }
        for cue in Self.cues {
            for t in stride(from: 0.0, to: 4, by: 0.1) {
                let p = CastActing.moment(.mars, cue, t: t, now: t).pose
                #expect([p.hop, p.lean, p.squash, p.guarding] == [0, 0, 0, 0], "\(cue) at \(t)")
            }
        }
        // He takes a gray tile as kindly as in a chat: no smile bigger than
        // for a green one.
        #expect(CastActing.still(.mars, .debate(.gray)).pose.smile <= CastActing.still(.mars, .debate(.green)).pose.smile)
    }

    @Test("Nobody grins at a miss")
    func missIsNotMocked() {
        for member in Self.helpers where member != .sol && member != .luna {
            let p = CastActing.moment(member, .kind, t: 1, now: 0).pose
            #expect(p.smile < 0.7 && p.open == 0 && p.joy == 0 && p.blink >= 0.2)
        }
    }

    @Test("Under Reduce Motion a cue is one picture, whenever it is asked for")
    @MainActor
    func still() {
        for member in Self.helpers {
            for cue in Self.cues {
                let actor = CastActor()
                let a = actor.moment(member, cue, now: 10, isStill: true), b = actor.moment(member, cue, now: 13.7, isStill: true)
                #expect(a == b)
            }
        }
        #expect(CastActing.still(.sol, .act).spark != nil, "the hint's glint stays as a mark")
    }

    @Test("From one cue to any other nothing jumps")
    func continuous() {
        for member in Self.helpers {
            for first in Self.cues {
                for next in Self.cues where next != first {
                    let actor = CastActor()
                    var last: CastPose?
                    for i in 0..<240 {
                        let now = Double(i) / 60
                        let p = actor.moment(member, now < 1.9 ? first : next, now: now, isStill: false).pose
                        if let last {
                            #expect(abs(p.gesture - last.gesture) < 0.3 && abs(p.tilt - last.tilt) < 3.5 && abs(p.lookX - last.lookX) < 0.8,
                                    "\(member) \(first)→\(next) at \(now)")
                        }
                        last = p
                    }
                }
            }
        }
    }

    @Test("Listening doesn't cut a gesture short; a real event does")
    func gestureIsFinished() {
        let actor = CastActor()
        _ = actor.moment(.mars, .act, now: 0, isStill: false)
        #expect(actor.moment(.mars, .ready, now: 1, isStill: false).pose.gesture > 0.99)
        _ = actor.moment(.mars, .working, now: 1.1, isStill: false)
        #expect(actor.moment(.mars, .working, now: 1.5, isStill: false).pose.gesture < 0.01)
    }

    /// `CastView` stops drawing half a second after they are told to rest:
    /// what they show then is what stays.
    @Test("Told to rest mid-gesture, they are at rest in half a second, eyes open", arguments: [CastMember.mina, .mars, .sol, .luna])
    func rests(_ member: CastMember) {
        for tap in stride(from: 0.1, to: 6, by: 0.05) {
            let actor = CastActor()
            for t in stride(from: 0, through: tap, by: 1.0 / 30) { _ = actor.moment(member, .act, now: t, isStill: false) }
            for t in stride(from: tap, to: tap + 0.5, by: 1.0 / 30) { _ = actor.moment(member, .ready, now: t, isStill: false, rests: true) }
            let end = actor.moment(member, .ready, now: tap + 0.5, isStill: false, rests: true)
            #expect(end.pose.gesture < 0.01 && end.pose.blink < 0.01 && end.pose.open < 0.01 && end.spark == nil, "\(member) at \(tap)")
            let later = actor.moment(member, .ready, now: tap + 9, isStill: false, rests: true)
            #expect(later.pose.time == end.pose.time, "the breath waits too")
        }
    }

    @Test("After his own gesture Mars has listened: not a second time. After a reply he does")
    func listensOnce() {
        func tilt(after cue: CastCue) -> Double {
            let actor = CastActor()
            for i in 0...96 { _ = actor.moment(.mars, cue, now: Double(i) / 30, isStill: false) }
            return stride(from: 3.21, to: 5, by: 0.05).map { actor.moment(.mars, .ready, now: $0, isStill: false).pose.tilt }.max() ?? 0
        }
        #expect(tilt(after: .act) < 2)
        #expect(tilt(after: .speaking) > 6)
    }
}

@Suite("The cast: on Merc's stage")
struct CastStageTests {
    private static let home = CGRect(x: 40, y: 200, width: 36, height: 60)

    private func map(_ rects: [MercSpot: CGRect] = [.home: home]) -> MercStageMap {
        MercStageMap(bounds: CGRect(x: 0, y: 0, width: 390, height: 700), rects: rects)
    }

    private func turn(_ member: CastMember, from previous: CastMember?, at: Double, acts: Bool = true) -> CastTurn {
        CastTurn(member: member, previous: previous, at: at, acts: acts)
    }

    @Test("A paused stage shows who it is at once, not who it was")
    func pausedChange() {
        let state = MercMotionState(now: 0, reduceMotion: false)
        for paused in [true, false] {
            let performer = MercPerformer()
            _ = performer.frame(state, map: map(), now: 0.98, reduceMotion: false, lowPower: false)
            let first = performer.frame(state, cast: turn(.mars, from: .merc, at: 1), map: map(), now: 1,
                                        reduceMotion: false, lowPower: false, isStill: paused)
            #expect(first.drawn == (paused ? .mars : .merc))
            if paused { #expect(first.figure == nil && first.cast.first?.opacity == 1) }
        }
    }

    @Test("An old page's late goodbye doesn't stop the new one") @MainActor
    func lateGoodbye() {
        let motion = MercMotion(), old = UUID(), new = UUID()
        motion.setVisible(true, in: old)
        motion.setVisible(true, in: new)
        motion.setVisible(false, in: old)
        #expect(motion.isVisible)
        motion.setVisible(false, in: new)
        #expect(!motion.isVisible)
        motion.setVisible(true, in: new)
        #expect(motion.isVisible)
    }

    @Test("One leaves before the other is there, and one is left")
    func oneAtATime() {
        let performer = MercPerformer(), state = MercMotionState(now: 0)
        func frame(_ t: Double) -> MercFrame {
            performer.frame(state, cast: turn(.sol, from: .merc, at: 1), map: map(), now: 1 + t, reduceMotion: false, lowPower: false)
        }
        for i in 0..<30 {
            let f = frame(Double(i) / 60)
            #expect((f.figure?.opacity ?? 0) + (f.cast.first?.opacity ?? 0) < 1.05)
        }
        let after = frame(0.6)
        #expect(after.figure == nil && after.cast.count == 1 && after.cast[0].member == .sol && after.cast[0].opacity == 1)
    }

    @Test("Merc comes back where he belongs")
    func back() {
        let performer = MercPerformer(), state = MercMotionState(now: 0)
        for i in 0..<40 {
            _ = performer.frame(state, cast: turn(.sol, from: .merc, at: 1), map: map(), now: 1 + Double(i) / 60, reduceMotion: false, lowPower: false)
        }
        let after = performer.frame(state, cast: turn(.merc, from: .sol, at: 2), map: map(), now: 2.5, reduceMotion: false, lowPower: false)
        #expect(after.cast.isEmpty && after.figure?.opacity == 1)
    }

    /// The next reply is another place, though it is "home" too.
    @Test("A send: Mars comes in at the new reply, and Sol isn't drawn where he never stood")
    func sends() {
        var state = MercMotionState(now: 0)
        let mars = MercPerformer()
        for i in 0..<60 {
            _ = mars.frame(state, cast: turn(.mars, from: nil, at: 0), map: map(), now: Double(i) / 60, reduceMotion: false, lowPower: false)
        }
        let sol = MercPerformer()
        for i in 0..<60 {
            _ = sol.frame(state, cast: turn(.sol, from: .merc, at: 0), map: map(), now: Double(i) / 60, reduceMotion: false, lowPower: false)
        }
        _ = state.apply(.messageSent, MercContext(now: 1))
        let next = map([.home: CGRect(x: 40, y: 420, width: 36, height: 60)])
        func marsAt(_ t: Double) -> Double {
            mars.frame(state, cast: turn(.mars, from: nil, at: 0), map: next, now: t, reduceMotion: false, lowPower: false).cast.first?.opacity ?? 0
        }
        #expect(marsAt(1.001) < 0.05)
        #expect(marsAt(1.3) == 1)
        #expect(sol.frame(state, cast: turn(.merc, from: .sol, at: 1), map: next, now: 1.02, reduceMotion: false, lowPower: false).cast.isEmpty)
    }

    @Test("Their size follows the event: 56 waiting, 46 speaking, on the ground of the place", arguments: [CastMember.mars, .luna])
    func sizes(_ member: CastMember) throws {
        for (event, visible) in [(MercEvent.firstTokenWait, 56.0), (.streaming(tick: 1), 46)] {
            var state = MercMotionState(now: 0)
            _ = state.apply(event, MercContext(now: 0))
            let performer = MercPerformer()
            var last: CastFigure?
            for i in 0..<60 {
                last = performer.frame(state, cast: turn(member, from: nil, at: 0), map: map(), now: Double(i) / 60, reduceMotion: false, lowPower: false).cast.first
            }
            let f = try #require(last)
            #expect(abs(f.height - visible) < 0.1 && f.feet == 260 && f.x == 58)
        }
    }

    @Test("Under Reduce Motion they change places at once")
    func reduced() {
        let f = MercPerformer().frame(MercMotionState(now: 0, reduceMotion: true), cast: turn(.mina, from: .merc, at: 1), map: map(),
                                      now: 1, reduceMotion: true, lowPower: false)
        #expect(f.figure == nil && f.cast.first?.opacity == 1)
    }

    @Test("Nobody is drawn without a place")
    func noPlace() {
        let f = MercPerformer().frame(MercMotionState(now: 0), cast: turn(.mars, from: nil, at: 0), map: map([:]), now: 1,
                                      reduceMotion: false, lowPower: false)
        #expect(f.figure == nil && f.cast.isEmpty)
    }
}

@Suite("Hello again")
struct MercReturnTests {
    private func frame(_ state: MercMotionState, _ t: Double) -> MercFrame {
        let map = MercStageMap(bounds: CGRect(x: 0, y: 0, width: 390, height: 700),
                               rects: [.home: CGRect(x: 135, y: 200, width: 119, height: 134)], fits: [.home: .fill])
        return MercChoreography.frame(state, map: map, now: t, reduceMotion: false, lowPower: false)
    }

    @Test("0.48 s, at the size he has, and then he is as he was")
    func plays() throws {
        var state = MercMotionState(now: 0)
        #expect(state.apply(.returned, MercContext(now: 0)).started.map(\.move) == [.glance])
        let rest = try #require(frame(MercMotionState(now: 0), 0.1).figure)
        for i in 0...28 {
            let f = try #require(frame(state, Double(i) / 60).figure)
            #expect(abs(f.height - rest.height) < 0.01 && f.x == rest.x && f.feet == rest.feet)
        }
        #expect(frame(state, 0.1).particles.count == 1 && frame(state, 0.45).particles.isEmpty)
        #expect(try #require(frame(state, 0.23).figure).rig.eyeOpen < 0.3)
        _ = state.advance(MercContext(now: 0.49))
        #expect(state.isAtRest)
    }

    @Test("Never over something that is going on, and never kept for later")
    func dropped() {
        for event: MercEvent in [.messageSent, .firstTokenWait, .streaming(tick: 1), .composerFocused(true), .errorShown, .firstTryCorrect,
                                 .yourTurnOpened, .cardReady(onScreen: true)] {
            var state = MercMotionState(now: 0)
            _ = state.apply(event, MercContext(now: 0))
            let before = state
            let outcome = state.apply(.returned, MercContext(now: 0.01))
            #expect(outcome.refused && outcome.started.isEmpty && state == before, "\(event)")
        }
        var still = MercMotionState(now: 0, reduceMotion: true)
        #expect(still.apply(.returned, MercContext(now: 0, reduceMotion: true)).refused)
        var away = MercMotionState(now: 0, isOffstage: true)
        #expect(away.apply(.returned, MercContext(now: 0)).refused && away.isOffstage)
    }

    @Test("Beside a card that is done with he says it too; not beside an open one, nor with the keyboard up")
    func besideACard() {
        var state = MercMotionState(now: 0), t = 0.0
        func wait() { for _ in 0..<120 { t += 1.0 / 30; _ = state.advance(MercContext(now: t)) } }
        _ = state.apply(.messageSent, MercContext(now: t)); wait()
        _ = state.apply(.streaming(tick: 1), MercContext(now: t)); wait()
        _ = state.apply(.streamEnded, MercContext(now: t))
        _ = state.apply(.cardReady(onScreen: true), MercContext(now: t)); wait()
        #expect(state.place == .besideCard)
        var open = state
        #expect(open.apply(.returned, MercContext(now: t)).refused)
        _ = state.apply(.cardClosed, MercContext(now: t))
        _ = state.apply(.laterCorrect, MercContext(now: t)); wait()
        var typing = state
        _ = typing.apply(.composerFocused(true), MercContext(now: t))
        #expect(typing.apply(.returned, MercContext(now: t)).refused)
        #expect(state.apply(.returned, MercContext(now: t)).started.map(\.move) == [.glance])
        #expect(state.place == .besideCard)
    }

    @Test("A page that opens on an open clue has its place at the card, with nothing delivered again")
    func clueReopened() {
        var state = MercMotionState(now: 0, isAtOpenCard: true)
        #expect(state.place == .besideCard && state.isCardOpen)
        #expect(state.reaction == nil && state.pose == nil && state.companions.isEmpty)
        // The answer goes on from there as it always does.
        _ = state.apply(.cardClosed, MercContext(now: 1))
        #expect(!state.isCardOpen)
        _ = state.apply(.messageSent, MercContext(now: 2))
        #expect(state.place == .home)
    }

    @Test("A touch or a send ends it at once")
    func yields() {
        var state = MercMotionState(now: 0)
        _ = state.apply(.returned, MercContext(now: 0))
        var sent = state
        let touched = state.touch(MercContext(now: 0.1))
        #expect(touched && state.isAtRest)
        _ = sent.apply(.messageSent, MercContext(now: 0.1))
        #expect(sent.reaction?.move == .dash)
    }

    @Test("It has no haptic")
    func silent() { #expect(MercHaptic.haptic(for: .returned) == nil) }
}

@Suite("Hello again, once per opening")
@MainActor
struct MercReturnOwnerTests {
    private func settle() async { try? await Task.sleep(for: .milliseconds(120)) }
    private func owner(isOff: Bool = false) -> MercReturn { MercReturn(isOff: isOff, settles: .milliseconds(10)) }

    @Test("A cold opening and each real return, once, however often the app says it is active")
    func once() async {
        let merc = owner()
        merc.cameForward()
        merc.opened(isActive: true)
        merc.cameForward()
        await settle()
        #expect(merc.count == 1)
        // A permission dialog, Control Center: never in the background.
        merc.cameForward()
        merc.cameForward()
        await settle()
        #expect(merc.count == 1)
        merc.wentAway()
        merc.wentAway()
        merc.cameForward()
        merc.cameForward()
        await settle()
        #expect(merc.count == 2)
    }

    @Test("A link before or just after the return, or First Light, takes that opening's greeting, not the next")
    func skipped() async {
        let merc = owner()
        merc.skip()
        merc.opened(isActive: true)
        await settle()
        #expect(merc.count == 0)
        merc.wentAway()
        merc.cameForward()
        merc.skip()
        await settle()
        #expect(merc.count == 0)
        merc.wentAway()
        merc.cameForward()
        await settle()
        #expect(merc.count == 1)
    }

    /// The usual cold open: the app is active before the first page is up, and
    /// whoever sets the page up still has the phase from before that.
    @Test("In front before there is a page: he says it when the page comes, and not again for Control Center")
    func activeFirst() async {
        let merc = owner()
        merc.cameForward()
        merc.opened(isActive: false)
        await settle()
        #expect(merc.count == 1)
        merc.cameForward()
        await settle()
        #expect(merc.count == 1)
        let hidden = owner()
        hidden.cameForward()
        hidden.wentAway()
        hidden.opened(isActive: false)
        await settle()
        #expect(hidden.count == 0)
    }

    @Test("Left again before the page is still: nothing plays behind the student's back")
    func leftAgain() async {
        let merc = owner()
        merc.opened(isActive: true)
        merc.wentAway()
        await settle()
        #expect(merc.count == 0)
    }

    @Test("Off, it says nothing")
    func off() async {
        let merc = owner(isOff: true)
        merc.opened(isActive: true)
        await settle()
        #expect(merc.count == 0)
    }
}
