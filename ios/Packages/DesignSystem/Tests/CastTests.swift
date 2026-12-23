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
        for task in [CastTask.general, .evidence, .debate] {
            #expect(CastMember.performing(task, showsHint: true) == .sol)
            #expect(CastMember.performing(task, showsHint: true, isQuiet: true) == .merc)
        }
    }

    @Test("Role labels")
    func labels() {
        #expect(CastMember.allCases.map(\.label) == ["Merc", "Mina · Sources", "Mars · Debate", "Sol · Hint"])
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
    private static let helpers: [CastMember] = [.mina, .mars, .sol]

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

    @Test("Nobody grins at a miss")
    func missIsNotMocked() {
        for member in Self.helpers where member != .sol {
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

    @Test("Their size follows the event: 56 waiting, 46 speaking, on the ground of the place")
    func sizes() throws {
        for (event, visible) in [(MercEvent.firstTokenWait, 56.0), (.streaming(tick: 1), 46)] {
            var state = MercMotionState(now: 0)
            _ = state.apply(event, MercContext(now: 0))
            let performer = MercPerformer()
            var last: CastFigure?
            for i in 0..<60 {
                last = performer.frame(state, cast: turn(.mars, from: nil, at: 0), map: map(), now: Double(i) / 60, reduceMotion: false, lowPower: false).cast.first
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
