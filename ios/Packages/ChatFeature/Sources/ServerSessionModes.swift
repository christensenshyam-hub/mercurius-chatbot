import Foundation
import NetworkingKit

/// The teaching mode the server's session is known to hold, per session id.
///
/// The server keeps one mode per session, in its database: it outlives the
/// app, and a chat turn carries no mode of its own. Threads, though, each
/// have their own mode, and a view model adopts one without asking the
/// server (relaunch, or Home and back, lands on the most recently updated
/// thread). So before a free-chat turn the view model compares its thread's
/// mode with what this records and moves the server first when they differ
/// (`ChatViewModel.alignServerMode`).
///
/// Shared by every chat view model in the app, because they all drive the
/// same session: one that switches the server's mode makes another's
/// knowledge stale. Written from what the server itself reported (a mode
/// change's answer, a reply's `mode`), never from what was only asked for.
@MainActor
public final class ServerSessionModes {
    public static let shared = ServerSessionModes()

    private var known: [String: ChatMode] = [:]

    public init() {}

    /// Nil: unknown since launch.
    func mode(for sessionId: String) -> ChatMode? { known[sessionId] }

    func record(_ mode: ChatMode, for sessionId: String) { known[sessionId] = mode }

    /// A mode change may have landed without an answer (a timeout): what the
    /// server holds is unknown again.
    func forget(_ sessionId: String) { known[sessionId] = nil }
}
