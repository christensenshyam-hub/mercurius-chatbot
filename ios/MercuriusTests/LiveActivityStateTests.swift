import Foundation
import Testing
import MercuriusActivity

/// ActivityKit persists a running activity's `ContentState` as JSON and
/// decodes it again in the widget extension. AUD-37 added the weekly frame as
/// optional fields, so a card started by an earlier build must still decode.
/// (`ContentState` is iOS-only, so this lives in the simulator test target.)
@Suite("Live Activity content state")
struct LiveActivityStateTests {
    typealias State = LearningActivityAttributes.ContentState

    @Test("A state written before AUD-37 (no week fields) still decodes, with no week and no countdown")
    func decodesLegacyState() throws {
        let legacy = """
        {"phase":"active","lessonsDone":0,"lessonsTotal":4,"progress":0,"streakCount":0,
         "level":2,"lessonsToLevel":4,"deadline":800000000,"lastUpdated":799990000}
        """
        let state = try JSONDecoder().decode(State.self, from: Data(legacy.utf8))
        #expect(state.phase == .active)
        #expect(state.lessonsToLevel == 4)
        #expect(state.weekDone == nil)
        #expect(state.weekGoal == nil)
        #expect(state.streakAtRisk == nil)
        // No lesson either: a tap goes to the path, as it always did.
        #expect(state.lessonId == nil)
        #expect(state.tapURL.absoluteString == "mercurius://session")
    }

    @Test("The weekly frame round-trips")
    func roundTrips() throws {
        let state = State(
            phase: .active, lessonsDone: 1, lessonsTotal: 4, progress: 0.25,
            streakCount: 3, level: 2, lessonsToLevel: 3,
            deadline: Date(timeIntervalSince1970: 1_800_000_000),
            lastUpdated: Date(timeIntervalSince1970: 1_799_990_000),
            weekDone: 1, weekGoal: 2, streakAtRisk: true
        )
        let decoded = try JSONDecoder().decode(State.self, from: JSONEncoder().encode(state))
        #expect(decoded == state)
        #expect(decoded.weekDone == 1)
        #expect(decoded.weekGoal == 2)
        #expect(decoded.streakAtRisk == true)
    }

    private func state(_ phase: State.Phase, lessonId: String?) -> State {
        State(
            phase: phase, lessonsDone: 1, lessonsTotal: 4, progress: 0.25,
            streakCount: 3, level: 2, lessonsToLevel: 3,
            deadline: Date(timeIntervalSince1970: 1_800_000_000),
            lastUpdated: Date(timeIntervalSince1970: 1_799_990_000),
            lessonId: lessonId
        )
    }

    @Test("The lesson round-trips, and a live or stale card reopens it")
    func tapReopensTheLesson() throws {
        let active = state(.active, lessonId: "u1_l2")
        let decoded = try JSONDecoder().decode(State.self, from: JSONEncoder().encode(active))
        #expect(decoded.lessonId == "u1_l2")
        #expect(decoded.tapURL.absoluteString == "mercurius://lesson/u1_l2")
        #expect(state(.stale, lessonId: "u1_l2").tapURL.absoluteString == "mercurius://lesson/u1_l2")
    }

    @Test("A finished unit's win, an error, or no lesson: a tap goes to the path")
    func tapFallsBackToThePath() {
        #expect(state(.completed, lessonId: "u1_l2").tapURL.absoluteString == "mercurius://session")
        #expect(state(.error, lessonId: "u1_l2").tapURL.absoluteString == "mercurius://session")
        #expect(state(.active, lessonId: nil).tapURL.absoluteString == "mercurius://session")
    }
}
