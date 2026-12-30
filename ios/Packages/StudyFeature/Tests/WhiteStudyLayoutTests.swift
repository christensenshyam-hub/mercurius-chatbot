import CoreGraphics
import Testing
@testable import StudyFeature

/// The sums behind Study's white page. What it draws is the app's own tests'
/// (`WhiteStudyTests`): the Mac compiles none of it.
@Suite("Study's white page, worked out")
@MainActor
struct WhiteStudyLayoutTests {
    @Test("Starter chips fill a line, go on to the next, and none is wider than the page")
    func chips() {
        let sizes = [(90, 50), (140, 50), (120, 70), (500, 90), (60, 50)].map { CGSize(width: $0.0, height: $0.1) }
        let places = ChipFlow.places(sizes, width: 300, spacing: 8)
        #expect(places.map(\.minX) == [0, 98, 0, 0, 0])
        #expect(places.map(\.minY) == [0, 0, 58, 136, 234])
        #expect(places[3].width == 300 && places.allSatisfy { $0.maxX <= 300 })
        // One that just fits stays on the line.
        #expect(ChipFlow.places([CGSize(width: 146, height: 50), CGSize(width: 146, height: 50)], width: 300, spacing: 8)[1].minY == 0)
        #expect(ChipFlow.places([], width: 300, spacing: 8).isEmpty)
    }

    @Test("Bars for 2 to 10 questions only")
    func segments() {
        #expect((0...12).filter { SessionSteps.shows(total: $0) } == Array(2...10))
    }

    @Test("Everything on the page has started by 0.26 seconds and ends in its place")
    func opening() {
        let parts: [StudyOpening.Part] = [.card, .choose, .starters] + (0..<12).map { .chip($0) }
        for part in parts {
            #expect(StudyOpening.delay(part) <= 0.26)
            #expect(StudyOpening.shown(part, at: StudyOpening.delay(part)) == 0)
            #expect(StudyOpening.shown(part, at: StudyOpening.end) == 1 && StudyOpening.shown(part, at: .greatestFiniteMagnitude) == 1)
        }
        #expect(abs(StudyOpening.mercScale(at: StudyOpening.end) - 1) < 0.005)
        #expect(StudyOpening.mercScale(at: 0) == 0.6 && StudyOpening.mercScale(at: .greatestFiniteMagnitude) == 1)
    }

    @Test("New study days come up in turn, and are whole by the end")
    func days() {
        #expect(StudyDayPop.scale(0, at: 0.4) == nil && StudyDayPop.scale(1, at: 0.55) == nil)
        #expect(StudyDayPop.scale(0, at: 0.5) == 0.6 && StudyDayPop.scale(1, at: 0.7) != nil)
        #expect(StudyDayPop.scale(0, at: .greatestFiniteMagnitude) == 1)
        for index in 0..<7 { #expect(abs((StudyDayPop.scale(index, at: StudyDayPop.end(count: 7)) ?? 0) - 1) < 0.01) }
    }

    @Test("A run counts from its first start, and shows the last picture once it is over")
    func run() {
        let run = StudyRun()
        #expect(!run.isPlaying && run.time(at: .now) == 0)
        run.begin(for: 60)
        let began = run.began
        run.begin(for: 60)
        #expect(run.isPlaying && run.began == began)
        run.finish()
        #expect(!run.isPlaying && run.time(at: .now) == .greatestFiniteMagnitude)
        run.begin(for: 60)
        #expect(!run.isPlaying, "not again on coming back")
        run.reset()
        run.begin(for: 60)
        #expect(run.isPlaying)
        run.finish()
    }
}
