import SwiftUI
import DesignSystem
import CurriculumFeature
import EngagementFeature

extension CourseOutline {
    /// A track's units and lesson ids, in course order, for the Progress
    /// hub's course row.
    static func of(_ track: CurriculumTrack) -> CourseOutline {
        CourseOutline(
            kind: track == .basics ? .basics : .deepDive,
            name: track.displayName,
            units: track.units.map {
                CourseOutline.Unit(id: $0.id, number: Int($0.number) ?? 0, lessonIds: $0.lessons.map(\.id))
            }
        )
    }
}

extension CourseProgressSource {
    /// The learner's current track and their progress in it, read live from
    /// the device's stores (nothing new is stored or sent). Read from the
    /// hub's body, so the row follows a lesson finished or a track switched.
    @MainActor
    static func live(progress: CurriculumProgressStore, tracks: CurriculumTrackStore) -> CourseProgressSource {
        CourseProgressSource {
            CourseProgressInput(
                course: .of(tracks.track),
                completedLessonIds: Set(progress.completedIds),
                masteredUnitIds: progress.masteredUnits,
                hasChosenCourse: tracks.hasChosen
            )
        }
    }
}
