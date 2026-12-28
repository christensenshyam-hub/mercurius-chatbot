import Foundation
import Testing
@testable import AppFeature
import CurriculumFeature
import DesignSystem
import EngagementFeature

/// The Progress hub's course row against the curriculum the app ships.
@Suite("Course progress wiring")
@MainActor
struct CourseProgressWiringTests {
    @Test("Each track's outline is its lessons, in course order, under the ids progress records")
    func outlinesMatchCurriculum() {
        for track in CurriculumTrack.allCases {
            let outline = CourseOutline.of(track)
            #expect(outline.lessonIds == track.allLessons.map(\.id))
            #expect(outline.units.map(\.id) == track.units.map(\.id))
            #expect(outline.name == track.displayName)
        }
        #expect(CourseOutline.of(.deepDive).kind == .deepDive)
        #expect(CourseOutline.of(.basics).kind == .basics)
    }

    @Test("Unit numbers are the path's (1, 2, 3 …), not zero")
    func unitNumbers() {
        for track in CurriculumTrack.allCases {
            let numbers = CourseOutline.of(track).units.map(\.number)
            #expect(numbers == Array(1...numbers.count))
        }
    }

    @Test("The Deep dive's units are the certificate's eight unit checks")
    func deepDiveUnitsAreTheChecks() {
        #expect(CourseOutline.of(.deepDive).units.map(\.id) == CertificateEligibility.deepDiveUnitIds)
    }

    @Test("The live source follows the stores: Just chat hidden, then the chosen track's progress")
    func liveSource() throws {
        let preferences = InMemoryPreferenceStore()
        let progress = CurriculumProgressStore(preferences: preferences)
        let tracks = CurriculumTrackStore(preferences: preferences)
        let source = CourseProgressSource.live(progress: progress, tracks: tracks)

        // Never chose a course, no lessons: no row.
        let initial = try #require(source.read())
        #expect(CourseProgressSummary.derive(initial) == nil)

        // Picked Basics and finished its first lesson.
        tracks.choose(.basics)
        let firstBasics = try #require(BasicsCurriculum.units.first?.lessons.first?.id)
        progress.markCompleted(firstBasics)
        let input = try #require(source.read())
        let basicsRow = try #require(CourseProgressSummary.derive(input))
        #expect(basicsRow.courseName == "Basics")
        #expect(basicsRow.done == 1)
        #expect(basicsRow.total == CurriculumTrack.basics.allLessons.count)
        #expect(basicsRow.milestone == .certificate(lessonsLeft: basicsRow.total - 1))

        // Switched to the Deep dive: Basics' lesson doesn't count there.
        tracks.choose(.deepDive)
        let deepInput = try #require(source.read())
        let deepRow = try #require(CourseProgressSummary.derive(deepInput))
        #expect(deepRow.done == 0)
        #expect(deepRow.total == CurriculumTrack.deepDive.allLessons.count)
        let firstUnit = try #require(MercuriusCurriculum.units.first)
        #expect(deepRow.milestone == .unitCheck(unit: 1, lessonsLeft: firstUnit.lessons.count, earnsCertificate: false))
    }
}
