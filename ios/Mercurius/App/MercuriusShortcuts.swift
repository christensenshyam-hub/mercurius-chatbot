import AppIntents
import AppFeature

// App Shortcuts: "Continue my lesson" and "Chat with Merc" in Spotlight,
// Siri and the Shortcuts app, with no setup by the student. Each opens the
// app and hands its action to `AppShortcutRouter`, which routes it the way
// the Home Screen quick actions (project.yml) and a tapped reminder go —
// the consent gate still comes first. Nothing about their use is recorded.

struct ContinueLessonIntent: AppIntent {
    static let title: LocalizedStringResource = "Continue my lesson"
    static let description = IntentDescription("Opens Mercurius at your next lesson.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppShortcutRouter.shared.open(.continueLesson)
        return .result()
    }
}

struct ChatWithMercIntent: AppIntent {
    static let title: LocalizedStringResource = "Chat with Merc"
    static let description = IntentDescription("Opens your chat with Merc in Mercurius.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppShortcutRouter.shared.open(.chatWithMerc)
        return .result()
    }
}

struct MercuriusShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ContinueLessonIntent(),
            phrases: [
                "Continue my lesson in \(.applicationName)",
                "Continue my \(.applicationName) lesson",
            ],
            shortTitle: "Continue my lesson",
            systemImageName: "book"
        )
        AppShortcut(
            intent: ChatWithMercIntent(),
            phrases: [
                "Chat with Merc in \(.applicationName)",
                "Open my \(.applicationName) chat",
            ],
            shortTitle: "Chat with Merc",
            systemImageName: "bubble.left.and.bubble.right"
        )
    }
}
