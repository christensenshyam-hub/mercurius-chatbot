import Arcade
import CurriculumFeature

extension ArcadeSections {
    /// The section the Arcade's questions follow: the lesson Home's main
    /// button leads to (`nextLesson(in:)`), in the course the student last
    /// used. Before any, or once that course isn't offered, the course the
    /// app would start them on. A finished course
    /// counts as all of its lessons.
    @MainActor
    static func current(progress: CurriculumProgressStore, tracks: CurriculumTrackStore) -> ArcadeSections {
        let course = progress.lastUsedTrack.flatMap { tracks.offers($0) ? $0 : nil } ?? tracks.track
        let ids = course.allLessons.map(\.id)
        guard let lesson = progress.nextLesson(in: course), let index = ids.firstIndex(of: lesson.id) else {
            return ArcadeSections(now: ids)
        }
        return ArcadeSections(now: [lesson.id], before: ids[..<index].reversed())
    }
}
