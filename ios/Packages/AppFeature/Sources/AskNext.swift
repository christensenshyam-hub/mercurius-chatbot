import Foundation
import CurriculumFeature

/// Home's greeting and next step, in the empty Ask chat: a review that is
/// ready, else the lesson the student is on their way to, else a first
/// problem of their own.
struct AskNext: Equatable {
    enum Go: Equatable {
        case review
        case path
        /// The message box under it is the next step.
        case ask
    }

    let line: String
    let title: String?
    let hint: String
    let go: Go

    static let firstProblem = "Start with one problem you're working on."

    /// - Parameters:
    ///   - review: `ReadyReview`'s line and button.
    ///   - home: built with no streak: the greeting doesn't name one.
    static func decide(review: (line: String, title: String)?, home: HomeState, hour: Int) -> AskNext {
        let hello = HomeState.opener(hour: hour)
        if let review {
            return AskNext(line: "\(hello) \(review.line)", title: review.title,
                           hint: "Opens one new question", go: .review)
        }
        // Basics was the student's own choice, so its first lesson is offered
        // too. A Deep dive nobody opened waits in Learn AI.
        let isOnPath = home.track == .basics || home.hasProgress || home.resumesNext
        if isOnPath, home.primaryStop != nil {
            return AskNext(line: home.greeting(hour: hour), title: home.primaryActionTitle,
                           hint: home.primaryActionHint, go: .path)
        }
        return AskNext(line: "\(hello) \(firstProblem)", title: nil, hint: "", go: .ask)
    }
}
