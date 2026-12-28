import Foundation

// The crisis guard: which replies in a thread follow a crisis line. The Mac
// draws those replies plainly (Night Studio), and on both the Mac and the
// iPhone, Lesson 1.1's interactive never sits in such a thread. Pure and
// tested (NightReplyTextTests, TokenizerInteractiveTests).

enum LessonCrisisGuard {
    /// The server's own crisis-reply signal (server.js CRISIS_RESOURCE_RE):
    /// 988 or 741741 as a whole word. On the Mac a reply that carries a
    /// crisis line is drawn as plain reading text: no Your turn card, no
    /// source chips, no serif, no wash. Calm beats styled. On both, no
    /// interactive comes near it (`LessonInteractiveAnchor`).
    static func applies(to reply: String) -> Bool {
        reply.range(of: #"\b988\b|\b741741\b"#, options: .regularExpression) != nil
    }

    /// Both hotlines, as the server's `isCrisisHandoff`. For what a turn earns
    /// and for the help card: 988 alone is also an ordinary number (26 x 38).
    static func isHandoff(_ reply: String) -> Bool {
        [#"\b988\b"#, #"\b741741\b"#].allSatisfy { reply.range(of: $0, options: .regularExpression) != nil }
    }

    /// A crisis line in the words, or the server's own word for it.
    static func applies(to message: ChatMessage) -> Bool {
        message.needsSupport || applies(to: message.content)
    }

    /// The thread's replies drawn plainly: once a reply in the thread carried
    /// a crisis line, it and every reply after it. Merc's follow-ups there
    /// rarely repeat the numbers, but the safety core says not to resume
    /// tutoring, so no Your turn card, chip or card frames them either. A
    /// new thread starts clear.
    static func guardedReplies(in messages: [ChatMessage]) -> Set<UUID> {
        guard let first = messages.firstIndex(where: { $0.role == .assistant && applies(to: $0) }) else {
            return []
        }
        return Set(messages[first...].filter { $0.role == .assistant }.map(\.id))
    }
}

/// `LessonCrisisGuard.guardedReplies`, worked out once per change of the
/// thread (the list asks for every row, on every streamed delta).
@MainActor
final class LessonCrisisIndex {
    private var ids: [UUID] = []
    private var lengths: [Int] = []
    private var support: [Bool] = []
    private var cached: Set<UUID> = []

    func guardedReplies(in messages: [ChatMessage]) -> Set<UUID> {
        let newIds = messages.map(\.id)
        let newLengths = messages.map { $0.content.utf8.count }
        let newSupport = messages.map(\.needsSupport)
        if newIds == ids && newLengths == lengths && newSupport == support { return cached }
        ids = newIds
        lengths = newLengths
        support = newSupport
        cached = LessonCrisisGuard.guardedReplies(in: messages)
        return cached
    }
}
