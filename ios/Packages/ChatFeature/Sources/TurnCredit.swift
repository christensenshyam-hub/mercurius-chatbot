import Foundation

/// What one sent turn earns and records (achievements, the pilot's local
/// events, a reasoning move), held until its reply is in. A safety turn (a
/// crisis, "I'm 11", a refusal) earns and records nothing, and only the reply
/// says which turn that is. A turn that never gets a reply doesn't either; a
/// retry of it still can.
@MainActor
final class TurnCredit {
    private var waiting: [@MainActor () -> Void] = []
    private var isDropped = false
    private var isSettled = false

    /// Once the reply is in, an item (a tap on the commit line) counts at once.
    func add(_ item: @escaping @MainActor () -> Void) {
        guard !isDropped else { return }
        guard !isSettled else { return item() }
        waiting.append(item)
    }

    /// The reply is in, and the server said nothing special about the turn.
    /// A crisis hand-off in it still earns nothing: a server from before
    /// `safety_v1` has no other way to say so.
    func settle(reply: String) {
        guard !LessonCrisisGuard.isHandoff(reply) else { return drop() }
        guard !isDropped else { return }
        isSettled = true
        let items = waiting
        waiting = []
        for item in items { item() }
    }

    func drop() {
        isDropped = true
        waiting = []
    }
}
