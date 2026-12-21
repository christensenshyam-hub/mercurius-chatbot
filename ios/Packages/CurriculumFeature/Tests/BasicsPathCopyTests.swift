import Testing
@testable import CurriculumFeature

/// The finished Basics path's "See your certificate" (iPhone: Basics has no
/// streak chip leading to Progress ▸ Certificates).
@Suite("Basics path copy")
@MainActor
struct BasicsPathCopyTests {
    @Test("The certificate button shows only on a finished path the host can open it from")
    func showsCertificate() {
        #expect(BasicsPathCopy.showsCertificate(done: 18, total: 18, hasAction: true))
        #expect(!BasicsPathCopy.showsCertificate(done: 17, total: 18, hasAction: true))
        #expect(!BasicsPathCopy.showsCertificate(done: 18, total: 18, hasAction: false))
        #expect(!BasicsPathCopy.showsCertificate(done: 0, total: 0, hasAction: true))
    }

    @Test("The certificate button's words are plain and say what it opens")
    func certificateCopy() {
        #expect(BasicsPathCopy.certificate == "See your certificate")
        #expect(BasicsPathCopy.certificateHint == "Opens your AI Basics certificate to print or share.")
    }

    @Test("The finished line counts every Basics lesson")
    func finishedLine() {
        let total = BasicsCurriculum.allLessons.count
        #expect(total == 18)
        #expect(BasicsPathCopy.finished(done: total, total: total) == "You've finished all 18 lessons.")
    }
}
