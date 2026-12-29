import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import DesignSystem

private typealias C = HandoffCurve

/// The five screens of the build sheet, with their bars.
struct HandoffScreen: CustomTestStringConvertible, Sendable {
    var width: CGFloat, height: CGFloat, top: CGFloat, bottom: CGFloat

    var testDescription: String { "\(Int(width))x\(Int(height))" }
    var size: CGSize { CGSize(width: width, height: height) }
    var room: CGRect { CGRect(x: 0, y: top, width: width, height: height - top - bottom) }

    static let small = HandoffScreen(width: 375, height: 667, top: 20, bottom: 0)
    static let kit = HandoffScreen(width: 390, height: 844, top: 59, bottom: 34)
    static let all = [small, kit, HandoffScreen(width: 430, height: 932, top: 59, bottom: 34),
                      HandoffScreen(width: 820, height: 1180, top: 24, bottom: 20), HandoffScreen(width: 1180, height: 820, top: 24, bottom: 20)]

    static let seats = HandoffSeats(from: CGRect(x: 24, y: 300, width: 44, height: 60), to: CGRect(x: 30, y: 190, width: 45, height: 70))

    func stage(_ script: HandoffScript, seats: HandoffSeats = HandoffScreen.seats, text: HandoffStage.TextSizes = .init()) -> HandoffStage {
        HandoffStage(script, size: size, room: room, seats: seats, text: text)
    }
}

/// Every way in there is.
func handoffScripts(_ kind: HandoffKind) -> [HandoffScript] {
    [.toMars(kind), .toMars(from: .luna, kind), .toLuna(kind), .toLuna(from: .mars, kind),
     .toMerc(from: .mars, mode: "Guide me first", isGuided: true, kind), .toMerc(from: .luna, mode: "Answer first", isGuided: false, kind),
     .toMina(kind), .toSol(kind)]
}

@Suite("Handoff curves")
struct HandoffCurveTests {
    @Test("Each shape goes from 0 to 1 and never turns back")
    func shapes() {
        for (name, shape) in [("smooth", C.smooth), ("out", C.out), ("into", C.into), ("fall", C.fall), ("straight", C.straight)] {
            #expect(shape(0) == 0 && abs(shape(1) - 1) < 1e-9, "\(name)")
            var last = 0.0
            for i in 1...100 {
                let v = shape(Double(i) / 100)
                #expect(v >= last, "\(name) at \(i)%")
                last = v
            }
        }
        #expect(C.out(0.3) > 0.3 && C.into(0.3) < 0.3)
    }

    @Test("Outside its time a part is nothing or all of it")
    func part() {
        #expect(C.part(1, 2, 4) == 0 && C.part(3, 2, 4) == 0.5 && C.part(9, 2, 4) == 1)
        #expect(C.part(1, 2, 2) == 0 && C.part(2, 2, 2) == 1)
        #expect(C.pulse(0, 1, 2, 3, 4) == 0 && C.pulse(2.5, 1, 2, 3, 4) == 1 && C.pulse(5, 1, 2, 3, 4) == 0)
        #expect(abs(C.arc(2, 1, 3) - 1) < 1e-9 && C.arc(1, 1, 3) == 0)
    }

    @Test("A spring starts at 0, goes past 1, and is still within a second")
    func spring() {
        #expect(C.spring(-1) == 0 && C.spring(0) == 0)
        let way = stride(from: 0.0, through: 1, by: 0.01).map { C.spring($0) }
        #expect((way.max() ?? 0) > 1.02 && (way.max() ?? 9) < 1.3)
        #expect(abs(C.spring(1) - 1) < 0.001)
    }

    @Test("A wobble starts and ends at nothing")
    func wobble() {
        #expect(C.wobble(0, 5) == 0 && C.wobble(-1, 5) == 0)
        #expect(abs(C.wobble(1.5, 5)) < 0.001)
        #expect(stride(from: 0.0, through: 1, by: 0.01).allSatisfy { abs(C.wobble($0, 5)) <= 5 })
    }

    @Test("Keys hold at both ends and pass through every one")
    func keys() {
        func at(_ t: Double) -> Double { C.keys(t, .init(1, 4), .init(2, 8), .init(3, 6, C.out)) }
        #expect(at(0) == 4 && at(1) == 4 && at(2) == 8 && at(3) == 6 && at(99) == 6)
        #expect(at(1.5) == 6)
        #expect(at(2.5) < 7, "off at once")
    }

    @Test("Eyes shut on the beat and are open otherwise; a mouth moves with the words alone")
    func faces() {
        #expect(C.blink(2, at: 2) == 1 && C.blink(1.8, at: 2) == 0 && C.blink(2.2, at: 2) == 0)
        for t in stride(from: 8.0, through: 60, by: 0.01) { #expect((0...1).contains(C.blinks(t, from: 8))) }
        #expect(stride(from: 10.0, through: 14, by: 0.01).map { C.blinks($0, from: 8) }.max() ?? 0 > 0.9)
        let words = [1.0, 1.125, 1.25]
        #expect(C.talk(0.9, words) == 0 && C.talk(1.7, words) == 0)
        #expect(words.allSatisfy { C.talk($0 + 0.04, words) > 0.5 })
    }

    @Test("Feet touch the floor with what they had in the air: no jump between the two")
    func landing() {
        #expect(abs(C.landing(0, from: 1.06, depth: 0.3) - C.landing(0.0001, from: 1.06, depth: 0.3)) < 0.01)
        let way = stride(from: 0.0, through: 0.5, by: 0.01).map { C.landing($0, depth: 0.3) }
        #expect((way.min() ?? 1) < 0.85, "it has weight")
        #expect(abs(C.landing(1, depth: 0.3) - 1) < 0.001)
    }
}

@Suite("Handoff words")
struct HandoffWordsTests {
    @Test("Exactly the lines the kit allows, and Mina's as the founder changed it")
    func lines() {
        let mars = HandoffScript.toMars(.full).words
        #expect(mars.said == "You want someone to argue with? That's Mars.")
        #expect([mars.title, mars.line, mars.button] == ["Debate", "Pick a side. I'll take the other.", "Start debating"])
        #expect(HandoffScript.toMars(from: .luna, .full).words.said == "Want someone to push back? That's Mars.")

        let luna = HandoffScript.toLuna(.full).words
        #expect(luna.said == "Want to talk it through? Luna is good at that.")
        #expect([luna.title, luna.line, luna.button] == ["Discussion", "Let's think out loud. No lecture.", "Start talking"])
        #expect(HandoffScript.toLuna(from: .mars, .full).words.said == "Done arguing? Luna will talk it through with you.")

        let answer = HandoffScript.toMerc(from: .mars, mode: "Answer first", isGuided: false, .full).words
        #expect(answer.said == "Want to work something out? Merc is good at that.")
        #expect([answer.title, answer.line, answer.button] == ["Answer first", "Get the answer. Understand the why.", "Start"])
        #expect(HandoffScript.toMerc(from: .mars, mode: "Guide me first", isGuided: true, .full).words.line
                == "One question at a time. You find the answer.")

        let mina = HandoffScript.toMina(.full).words, sol = HandoffScript.toSol(.full).words
        #expect(mina.said == "Let's ask Mina. She asks who says so.")
        #expect([mina.title, mina.line] == ["Evidence", "Who says so? How do they know?"] && mina.button == nil)
        #expect([sol.title, sol.line] == ["Hint", "One nudge. You do the rest."] && sol.said == nil && sol.button == nil)
    }

    @Test("VoiceOver hears one sentence, and the line too the first time")
    func spoken() {
        let script = HandoffScript.toMars(.full)
        #expect(script.announcement(isFirst: false) == "Debate, with Mars")
        #expect(script.announcement(isFirst: true) == "Debate, with Mars. Pick a side. I'll take the other.")
    }

    @Test("A line breaks between sentences first, and every word keeps its place in the row")
    func lettering() {
        let style = HandoffLettering.Style(size: 22, weight: 0.23)
        let one = HandoffLettering("Pick a side. I'll take the other.", style, width: 600, by: .words)
        #expect(one.pieces.count == 7 && one.pieces.map(\.startsSentence) == [false, false, false, true, false, false, false])
        let two = HandoffLettering(HandoffWords.aboutMars, style, width: 342, by: .words)
        #expect(two.size.height == one.size.height * 2)
        let rows = Set(two.pieces.map { Int($0.middle.y / one.size.height) })
        #expect(rows.count == 2 && two.pieces.count == 8)
        for (a, b) in zip(two.pieces, two.pieces.dropFirst()) where !b.startsSentence { #expect(a.box.maxX < b.box.minX) }
        // Centred, and inside the width.
        #expect(two.pieces.allSatisfy { $0.box.minX >= 0 && $0.box.maxX <= 342 })
        let title = HandoffLettering("Debate", .init(size: 56, weight: 0.3, tracking: -0.04), width: 342, by: .letters)
        #expect(title.pieces.count == 6)
        #expect(abs((title.pieces[0].box.minX + title.pieces[5].box.maxX) / 2 - 171) < 4)
    }

    @Test("A long title is set smaller rather than broken")
    func longTitle() {
        let style = HandoffLettering.Style(size: 56, weight: 0.3, tracking: -0.04, lineHeight: 1.04, smallest: 0.6)
        let title = HandoffLettering("Guide me first", style, width: 342, by: .letters)
        #expect(title.pieces.count == 12)
        #expect(title.pieces.allSatisfy { $0.box.minX >= -0.5 && $0.box.maxX <= 342.5 })
        #expect((title.pieces.map(\.box.maxY).max() ?? 0) - (title.pieces.map(\.box.minY).min() ?? 0) < 60, "one line")
    }
}

@Suite("Handoff policy")
struct HandoffPolicyTests {
    private typealias Facts = HandoffPolicy.Facts

    @Test("Full once, short after that")
    func ordinary() {
        for to in [CastMember.mars, .luna, .mina, .sol] {
            #expect(HandoffPolicy.plan(Facts(from: .merc, to: to, isFirst: true)) == .scene(.full))
            #expect(HandoffPolicy.plan(Facts(from: .merc, to: to, isFirst: false)) == .scene(.short))
        }
        #expect(HandoffPolicy.plan(Facts(from: .mars, to: .merc, isFirst: true)) == .scene(.full))
    }

    @Test("Nothing plays where nobody changes, beside help lines, for VoiceOver, or in the night look")
    func none() {
        for isFirst in [true, false] {
            for reduceMotion in [true, false] {
                func facts(_ change: (inout Facts) -> Void) -> Facts {
                    var f = Facts(from: .merc, to: .mars, isFirst: isFirst, reduceMotion: reduceMotion)
                    change(&f)
                    return f
                }
                #expect(HandoffPolicy.plan(facts { $0.to = .merc }) == .none)
                #expect(HandoffPolicy.plan(facts { $0.isQuiet = true }) == .none)
                #expect(HandoffPolicy.plan(facts { $0.voiceOver = true }) == .none)
                #expect(HandoffPolicy.plan(facts { $0.isWhite = false }) == .none)
            }
        }
    }

    @Test("Reduce Motion: the last page once, then only a crossfade")
    func reduceMotion() {
        #expect(HandoffPolicy.plan(Facts(from: .merc, to: .mars, isFirst: true, reduceMotion: true)) == .scene(.still))
        #expect(HandoffPolicy.plan(Facts(from: .merc, to: .mars, isFirst: false, reduceMotion: true)) == .crossfade)
    }

    @Test("At the accessibility text sizes the first one stands still too")
    func hugeText() {
        #expect(HandoffPolicy.plan(Facts(from: .merc, to: .luna, isFirst: true, hasHugeText: true)) == .scene(.still))
        #expect(HandoffPolicy.plan(Facts(from: .merc, to: .luna, isFirst: false, hasHugeText: true)) == .scene(.short))
    }
}

@Suite("Handoff, start to end")
@MainActor
struct HandoffRunTests {
    private final class Time { var now: TimeInterval = 50 }

    private func run(_ script: HandoffScript, _ time: Time, _ onEnd: @escaping (HandoffRun.End) -> Void = { _ in }) -> HandoffRun {
        HandoffRun(script, clock: MercClock(now: { time.now }, sleep: { _ in }), onEnd: onEnd)
    }

    /// A frame, as the view asks for one.
    @discardableResult private func frame(_ run: HandoffRun) -> HandoffMoment {
        let moment = run.moment
        run.note(moment)
        return moment
    }

    @Test("It waits for the button, and then goes to its last frame")
    func button() {
        let time = Time(), run = run(.toMars(.full), time)
        time.now = 53
        #expect(!run.hasBegun && frame(run) == HandoffMoment(0) && run.hasBegun)
        time.now += 60
        #expect(frame(run) == HandoffMoment(60) && run.isPlaying && !run.isLeaving && run.isWaiting)
        run.start()
        run.start()
        #expect(run.isLeaving && run.isPlaying)
        time.now += 0.5
        #expect(frame(run) == HandoffMoment(60.5, left: 0.5) && !run.isWaiting)
        time.now += 0.6
        frame(run)
        #expect(run.end == .played)
    }

    @Test("Pressed before the new page is there, it waits on its own last page and goes as soon as it is")
    func heldUp() {
        let time = Time(), run = HandoffRun(.toMars(.full), clock: MercClock(now: { time.now }, sleep: { _ in }), waitsForPage: true)
        frame(run)
        time.now += 9
        frame(run)
        run.start()
        run.start()
        time.now += 3
        #expect(frame(run).left == nil && run.isHeldUp && !run.isLeaving && run.isPlaying, "the old page doesn't come back")
        run.pageIsReady()
        #expect(run.isLeaving && !run.isHeldUp)
        time.now += 0.5
        #expect(frame(run).left == 0.5)
        time.now += 0.6
        frame(run)
        #expect(run.end == .played)

        // Skip and a change that failed still end it.
        for end in [HandoffRun.End.skipped, .failed] {
            let run = HandoffRun(.toMars(.full), clock: MercClock(now: { time.now }, sleep: { _ in }), waitsForPage: true)
            frame(run)
            run.start()
            run.finish(end)
            #expect(run.end == end)
        }
    }

    @Test("Without a button it goes on by itself", arguments: [HandoffScript.toMars(.short), .toMina(.full), .toSol(.full)])
    func byItself(_ script: HandoffScript) {
        let time = Time(), run = run(script, time), timing = script.timing
        frame(run)
        time.now += timing.hold - 0.01
        frame(run)
        #expect(run.isPlaying && !run.isLeaving)
        time.now += timing.exit + 0.02
        frame(run)
        #expect(run.end == .played && run.isLeaving)
    }

    @Test("A short one holds its colour until the page is there, and nobody lands before that")
    func waits() {
        let time = Time(), run = HandoffRun(.toMars(.short), clock: MercClock(now: { time.now }, sleep: { _ in }), waitsForPage: true)
        let stage = HandoffScreen.kit.stage(.toMars(.short))
        frame(run)
        for _ in 0..<12 {
            time.now += 0.1
            let shown = stage.frame(frame(run))
            #expect(run.isPlaying && !run.isPageReady && shown.arriver == nil)
            if run.moment.time > HandoffShort.covered { #expect(shown.flood != nil) }
        }
        run.pageIsReady()
        time.now += 0.1
        #expect(stage.frame(frame(run)).arriver != nil)
        time.now += 0.55
        #expect(run.isPlaying)
        time.now += 0.1
        frame(run)
        #expect(run.end == .played && !run.wentOnAlone)
    }

    @Test("A page that takes too long is shown again, with whoever has it")
    func tooLong() async {
        let time = Time(), run = HandoffRun(.toMars(.short), clock: MercClock(now: { time.now }, sleep: { _ in }), waitsForPage: true)
        let stage = HandoffScreen.kit.stage(.toMars(.short), seats: HandoffSeats(from: HandoffScreen.seats.from))
        frame(run)
        time.now += HandoffShort.longestHold + 0.01
        #expect(stage.frame(frame(run)).flood != nil && run.wentOnAlone)
        for _ in 0..<8 where run.isPlaying {
            time.now += 0.1
            #expect(stage.frame(frame(run)).arriver == nil)
        }
        #expect(run.end == .played)

        // Never drawn again either: it doesn't stand there.
        let stuck = HandoffRun(.toMars(.short), clock: MercClock(now: { time.now }, sleep: { _ in }), waitsForPage: true)
        frame(stuck)
        time.now += 4
        await stuck.watch(every: .milliseconds(1))
        #expect(stuck.end == .played)
    }

    @Test("It ends once, whatever comes after", arguments: HandoffRun.End.allCases)
    func once(_ first: HandoffRun.End) {
        var ends: [HandoffRun.End] = []
        let time = Time(), run = run(.toMars(.full), time) { ends.append($0) }
        frame(run)
        run.finish(first)
        for end in HandoffRun.End.allCases { run.finish(end) }
        run.start()
        frame(run)
        #expect(ends == [first] && run.end == first && !run.isPlaying && run.isLeaving)
        // Any frame still to come is the very last one: nothing is over the
        // chat.
        #expect(run.moment.left == run.script.timing.exit)
    }

    @Test("A picture that is never drawn, or stops, doesn't stand over the chat")
    func watchdog() async {
        let time = Time(), blank = run(.toMars(.full), time)
        await blank.watch(every: .milliseconds(1))
        #expect(blank.end == .interrupted)

        // Stopped in the middle.
        let stuck = run(.toMars(.full), time)
        frame(stuck)
        time.now += 4
        await stuck.watch(every: .milliseconds(1))
        #expect(stuck.end == .interrupted)

        // Stopped on its way out, or in a short one, where nobody can press
        // anything.
        let short = run(.toMars(.short), time)
        frame(short)
        time.now += 1.5
        await short.watch(every: .milliseconds(1))
        #expect(short.end == .played)
        let leaving = run(.toMars(.full), time)
        frame(leaving)
        time.now += 8
        frame(leaving)
        leaving.start()
        time.now += 1.6
        await leaving.watch(every: .milliseconds(1))
        #expect(leaving.end == .played)
    }

    @Test("While the button waits, it may wait")
    func patient() async {
        let time = Time(), run = run(.toMars(.full), time)
        frame(run)
        time.now += 9
        frame(run)
        time.now += 600
        let watching = Task { await run.watch(every: .milliseconds(1)) }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(run.isPlaying)
        run.finish(.skipped)
        await watching.value
    }
}

@Suite("Where a handoff finds them")
struct HandoffStandingTests {
    private static let page = CGRect(x: 0, y: 0, width: 400, height: 800)
    private func seat(_ member: CastMember, _ rect: CGRect?, window: CGRect = page) -> CGRect? {
        MercStageMap(bounds: Self.page, window: window, rects: rect.map { [.home: $0] } ?? [:])
            .seat(of: member, MercMotionState(now: 0))
    }

    @Test("Their soles are on the floor of their place, and they fit in it", arguments: CastMember.allCases)
    func stands(_ member: CastMember) throws {
        let place = CGRect(x: 100, y: 100, width: 200, height: 110)
        let box = try #require(seat(member, place))
        #expect(abs(box.midX - place.midX) < 0.01)
        #expect(box.maxY >= place.maxY && box.maxY < place.maxY + 12)
        #expect(box.height > 20 && box.height < 130)
    }

    @Test("Nobody is anywhere without a place, or mostly scrolled out of view")
    func gone() {
        #expect(seat(.merc, nil) == nil)
        let place = CGRect(x: 100, y: 100, width: 200, height: 110)
        #expect(seat(.merc, place, window: CGRect(x: 0, y: 206, width: 400, height: 500)) == nil)
        #expect(seat(.merc, place, window: CGRect(x: 0, y: 40, width: 400, height: 100)) == nil)
    }
}
