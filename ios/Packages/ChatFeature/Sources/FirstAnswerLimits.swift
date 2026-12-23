import Foundation

/// "What Merc can't do" under the first answer (R2 fixes, section 9 item 3).
/// Two-screen onboarding makes it due; it shows on that one answer, until
/// "Got it" or the next question, and never on another.
public enum FirstAnswerLimits {
    public static let storageKey = "firstAnswerLimits"
    static let due = "due"
    static let done = "done"

    /// Onboarding agreed on the short flow, which has no limits screen.
    public static func makeDue(in defaults: UserDefaults) {
        if (defaults.string(forKey: storageKey) ?? "").isEmpty { defaults.set(due, forKey: storageKey) }
    }

    /// The answer it goes under, or nil. Not while a reply is being written,
    /// not in a thread that is further along, and not where the help card is.
    static func host(stored: String, messages: [ChatMessage], isIdle: Bool) -> UUID? {
        guard isIdle, stored != done, !stored.isEmpty,
              messages.filter({ $0.role == .user }).count == 1,
              let answer = messages.last(where: { $0.role == .assistant }),
              answer.status == .idle, !answer.content.isEmpty, !answer.needsSupport,
              stored == due || stored == answer.id.uuidString else { return nil }
        return answer.id
    }
}
