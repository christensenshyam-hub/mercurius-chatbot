import SwiftUI
import Testing
@testable import DesignSystem

/// Merc's sizes, by what he is there for. The table is the design's; these
/// check that the drawing really is that big and that nothing changes it on
/// the way.
@Suite("Merc's sizes")
struct MercSizeTests {
    private static let bounds = CGRect(x: 0, y: 0, width: 375, height: 600)

    private func figure(_ events: [MercEvent], _ rects: [MercSpot: CGRect], fits: [MercSpot: MercFit] = [:],
                        after: TimeInterval = 0.4, reduceMotion: Bool = false) throws -> MercFigure {
        var now: TimeInterval = 100
        func context() -> MercContext { MercContext(now: now, reduceMotion: reduceMotion) }
        var state = MercMotionState(now: now, reduceMotion: reduceMotion)
        for event in events { _ = state.apply(event, context()) }
        let end = now + after
        while now < end {
            now = min(now + 1.0 / 60, end)
            _ = state.advance(context())
        }
        let map = MercStageMap(bounds: Self.bounds, rects: rects, fits: fits)
        return try #require(MercChoreography.frame(state, map: map, now: now, reduceMotion: reduceMotion, lowPower: false).figure)
    }

    @Test("The table, inside its own ranges")
    func table() {
        let table: [MercRole: (CGFloat, ClosedRange<CGFloat>)] = [
            .onboarding: (130, 120...140), .thinking: (56, 52...60), .writing: (46, 44...48), .asking: (60, 56...64),
            .correct: (62, 60...64), .landing: (126, 120...132), .milestone: (120, 110...130), .history: (26, 24...28),
        ]
        #expect(Set(table.keys) == Set(MercRole.allCases))
        for (role, row) in table {
            #expect(MercSpec.size(role) == .init(target: row.0, range: row.1))
            #expect(row.1.contains(row.0))
            #expect(abs(MercSpec.visibleHeight(art: MercSpec.artHeight(role)) - row.0) < 0.001)
        }
    }

    @Test("Each state is the size of its part, moving or not", arguments: [false, true])
    func states(_ still: Bool) throws {
        let home = CGRect(x: 14, y: 200, width: 36, height: 60), slot = CGRect(x: 30, y: 300, width: 44, height: 82)
        let page: [MercSpot: CGRect] = [.home: home, .besideCard: slot]
        func visible(_ events: [MercEvent], after: TimeInterval = 0.4) throws -> Double {
            try figure(events, page, after: after, reduceMotion: still).visible
        }
        #expect(try abs(visible([.firstTokenWait]) - 56) < 0.01)
        #expect(try abs(visible([.streaming(tick: 1)]) - 46) < 0.01)
        #expect(try abs(visible([.streaming(tick: 1), .streamEnded]) - 46) < 0.01)
        #expect(try abs(visible([.cardReady(onScreen: true)], after: 1) - 60) < 0.01)
        #expect(try abs(visible([.cardReady(onScreen: true), .cardClosed, .firstTryCorrect], after: still ? 0.5 : 0.88) - 62) < 0.6)
        // Back to the size he waits at when it is over.
        #expect(try abs(visible([.cardReady(onScreen: true), .cardClosed, .firstTryCorrect], after: 2.5) - 60) < 0.01)
    }

    /// White iPhone page. His part never changes his size there, so a reply
    /// that is thought about, written and done has him as tall throughout.
    @Test("Beside a reply on white he has one size whatever he does, and his own size at a card", arguments: [false, true])
    func steady(_ still: Bool) throws {
        let page: [MercSpot: CGRect] = [.home: CGRect(x: 14, y: 200, width: 36, height: 60), .besideCard: CGRect(x: 30, y: 300, width: 44, height: 82)]
        func visible(_ events: [MercEvent], after: TimeInterval = 0.4) throws -> Double {
            try figure(events, page, fits: [.home: .steady, .panel: .steady], after: after, reduceMotion: still).visible
        }
        let size = Double(MercSpec.besideReply(.merc))
        // Over the 44 under which he is only a face, and over the kit's 35.
        #expect(size == 48)
        for events: [MercEvent] in [[.firstTokenWait], [.streaming(tick: 1)], [.streaming(tick: 1), .streamEnded], [.streaming(tick: 1), .streamEnded, .firstTryCorrect]] {
            for after in [0.1, 0.3, 0.5, 1, 3] { #expect(try abs(visible(events, after: after) - size) < 0.01, "\(events) \(after)") }
        }
        #expect(try abs(visible([.cardReady(onScreen: true)], after: 1) - 60) < 0.01)
        let low = try figure([.streaming(tick: 1)], [.home: CGRect(x: 14, y: 200, width: 36, height: 45)], fits: [.home: .steady])
        #expect(abs(low.visible - 45) < 0.01)
    }

    @Test("Mina, Mars and Luna are 66 to 70 beside a reply on white, waiting or speaking, and whole under the top of the page",
          arguments: [CastMember.mina, .mars, .luna])
    func tall(_ member: CastMember) throws {
        #expect((66...70).contains(MercSpec.besideReply(member)))
        var turn = CastTurn()
        (turn.member, turn.at) = (member, 0)
        /// `over`: how far his soles are under the top of the window.
        func height(_ event: MercEvent, over: Double) throws -> Double {
            var state = MercMotionState(now: 0)
            _ = state.apply(event, MercContext(now: 0))
            let performer = MercPerformer(), feet = 40 + over
            let map = MercStageMap(bounds: CGRect(x: 0, y: 0, width: 400, height: 800), window: CGRect(x: 0, y: 40, width: 400, height: 600),
                                   rects: [.home: CGRect(x: 20, y: feet - 70, width: 52, height: 70)], fits: [.home: .steady])
            var last: CastFigure?
            for i in 0..<60 {
                last = performer.frame(state, cast: turn, map: map, now: Double(i) / 60, reduceMotion: false, lowPower: false, byHand: false).cast.first
            }
            let f = try #require(last)
            #expect(f.feet == feet && f.x == 46)
            return f.height
        }
        for event in [MercEvent.firstTokenWait, .streaming(tick: 1)] {
            #expect(try abs(height(event, over: 200) - 68) < 0.1)
            // Between Merc's size and theirs: his would fit, theirs is cut to fit.
            #expect(try height(event, over: 58) <= 57.1)
        }
    }

    @Test("In a lower place he is as tall as the room, and never taller than his part")
    func fallback() throws {
        for room in [CGFloat(20), 40, 52, 56, 90] {
            let home = CGRect(x: 14, y: 200, width: 36, height: room)
            let thinking = try figure([.firstTokenWait], [.home: home])
            #expect(abs(thinking.visible - Double(min(room, 56))) < 0.01)
            #expect(abs(thinking.feet - Double(home.maxY)) < 0.01)
        }
        #expect(MercSpec.visible(.correct, room: 60) == 60)
        #expect(MercSpec.visible(.correct, room: -5) == 0)
    }

    @Test("With no room to grow, a right answer is celebrated at the size he has")
    func celebratesInPlace() throws {
        let slot = CGRect(x: 30, y: 300, width: 44, height: 60)
        let page: [MercSpot: CGRect] = [.home: CGRect(x: 14, y: 200, width: 36, height: 60), .besideCard: slot]
        for t in stride(from: 0.0, through: 1.2, by: 0.05) {
            let figure = try figure([.cardReady(onScreen: true), .cardSeen, .cardClosed, .firstTryCorrect], page, after: 0.6 + t)
            #expect(figure.visible <= 60.001)
        }
    }

    /// The list may scroll under a celebration, or stop with little room over
    /// his head: he is all there, only smaller. By hand he goes with the page.
    @Test("Near the top of the window he is as tall as what is left there")
    func window() throws {
        var state = MercMotionState(now: 1000), now = 1000.0
        func context() -> MercContext { MercContext(now: now, reduceMotion: false) }
        let performer = MercPerformer()
        func figure(top: Double, _ now: Double) throws -> MercFigure {
            let map = MercStageMap(bounds: CGRect(x: 0, y: 0, width: 400, height: 800),
                                   window: CGRect(x: 0, y: 40, width: 400, height: 600),
                                   rects: [.home: CGRect(x: 10, y: top, width: 44, height: 82)])
            return try #require(performer.frame(state, map: map, now: now, reduceMotion: false, lowPower: false).figure)
        }
        #expect(try abs(figure(top: 200, now).visible - 46) < 0.5)
        _ = state.apply(.firstTryCorrect, context())
        // Up by 158 in 0.3 s, while he celebrates: 44 are left over his soles.
        var last = 0.0
        for i in 0...60 {
            now = 1000 + Double(i) / 60
            _ = state.advance(context())
            let f = try figure(top: 200 - 158 * min(Double(i) / 18, 1) - 40, now)
            #expect(f.feet - f.visible >= 39, "cut off at \(i)")
            if i > 0 { #expect(abs(f.visible - last) < 9, "a jump at \(i): \(last) to \(f.visible)") }
            last = f.visible
        }
        #expect(abs(last - 43) < 1.5)
        // Back down: his own size again, on the spring and not at once.
        #expect(try figure(top: 200, now + 0.016).visible < 45.5)
        #expect(try abs(figure(top: 200, now + 0.6).visible - 46) < 0.5)
        // Scrolled by hand at rest: as he is, until the page stops.
        now += 1
        for i in 0..<20 { #expect(try abs(figure(top: 200 - Double(i) * 9, now + Double(i) / 60).visible - 46) < 0.6) }
        let stopped = now + 19.0 / 60
        _ = try figure(top: 29, stopped + 0.2)
        #expect(try figure(top: 29, stopped + 0.7).visible < 46.6)
    }

    /// No frame comes after the last scroll then, so that one has to be right.
    @Test("Under Reduce Motion he fits the room left there at once")
    func windowReduced() throws {
        let state = MercMotionState(now: 1000, reduceMotion: true), performer = MercPerformer()
        func visible(top: Double, _ now: Double) throws -> Double {
            let map = MercStageMap(bounds: CGRect(x: 0, y: 0, width: 400, height: 800),
                                   window: CGRect(x: 0, y: 40, width: 400, height: 600),
                                   rects: [.home: CGRect(x: 10, y: top, width: 44, height: 82)])
            return try #require(performer.frame(state, map: map, now: now, reduceMotion: true, lowPower: false).figure).visible
        }
        #expect(try abs(visible(top: 200, 1000) - 46) < 0.5)
        _ = try visible(top: 60, 1000.1)
        #expect(try abs(visible(top: -5, 1000.116) - 36) < 1)
    }

    /// A stage with a clear way up from the composer.
    private func open(_ rects: [MercSpot: CGRect], peeks: Bool = false) -> MercStageMap {
        MercStageMap(bounds: CGRect(x: 0, y: 0, width: 400, height: 800), rects: rects, peeksElsewhere: peeks)
    }

    @Test("The trail fades where he flew, after he has landed", arguments: [MercVariant.full, .short])
    func trailStays(variant: MercVariant) throws {
        var state = MercMotionState(now: 1000)
        func context(_ now: Double) -> MercContext {
            MercContext(now: now, reduceMotion: false, hasPlayed: { _ in variant == .short })
        }
        _ = state.apply(.messageSent, context(1000))
        _ = state.apply(.firstTokenWait, context(1000))
        let performer = MercPerformer(), ends = try #require(state.reaction).endsAt
        let map = open([.home: CGRect(x: 10, y: 100, width: 36, height: 60), .composer: CGRect(x: 0, y: 700, width: 400, height: 1)])
        var before: CGPoint?, seen = 0
        for i in 0...60 {
            let now = 1000 + Double(i) / 120
            _ = state.advance(context(now))
            let trail = performer.frame(state, map: map, now: now, reduceMotion: false, lowPower: false).trail.points
            guard let tail = trail.first(where: { $0.life > 0.02 }) else { continue }
            let at = CGPoint(x: tail.x, y: tail.y)
            if now > ends { seen += 1 }
            if let before { #expect(hypot(at.x - before.x, at.y - before.y) < 110, "the trail jumped at \(i)") }
            before = at
        }
        #expect(seen > 4)
    }

    @Test("From the pill to the card he comes up there, never at once")
    func afterThePeek() throws {
        var state = MercMotionState(now: 1000)
        func context(_ now: Double) -> MercContext { MercContext(now: now, reduceMotion: false) }
        _ = state.apply(.cardReady(onScreen: false), context(1000))
        let performer = MercPerformer()
        let rects: [MercSpot: CGRect] = [.home: CGRect(x: 10, y: 100, width: 36, height: 60), .besideCard: CGRect(x: 20, y: 400, width: 44, height: 82)]
        for i in 0...60 { _ = performer.frame(state, map: open(rects, peeks: true), now: 1000 + Double(i) / 60, reduceMotion: false, lowPower: false) }
        _ = state.apply(.cardSeen, context(1001.02))
        let first = try #require(performer.frame(state, map: open(rects), now: 1001.02, reduceMotion: false, lowPower: false).figure)
        #expect(first.opacity < 0.05)
        var last = first
        for i in 1...40 {
            last = try #require(performer.frame(state, map: open(rects), now: 1001.02 + Double(i) / 60, reduceMotion: false, lowPower: false).figure)
        }
        #expect(last.opacity == 1 && abs(last.feet - 482) < 0.5)
    }

    @Test("Reduce Motion: he leaves a place as big as he was there")
    func reducedLeaves() throws {
        var state = MercMotionState(now: 1000, reduceMotion: true)
        func context(_ now: Double) -> MercContext { MercContext(now: now, reduceMotion: true) }
        let map = open([.home: CGRect(x: 10, y: 600, width: 44, height: 60), .perch: CGRect(x: 0, y: 300, width: 400, height: 1)])
        _ = state.apply(.yourTurnOpened, context(1000))
        _ = state.advance(context(1001))
        let performer = MercPerformer()
        let sat = try #require(performer.frame(state, map: map, now: 1001, reduceMotion: true, lowPower: false).figure)
        _ = state.apply(.yourTurnSubmitted, context(1002))
        let leaves = try #require(performer.frame(state, map: map, now: 1002, reduceMotion: true, lowPower: false).figure)
        #expect(abs(sat.height - leaves.height) < 0.01)
    }

    @Test("With no figure on the page before, a blocked way has him rise at his place only")
    func risesOnly() throws {
        var state = MercMotionState(now: 1000)
        _ = state.apply(.messageSent, MercContext(now: 1000, reduceMotion: false))
        let performer = MercPerformer()
        let home = CGRect(x: 10, y: 100, width: 36, height: 60)
        let map = MercStageMap(bounds: CGRect(x: 0, y: 0, width: 400, height: 800),
                               rects: [.home: home, .composer: CGRect(x: 0, y: 700, width: 400, height: 1)],
                               keepClear: [CGRect(x: 0, y: 162, width: 400, height: 30)])
        for i in 0...30 {
            guard let f = performer.frame(state, map: map, now: 1000 + Double(i) / 60, reduceMotion: false, lowPower: false).figure else { continue }
            #expect(abs(f.x - home.midX) < 1 && abs(f.feet - home.maxY) < 10, "elsewhere at \(i): \(f.x), \(f.feet)")
        }
    }

    @Test("A change of size is one gentle spring, over in 240 ms and only once past the end")
    func resize() {
        #expect((0.18...0.26).contains(MercSpec.resize))
        #expect(MercChoreography.resize(0) == 0 && MercChoreography.resize(MercSpec.resize) == 1)
        #expect(MercChoreography.resize(5) == 1)
        let samples = (0...240).map { MercChoreography.resize(Double($0) / 1000) }
        #expect(samples.max()! < 1.04)
        // Up, and at most one way back.
        let turns = zip(samples, samples.dropFirst()).map { $1 - $0 }.filter { abs($0) > 1e-5 }
        #expect(zip(turns, turns.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count <= 1)
    }

    @Test("Text that keeps coming never starts the move or the size again")
    func tokens() throws {
        var state = MercMotionState(now: 0)
        let first = state.apply(.streaming(tick: 1), MercContext(now: 0))
        #expect(first.started.count == 1)
        for i in 2..<200 {
            let next = state.apply(.streaming(tick: i), MercContext(now: Double(i) * 0.03))
            #expect(next.started.isEmpty)
        }
        #expect(state.current.startedAt == 0)
    }

    @Test("Off the stage until his entrance: the first frame anyone sees is the first of it")
    func offstage() {
        var state = MercMotionState(now: 0, isOffstage: true)
        let map = MercStageMap.inline(size: MercSpec.artHeight(.onboarding))
        func frame(_ now: Double) -> MercFrame {
            MercChoreography.frame(state, map: map, now: now, reduceMotion: false, lowPower: false)
        }
        #expect(frame(0) == MercFrame())
        #expect(!state.needsFrames(reduceMotion: false))
        _ = state.apply(.onboardingShown, MercContext(now: 1))
        #expect(frame(1).figure?.opacity == 0)
        #expect((frame(1.05).figure?.x ?? 99) < 40)
        // The page coming round again doesn't bring him in twice.
        #expect(state.apply(.onboardingShown, MercContext(now: 1.2)).started.isEmpty)
    }

    @Test("The greeting: landed by 400 ms, one wave, and the arm is down inside a second")
    func greeting() throws {
        var state = MercMotionState(now: 0, isOffstage: true)
        _ = state.apply(.onboardingShown, MercContext(now: 0))
        let map = MercStageMap.inline(size: MercSpec.artHeight(.onboarding))
        func figure(_ now: Double) throws -> MercFigure {
            var state = state
            _ = state.advance(MercContext(now: now))
            return try #require(MercChoreography.frame(state, map: map, now: now, reduceMotion: false, lowPower: false).figure)
        }
        #expect((0.8...1.0).contains(MercMove.flyIn.duration(.full)))
        let home = try figure(3)
        for t in stride(from: 0.41, through: 1.4, by: 0.03) {
            #expect(try abs(figure(t).feet - home.feet) < 0.01 && abs(figure(t).height - home.height) < 0.01)
        }
        // Up beside his face, then hanging again.
        #expect(try figure(0.62).rig.rightArm.upper > 80)
        #expect(try figure(1).rig.rightArm.upper < 25)
        #expect(abs(home.visible - 130) < 0.01)
    }

    #if os(macOS)
    /// The rows of the picture with anything of Merc in them, in points. His
    /// shadow is left out.
    @MainActor
    private func drawn(_ rig: MercRig, size: CGFloat) throws -> ClosedRange<CGFloat> {
        var rig = rig
        rig.shadowOpacity = 0
        let renderer = ImageRenderer(content: Merc(state: .idle, size: size, rig: rig).padding(size * 0.3))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let rows = (0..<height).filter { y in (0..<width).contains { pixels[(y * width + $0) * 4 + 3] > 96 } }
        let top = CGFloat(try #require(rows.first)) / 2 - size * 0.3, bottom = CGFloat(try #require(rows.last) + 1) / 2 - size * 0.3
        return top...bottom
    }

    @Test("The drawing is as tall as the table says, from wing tip to soles")
    @MainActor
    func measured() throws {
        for role in MercRole.allCases where role != .history {
            let size = MercSpec.artHeight(role)
            let rows = try drawn(.rest, size: size)
            #expect(abs(rows.upperBound - rows.lowerBound - MercSpec.size(role).target) < 1.5, "\(role): \(rows)")
            #expect(abs(rows.upperBound - size * MercSpec.solesShare) < 1.2, "\(role): \(rows)")
        }
    }

    @Test("Every held pose keeps its soles down and stays inside the room kept for him")
    @MainActor
    func posesFit() throws {
        typealias Pose = MercSpec.Pose
        let size: CGFloat = 180
        for (name, pose) in [("listening", Pose.listening), ("thinking", Pose.thinking), ("writing", Pose.writing),
                             ("asking", Pose.asking), ("helping", Pose.helping), ("proud", Pose.proud),
                             ("guarding", Pose.guarding), ("perched", Pose.perched), ("checking", Pose.checking),
                             ("leaning", Pose.leaning)] {
            let rows = try drawn(pose, size: size)
            #expect(abs(rows.upperBound - 177) < 1.5, "\(name): \(rows)")
            #expect(177 - rows.lowerBound < 169 * (1 + MercSpec.reachAbove), "\(name): \(rows)")
        }
    }
    #endif

    @Test("A new layout of the empty chat is a cut; scrolling it is not")
    func cut() {
        let performer = MercPerformer(), state = MercMotionState(now: 100)
        func cut(_ rect: CGRect, _ now: TimeInterval, fit: MercFit = .fill) -> Int {
            performer.frame(state, map: MercStageMap(bounds: Self.bounds, rects: [.home: rect], fits: [.home: fit]), now: now,
                            reduceMotion: false, lowPower: false).cut
        }
        let tall = CGRect(x: 158, y: 40, width: 124, height: 140)
        #expect(cut(tall, 100) == 0)
        #expect(cut(tall.offsetBy(dx: 0, dy: -30), 100.02) == 0)
        // The keyboard: smaller, and beside his greeting.
        let small = CGRect(x: 16, y: 40, width: 75, height: 84)
        #expect(cut(small, 100.04) == 1)
        #expect(cut(small, 100.06) == 1)
        #expect(cut(tall, 101) == 2)
        // A place in a conversation goes along with its list.
        let slot = CGRect(x: 14, y: 200, width: 36, height: 60)
        _ = cut(slot, 102, fit: .part)
        #expect(cut(slot.offsetBy(dx: 40, dy: 0), 102.02, fit: .part) == 2)
    }

    @Test("The empty chat's new layout has him at its size at once, also in the middle of a gesture")
    func cutMidGesture() throws {
        let performer = MercPerformer()
        var state = MercMotionState(now: 100)
        func height(_ rect: CGRect, _ now: TimeInterval) throws -> Double {
            let map = MercStageMap(bounds: Self.bounds, rects: [.home: rect], fits: [.home: .fill])
            return try #require(performer.frame(state, map: map, now: now, reduceMotion: false, lowPower: false).figure).height
        }
        let tall = CGRect(x: 158, y: 40, width: 124, height: 140), small = CGRect(x: 16, y: 40, width: 75, height: 84)
        #expect(try abs(height(tall, 100) - 140) < 0.01)
        _ = state.apply(.longPressed, MercContext(now: 100.1, reduceMotion: false))
        #expect(try abs(height(tall, 100.1) - 140) < 0.01)
        for now in stride(from: 100.12, to: 100.6, by: 1.0 / 60) { #expect(try abs(height(small, now) - 84) < 0.01) }
    }

    /// He stands at the head of the newest answer in a list whose top is at 60.
    private func inList(feet: CGFloat, bottom: CGFloat = 560) -> MercStageMap {
        MercStageMap(bounds: Self.bounds, window: CGRect(x: 0, y: 60, width: 375, height: bottom - 60),
                     rects: [.home: CGRect(x: 14, y: feet - 60, width: 36, height: 60)], fits: [.home: .waiting])
    }

    @Test("The app's own scroll never cuts his head off; a scroll by hand leaves him as he is until it stops")
    func ownScroll() throws {
        let state = MercMotionState(now: 100)
        func run(byHand: Bool) throws -> (cut: Double, tallest: Double, rest: Double) {
            let performer = MercPerformer()
            var cut = 0.0, tallest = 0.0, last = 0.0
            // Up under the bar in 0.3 s, and then still.
            for i in 0...60 {
                let now = 100 + Double(i) / 60, up = min(Double(i) / 18, 1)
                let map = inList(feet: 300 - 204 * CGFloat(1 - pow(1 - up, 2)))
                let figure = try #require(performer.frame(state, map: map, now: now, reduceMotion: false, lowPower: false,
                                                          byHand: byHand && up < 1).figure)
                cut = max(cut, 60 - (figure.feet - figure.visible))
                if up >= 1 { tallest = max(tallest, figure.visible) }
                last = figure.visible
            }
            return (cut, tallest, last)
        }
        let own = try run(byHand: false), hand = try run(byHand: true)
        #expect(own.cut <= 0, "\(own.cut)")
        #expect(abs(own.rest - 35) < 0.01)
        #expect(hand.tallest > 59)
        #expect(abs(hand.rest - 35) < 0.01)
    }

    @Test("The keyboard makes the stage shorter at once; he is there until the screen has followed")
    func shorterStage() throws {
        let performer = MercPerformer(), state = MercMotionState(now: 100)
        func figure(_ map: MercStageMap, _ now: TimeInterval) -> MercFigure? {
            performer.frame(state, map: map, now: now, reduceMotion: false, lowPower: false).figure
        }
        func short(feet: CGFloat) -> MercStageMap {
            var map = inList(feet: feet, bottom: 300)
            map.bounds = CGRect(x: 0, y: 0, width: 375, height: 300)
            return map
        }
        let before = try #require(figure(inList(feet: 480), 100))
        for now in [100.02, 100.06, 100.1] {
            #expect(try abs(#require(figure(short(feet: 480), now)).feet - before.feet) < 1)
        }
        // The page has moved up with him.
        #expect(try abs(#require(figure(short(feet: 280), 100.12)).feet - 280) < 1)
        // If it doesn't, he ends up below it.
        #expect(figure(short(feet: 480), 100.5) == nil)
    }

    @Test("The page's lower end follows the keyboard; it doesn't jump ahead of it")
    func lowerEnd() {
        let performer = MercPerformer(), state = MercMotionState(now: 100)
        func bottom(_ map: MercStageMap, _ now: TimeInterval, isStill: Bool = false) -> CGFloat {
            performer.frame(state, map: map, now: now, reduceMotion: false, lowPower: false, isStill: isStill).bottom
        }
        #expect(bottom(inList(feet: 300), 100) == 560)
        #expect(bottom(inList(feet: 300, bottom: 260), 100.02) == 560)
        let half = bottom(inList(feet: 300, bottom: 260), 100.145)
        #expect(half > 280 && half < 540)
        #expect(bottom(inList(feet: 300, bottom: 260), 100.3) == 260)
        // Pulled down by a finger, it is where the page is.
        #expect(bottom(inList(feet: 300, bottom: 266), 100.32) == 266)
        // A page that grows is there at once: the keyboard going, or a window
        // drawn out by hand.
        for i in 1...10 { #expect(bottom(inList(feet: 300, bottom: 266 + CGFloat(i) * 12), 100.32 + Double(i) / 60) == 266 + CGFloat(i) * 12) }
        // No more frames are coming: straight to the end.
        #expect(bottom(inList(feet: 300, bottom: 200), 100.6, isStill: true) == 200)
        // Without a list the stage is as tall as what is on it.
        let panel = MercStageMap(bounds: Self.bounds, rects: [.home: CGRect(x: 14, y: 100, width: 36, height: 60)])
        #expect(bottom(panel, 100.36) == 600)
    }
}
