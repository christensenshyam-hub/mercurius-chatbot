/// The curriculum lessons the question games ask about, by lesson id. The
/// page holds the questions (`ios/games/arcade/source/questions.json`) and
/// ignores an id it has none for.
public struct ArcadeSections: Encodable, Equatable, Sendable {
    /// The lesson the student is on, or a finished course's every lesson.
    public let now: [String]
    /// The course's earlier lessons, nearest first, for a game that finds too
    /// few questions in `now`.
    public let before: [String]

    public init(now: [String], before: [String] = []) {
        self.now = now
        self.before = before
    }
}
