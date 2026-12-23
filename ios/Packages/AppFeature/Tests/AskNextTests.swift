import Foundation
import Testing
@testable import AppFeature
import CurriculumFeature
import NetworkingKit
import PersistenceKit

/// Home is gone with answer first on; the empty Ask chat says its greeting
/// and next step (R2 fixes, section 9 item 4).
@Suite("Ask's next step")
@MainActor
struct AskNextTests {
    private func home(_ progress: CurriculumProgressStore, track: CurriculumTrack = .deepDive) -> HomeState {
        HomeState.build(streak: 0, progress: progress, track: track, movesPastPendingCheck: true)
    }

    private func store() -> CurriculumProgressStore { CurriculumProgressStore(preferences: InMemoryPreferenceStore()) }

    @Test("No Home with answer first on; the older app and the flag's off side keep it")
    func homeIsGone() {
        #expect(AppEntryView.homeIsGone(landsOnAsk: true, flags: R2Flags()))
        #expect(!AppEntryView.homeIsGone(landsOnAsk: false, flags: R2Flags()))
        #expect(!AppEntryView.homeIsGone(landsOnAsk: true, flags: R2Flags([.identityCopy: false])))
    }

    @Test("A review that is ready comes first")
    func review() {
        let progress = store()
        progress.markCompleted(MercuriusCurriculum.units[0].lessons[0].id)
        let next = AskNext.decide(review: ("Ready now: a short review of Limits.", "Practice Limits"),
                                  home: home(progress), hour: 9)
        #expect(next.line == "Good morning! Ready now: a short review of Limits.")
        #expect(next.title == "Practice Limits")
        #expect(next.go == .review)
    }

    @Test("Then the lesson the student is on their way to, opened or next")
    func lesson() {
        let opened = store()
        opened.markOpened(MercuriusCurriculum.units[0].lessons[0].id)
        #expect(AskNext.decide(review: nil, home: home(opened), hour: 9).go == .path)
        let progress = store()
        progress.markCompleted(MercuriusCurriculum.units[0].lessons[0].id)
        let state = home(progress)
        let next = AskNext.decide(review: nil, home: state, hour: 18)
        #expect(next.go == .path)
        #expect(next.title == state.primaryActionTitle)
        #expect(next.line == "Good evening! Your next lesson is waiting.")
    }

    @Test("Else a first problem, with no button: the message box is the next step")
    func firstProblem() {
        let next = AskNext.decide(review: nil, home: home(store()), hour: 14)
        #expect(next == AskNext(line: "Good afternoon! Start with one problem you're working on.", title: nil,
                                hint: "", go: .ask))
    }

    @Test("Basics, which an adult chose, offers its first lesson")
    func basics() {
        let next = AskNext.decide(review: nil, home: home(store(), track: .basics), hour: 9)
        #expect(next.title == "Start the Basics")
        #expect(next.go == .path)
    }

    @Test("It never names a streak")
    func noStreak() {
        let progress = store()
        progress.markCompleted(MercuriusCurriculum.units[0].lessons[0].id)
        for hour in 0..<24 {
            let line = AskNext.decide(review: nil, home: home(progress), hour: hour).line
            #expect(!line.localizedCaseInsensitiveContains("streak") && !line.contains("Day "))
        }
    }
}
