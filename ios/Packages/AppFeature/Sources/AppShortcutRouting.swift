import Foundation
import Combine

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

    /// "Continue my lesson" opens the lesson at the learner's frontier in
    /// the course they follow; when the frontier is a unit check, or the
    /// course is finished, it lands on the learning path, where the next
    /// stop is the highlighted node. "Chat with Merc" shows the Chat tab.
    func route(frontierLessonId: String?) -> Route {
        switch self {
        case .continueLesson:
            if let frontierLessonId { return .lesson(frontierLessonId) }
            return .tab(.curriculum)
        case .chatWithMerc:
            return .tab(.chat)
        }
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
