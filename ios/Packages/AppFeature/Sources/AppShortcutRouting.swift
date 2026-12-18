import Foundation
import Combine
import CurriculumFeature

/// The two App Shortcuts (Spotlight, Siri, the Shortcuts app) and Home
/// Screen quick actions (long-press the icon): "Continue my lesson" and
/// "Chat with Merc". Both go through the routes the app already has — a
/// lesson opens the way a tapped reminder opens it (`pendingLessonId`), and
/// the chat or the learning path is a shell tab — so neither skips the
/// consent gate. Nothing is recorded about their use.
public enum ShortcutAction: String, CaseIterable, Sendable {
    case continueLesson
    case chatWithMerc

    /// `UIApplicationShortcutItemType` prefix. Must match the quick actions
    /// declared in ios/project.yml (the app's Info.plist).
    public static let itemTypePrefix = "com.mayoailiteracy.mercurius.native.shortcut."

    /// The quick action's `UIApplicationShortcutItemType`.
    public var shortcutItemType: String { Self.itemTypePrefix + rawValue }

    /// The action a quick action's type names, or nil for any other type.
    public init?(shortcutItemType: String) {
        guard shortcutItemType.hasPrefix(Self.itemTypePrefix) else { return nil }
        self.init(rawValue: String(shortcutItemType.dropFirst(Self.itemTypePrefix.count)))
    }

    /// Where the action lands.
    enum Route: Equatable {
        /// Open this lesson through the reminder route.
        case lesson(String)
        /// Show this shell tab (entering the shell from Home if need be).
        case tab(AppShellView.Tab)
    }

    /// "Continue my lesson" opens the next lesson in the course the learner
    /// follows: the lesson Home's main button opens, stepping past an
    /// unpassed unit check (retention audit finding 10), or the lesson left
    /// half-finished (`route(progress:track:)`). With no lesson left it lands on the
    /// learning path. "Chat with Merc" shows the Chat tab.
    func route(nextLessonId: String?) -> Route {
        switch self {
        case .continueLesson:
            if let nextLessonId { return .lesson(nextLessonId) }
            return .tab(.curriculum)
        case .chatWithMerc:
            return .tab(.chat)
        }
    }

    /// `route(nextLessonId:)` for the learner's progress in `track`: the
    /// lesson Home's Continue opens (`HomeState.homeStop`), so a lesson
    /// left half-finished in a later unit comes back here too; otherwise
    /// the path's next lesson.
    @MainActor
    func route(progress: CurriculumProgressStore, track: CurriculumTrack) -> Route {
        if case .lesson(let lesson) = HomeState.homeStop(in: track, progress: progress,
                                                          movesPastPendingCheck: true).stop {
            return route(nextLessonId: lesson.id)
        }
        return route(nextLessonId: progress.nextLessonId(in: track))
    }

    /// Whether a shortcut is ignored: during the full first-run flow, which
    /// ends by asking the student to start Lesson 1 (choosing a course) or
    /// just chat. Acting on it there would open a lesson behind that choice
    /// (a Deep dive lesson over a Basics "Start Lesson 1", or a lesson over
    /// "Just chat"). The gate-only flow (a consent version bump or a
    /// withdrawal) keeps it: it waits behind the gate as a reminder does.
    static func isIgnored(showsGate: Bool, hasSeenOnboarding: Bool) -> Bool {
        showsGate && !hasSeenOnboarding
    }
}

/// Hands shortcut actions from the app target (the App Intents and the
/// quick-action scene delegate) to the entry view, and tab requests from the
/// entry view to the shell. An action that arrives before the entry view is
/// listening (a cold launch) is held and handed over as soon as it is — the
/// same pattern as `NotificationRouter`.
@MainActor
public final class AppShortcutRouter: ObservableObject {
    public static let shared = AppShortcutRouter()

    /// Set by `AppEntryView` once it is on screen.
    var onAction: ((ShortcutAction) -> Void)? {
        didSet { deliverHeldAction() }
    }

    /// A tab the shell should show. The shell clears it once shown; it waits
    /// here if the shell isn't up yet (it reads it on appear).
    @Published var requestedTab: AppShellView.Tab?

    private(set) var heldAction: ShortcutAction?

    init() {}

    /// Called by the App Intents and the quick-action scene delegate.
    public func open(_ action: ShortcutAction) {
        if let onAction {
            onAction(action)
        } else {
            heldAction = action
        }
    }

    /// Called by the app for a Home Screen quick action. Returns whether the
    /// type was one of ours.
    @discardableResult
    public func open(shortcutItemType: String) -> Bool {
        guard let action = ShortcutAction(shortcutItemType: shortcutItemType) else { return false }
        open(action)
        return true
    }

    /// Fires when a tab is asked for (and once on subscribe), for the shell
    /// to call `takeRequestedTab()`. Delivered on the next main-queue turn:
    /// `$requestedTab` itself emits in `willSet`, before the new value is
    /// stored, so a take inside that callback found nothing — "Chat with
    /// Merc" did nothing while the shell was already up.
    var requestedTabChanges: AnyPublisher<Void, Never> {
        $requestedTab
            .map { _ in () }
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    /// The requested tab, cleared — nil if none is waiting.
    func takeRequestedTab() -> AppShellView.Tab? {
        guard let tab = requestedTab else { return nil }
        requestedTab = nil
        return tab
    }

    private func deliverHeldAction() {
        guard let onAction, let action = heldAction else { return }
        heldAction = nil
        onAction(action)
    }
}
