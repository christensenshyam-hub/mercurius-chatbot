import CurriculumFeature
import EngagementFeature

/// Who is offered Basics (R2 fixes, section 9 item 4): adults. Hidden for 13
/// to 17, wherever it could be reached. A hidden course keeps its progress
/// and any certificate already earned.
enum BasicsAccess {
    /// - Parameter band: nil on an install that agreed before the app asked an
    ///   age, and was never asked. Read as a teen's (the safer reading),
    ///   except where Basics is already this learner's course: taking away
    ///   lessons someone is part way through would be worse.
    static func isOffered(flagOn: Bool, band: AgeBand?, isTheirCourse: Bool) -> Bool {
        guard flagOn else { return true }
        switch band {
        case .adult18plus: return true
        case .teen13to17, .under13: return false
        case nil: return isTheirCourse
        }
    }

    /// Tell every place that shows a course.
    @MainActor
    static func apply(flagOn: Bool, ageLock: AgeLock, tracks: CurriculumTrackStore,
                      progress: CurriculumProgressStore, certificates: CertificateCenter) {
        let rule: @MainActor () -> Bool = { [weak tracks] in
            isOffered(flagOn: flagOn, band: ageLock.band,
                      isTheirCourse: tracks?.hasChosenBasics == true || progress.totalCompleted(in: .basics) > 0)
        }
        tracks.basicsRule = rule
        certificates.offersBasics = rule
    }
}
