import Foundation

/// Where a tap on the Live Activity goes. Outside the iOS-only guard so it is
/// tested on the macOS host.
///
/// The card used to open `mercurius://session` (the learning path) always, so
/// a student who left a lesson mid-way (app backgrounded or killed) had to
/// find it on the path again. Now a card that names its lesson opens
/// `mercurius://lesson/<id>`, the link a reminder carries
/// (`LessonDeepLink.urlString`, which this package can't import: the widget
/// extension links only this module; a test keeps the two in step). The app
/// opens that lesson, or the path when it is locked or unknown, and leaves a
/// lesson that is still open alone.
enum ActivityTapLink {
    /// The learning path, with the in-progress lesson highlighted.
    static let session = URL(string: "mercurius://session")!

    /// The lesson's link when the card should resume it and the id is
    /// well-formed, otherwise `session`.
    static func url(lessonId: String?, resumesLesson: Bool) -> URL {
        guard resumesLesson, let lessonId, isLessonId(lessonId),
              let url = URL(string: "mercurius://lesson/\(lessonId)")
        else { return session }
        return url
    }

    /// Lesson ids look like "u1_l3" or "b1_l1".
    private static func isLessonId(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }
}
