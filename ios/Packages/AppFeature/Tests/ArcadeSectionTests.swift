import Arcade
import CurriculumFeature
import SettingsFeature
import Testing
@testable import AppFeature

@Suite("The section the Arcade asks about")
@MainActor
struct ArcadeSectionTests {
    private static let key = "com.mayoailiteracy.mercurius.curriculumProgress"
    private static let deepDive = CurriculumTrack.deepDive.allLessons.map(\.id)
    private static let basics = CurriculumTrack.basics.allLessons.map(\.id)

    private func progress(done: [String] = [], checks: [String] = [], opened: [String] = []) -> CurriculumProgressStore {
        let store = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        done.forEach(store.markCompleted)
        checks.forEach(store.markUnitMastered)
        opened.forEach(store.markOpened)
        return store
    }

    private func tracks(_ chosen: CurriculumTrack? = nil, offersBasics: Bool = true) -> CurriculumTrackStore {
        let store = CurriculumTrackStore(preferences: InMemoryPreferenceStore())
        if let chosen { store.choose(chosen) }
        store.basicsRule = { offersBasics }
        return store
    }

    @Test("It follows the lessons done: 1.1, then 1.2, with the earlier ones behind it, nearest first")
    func follows() {
        #expect(ArcadeSections.current(progress: progress(opened: ["u1_l1"]), tracks: tracks()) == ArcadeSections(now: ["u1_l1"]))
        #expect(ArcadeSections.current(progress: progress(done: ["u1_l1"], opened: ["u1_l1"]), tracks: tracks())
            == ArcadeSections(now: ["u1_l2"], before: ["u1_l1"]))
        #expect(ArcadeSections.current(progress: progress(done: ["u1_l1", "u1_l2"]), tracks: tracks())
            == ArcadeSections(now: ["u1_l3"], before: ["u1_l2", "u1_l1"]))
    }

    @Test("A new learner is on the first lesson of the course the app starts them on")
    func newLearner() {
        #expect(ArcadeSections.current(progress: progress(), tracks: tracks()) == ArcadeSections(now: ["u1_l1"]))
        #expect(ArcadeSections.current(progress: progress(), tracks: tracks(.basics)) == ArcadeSections(now: ["b1_l1"]))
    }

    @Test("With both courses used, the last one opened decides, whatever the switch says")
    func lastUsed() {
        let done = ["u1_l1", "b1_l1", "b1_l2"]
        #expect(ArcadeSections.current(progress: progress(done: done, opened: ["u1_l2", "b1_l3"]), tracks: tracks(.deepDive)).now == ["b1_l3"])
        #expect(ArcadeSections.current(progress: progress(done: done, opened: ["b1_l3", "u1_l2"]), tracks: tracks(.basics)).now == ["u1_l2"])
    }

    @Test("A unit check counts as using its course, and Home still picks up the last lesson")
    func unitCheckIsUse() {
        let unit1 = Array(Self.deepDive.prefix(4))
        let preferences = InMemoryPreferenceStore()
        let store = CurriculumProgressStore(preferences: preferences)
        (unit1 + ["b1_l1"]).forEach(store.markCompleted)
        store.markOpened("b1_l2")
        #expect(ArcadeSections.current(progress: store, tracks: tracks(.basics)).now == ["b1_l2"])
        store.markUsed(CurriculumTrack.of(id: "unit_1"))
        let relaunched = CurriculumProgressStore(preferences: preferences)
        for progress in [store, relaunched] {
            #expect(ArcadeSections.current(progress: progress, tracks: tracks(.basics)).now == ["u2_l1"])
            #expect(progress.lastOpenedLessonId == "b1_l2")
        }
        // Back to the same Basics lesson: Basics again.
        store.markOpened("b1_l2")
        #expect(ArcadeSections.current(progress: store, tracks: tracks()).now == ["b1_l2"])
    }

    @Test("An install from before the course was saved goes by its last lesson")
    func lastTrackFromLastLesson() {
        let preferences = InMemoryPreferenceStore()
        preferences.set("b1_l1", for: Self.key + ".lastOpened")
        #expect(ArcadeSections.current(progress: CurriculumProgressStore(preferences: preferences), tracks: tracks()).now == ["b1_l1"])
    }

    @Test("A waiting unit check is stepped over: the next lesson is the section")
    func waitingCheck() {
        let unit1 = Array(Self.deepDive.prefix(4))
        #expect(ArcadeSections.current(progress: progress(done: unit1), tracks: tracks())
            == ArcadeSections(now: ["u2_l1"], before: unit1.reversed()))
    }

    @Test("A finished course is all of its lessons, whether or not a unit check still waits")
    func finished() {
        let every = ArcadeSections(now: Self.deepDive)
        #expect(ArcadeSections.current(progress: progress(done: Self.deepDive), tracks: tracks()) == every)
        #expect(ArcadeSections.current(progress: progress(done: Self.deepDive, checks: MercuriusCurriculum.units.map(\.id)),
                                       tracks: tracks()) == every)
        #expect(ArcadeSections.current(progress: progress(done: Self.basics, opened: ["b5_l4"]), tracks: tracks())
            == ArcadeSections(now: Self.basics))
    }

    @Test("Basics last used but no longer offered: the Deep dive")
    func basicsNotOffered() {
        #expect(ArcadeSections.current(progress: progress(done: ["b1_l1"], opened: ["b1_l2"]), tracks: tracks(.basics, offersBasics: false))
            == ArcadeSections(now: ["u1_l1"]))
    }

    @Test("Unreadable progress reads as a new learner's, and the saved text is left as it was",
          arguments: ["", ".inProgress", ".masteredUnits", ".completedAt"], [nil, "0", String(MercuriusCurriculum.version)])
    func unreadable(part: String, version: String?) {
        let preferences = InMemoryPreferenceStore()
        // Something readable beside it, so an overwrite of either would show.
        preferences.set(#"["u1_l1"]"#, for: Self.key)
        preferences.set("[\"u1_l1\"", for: Self.key + part)
        preferences.set(version, for: Self.key + ".version")
        let kept = preferences.string(for: Self.key)

        let sections = ArcadeSections.current(progress: CurriculumProgressStore(preferences: preferences), tracks: tracks())
        #expect(sections == (part.isEmpty ? ArcadeSections(now: ["u1_l1"]) : ArcadeSections(now: ["u1_l2"], before: ["u1_l1"])))
        #expect(preferences.string(for: Self.key) == kept)
        #expect(preferences.string(for: Self.key + part) == "[\"u1_l1\"")
        #expect(preferences.string(for: Self.key + ".version") == version)
    }

    @Test("Saving after an unreadable load sets the old text aside; deleting the data removes it",
          arguments: ["", ".inProgress", ".masteredUnits", ".completedAt"])
    func unreadableIsKept(part: String) {
        let preferences = InMemoryPreferenceStore()
        let bad = "[\"u1_l1\",\"u1_l2"
        preferences.set(bad, for: Self.key + part)
        let store = CurriculumProgressStore(preferences: preferences)
        // The launch's pull from the server, then a lesson.
        store.merge(completed: ["u1_l1"], mastered: [], remoteVersion: MercuriusCurriculum.version)
        store.markOpened("u1_l2")
        #expect(preferences.string(for: Self.key + part + ".unreadable") == bad)
        #expect(CurriculumProgressStore(preferences: preferences).completedIds == ["u1_l1"])
        // A second bad value never replaces the first.
        preferences.set("worse", for: Self.key + part)
        store.markCompleted("u1_l2")
        #expect(preferences.string(for: Self.key + part + ".unreadable") == bad)

        store.reset()
        #expect(preferences.string(for: Self.key + part + ".unreadable") == nil)
        #expect(preferences.string(for: Self.key + ".lastTrack") == nil)
    }

    @Test("Unreadable progress still goes by the course last opened, when that much can be read")
    func unreadableButOpened() {
        let preferences = InMemoryPreferenceStore()
        preferences.set("not json", for: Self.key)
        preferences.set("b2_l1", for: Self.key + ".lastOpened")
        #expect(ArcadeSections.current(progress: CurriculumProgressStore(preferences: preferences), tracks: tracks())
            == ArcadeSections(now: ["b1_l1"]))
    }

    @Test("Progress from before versions were saved still moves to today's")
    func oldProgressStillMigrates() {
        let preferences = InMemoryPreferenceStore()
        preferences.set(#"["u1_l1"]"#, for: Self.key)
        #expect(ArcadeSections.current(progress: CurriculumProgressStore(preferences: preferences), tracks: tracks()).now == ["u1_l2"])
        #expect(preferences.string(for: Self.key + ".version") == String(MercuriusCurriculum.version))
    }
}
