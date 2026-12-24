import Foundation
import Testing
@testable import StudyFeature

@Suite("What Progress has already shown")
struct ProgressSeenTests {
    private let skill = UUID()
    private func seen(kept: Bool, listed: Bool = true, days: Int...) -> ProgressSeen {
        ProgressSeen(kept: kept ? [skill] : [], skills: listed ? [skill] : [], days: Set(days.map(StudyDay.init(ordinal:))))
    }

    @Test("A new week's first study day is new, though the week counts fewer")
    func newWeek() {
        let saturday = seen(kept: false, days: 1, 2, 3)
        let monday = seen(kept: false, days: 6)
        #expect(!monday.days.isSubset(of: saturday.days))
        #expect(seen(kept: false, days: 6).days.isSubset(of: monday.remembering(saturday).days))
    }

    @Test("Clearing saved topics and undoing it is not news")
    func undo() {
        let before = seen(kept: true, days: 1, 2)
        let cleared = seen(kept: false, listed: false).remembering(before)
        let restored = seen(kept: true, days: 1, 2)
        #expect(restored.days.isSubset(of: cleared.days))
        #expect(restored.kept.isSubset(of: cleared.kept))
    }

    @Test("A skill kept again after slipping is news again")
    func keptAgain() {
        let slipped = seen(kept: false).remembering(seen(kept: true))
        #expect(!seen(kept: true).kept.isSubset(of: slipped.kept))
    }
}
