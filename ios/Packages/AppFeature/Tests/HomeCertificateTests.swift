import Foundation
import Testing
@testable import AppFeature
import CurriculumFeature
import DesignSystem
import EngagementFeature
import PersistenceKit

/// A finished course's Home offers "See your certificate": the check's
/// "Get your certificate" card goes once its result closes, and Progress ▸
/// Certificates is three taps away.
@Suite("Home certificate")
@MainActor
struct HomeCertificateTests {

    private func makeStore() -> CurriculumProgressStore {
        CurriculumProgressStore(preferences: InMemoryPreferenceStore())
    }

    /// Home as the iPhone builds it, reading `center` as `AppEntryView` does.
    private func build(_ store: CurriculumProgressStore, center: CertificateCenter,
                       track: CurriculumTrack = .deepDive) -> HomeState {
        HomeState.build(streak: 0, progress: store, track: track, movesPastPendingCheck: true,
                        certificateEarned: { center.status($0)?.isEarned == true })
    }

    private func finishDeepDive(_ store: CurriculumProgressStore, masteringLast: Bool = true) {
        let units = MercuriusCurriculum.units
        for (index, unit) in units.enumerated() {
            for lesson in unit.lessons { store.markCompleted(lesson.id) }
            if masteringLast || index < units.count - 1 { store.markUnitMastered(unit.id) }
        }
    }

    private func finishBasics(_ store: CurriculumProgressStore) {
        for lesson in BasicsCurriculum.allLessons { store.markCompleted(lesson.id) }
    }

    @Test("A finished Deep dive offers its certificate on Home")
    func finishedDeepDive() {
        let store = makeStore()
        finishDeepDive(store)
        let center = CertificateCenter.make(progress: store, defaults: freshDefaults("home.cert.deep"))
        let state = build(store, center: center)
        #expect(state.next == nil)
        #expect(state.certificate == .deepDive)
        #expect(HomeState.certificateTitle == "See your certificate")
        #expect(state.certificateHint == "Opens your AI Literacy Course certificate to print or share.")
        // The main buttons stay as they were.
        #expect(state.primaryActionTitle == "Review your lessons")
        #expect(state.pendingCheck == nil)
    }

    @Test("Mid-course: no certificate on Home")
    func midCourse() {
        let store = makeStore()
        let center = CertificateCenter.make(progress: store, defaults: freshDefaults("home.cert.fresh"))
        #expect(build(store, center: center).certificate == nil)

        // Every lesson done, the last check still open: not earned yet.
        finishDeepDive(store, masteringLast: false)
        let lastCheck = build(store, center: center)
        #expect(lastCheck.next == .unitTest(MercuriusCurriculum.units.last!))
        #expect(lastCheck.certificate == nil)
        #expect(lastCheck.certificateHint == nil)
    }

    @Test("The path finished but the certificate not earned: no button")
    func finishedNotEarned() {
        let store = makeStore()
        finishDeepDive(store)
        let state = HomeState.build(streak: 0, progress: store, movesPastPendingCheck: true,
                                    certificateEarned: { _ in false })
        #expect(state.next == nil)
        #expect(state.certificate == nil)
    }

    @Test("Without a reader (the Mac's Today, the tests) there is no certificate")
    func defaultReader() {
        let store = makeStore()
        finishDeepDive(store)
        #expect(HomeState.build(streak: 0, progress: store).certificate == nil)
    }

    @Test("Basics finished while the Deep dive leads: Take the Deep dive, no certificate button")
    func basicsGraduateLeadsOn() {
        let store = makeStore()
        finishBasics(store)
        let center = CertificateCenter.make(progress: store, defaults: freshDefaults("home.cert.basics.lead"))
        let state = build(store, center: center, track: .basics)
        #expect(state.offersDeepDive)
        #expect(state.certificate == nil)
    }

    @Test("Both courses finished on Basics: Home offers the AI Basics certificate")
    func bothFinishedOnBasics() {
        let store = makeStore()
        finishBasics(store)
        finishDeepDive(store)
        let center = CertificateCenter.make(progress: store, defaults: freshDefaults("home.cert.both"))
        let basics = build(store, center: center, track: .basics)
        #expect(!basics.offersDeepDive)
        #expect(basics.certificate == .basics)
        #expect(basics.certificateHint == "Opens your AI Basics certificate to print or share.")
        #expect(build(store, center: center).certificate == .deepDive)
    }

    @Test("Each track asks only for its own certificate")
    func asksForItsOwnKind() {
        let store = makeStore()
        finishDeepDive(store)
        var asked: [CertificateKind] = []
        _ = HomeState.build(streak: 0, progress: store, movesPastPendingCheck: true,
                            certificateEarned: { asked.append($0); return true })
        #expect(asked == [.deepDive])
    }
}
