import Foundation

/// The words on Basics' path (BEGINNER_GUIDE §2.1, §2.5): progress as lessons
/// finished, in words, never a streak or a percentage.
public enum BasicsPathCopy {
    static func finished(done: Int, total: Int) -> String {
        switch done {
        case 0: return "\(total) short lessons. Start with the first one."
        case total: return "You've finished all \(total) lessons."
        case 1: return "You've finished 1 lesson of \(total)."
        default: return "You've finished \(done) lessons of \(total)."
        }
    }
}
