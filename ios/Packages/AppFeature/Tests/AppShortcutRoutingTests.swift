import Foundation
import Combine
import Testing
@testable import AppFeature
import CurriculumFeature
import PersistenceKit

/// App Shortcuts and Home Screen quick actions: "Continue my lesson" and
/// "Chat with Merc" map onto the app's existing routes.
@Suite("App Shortcuts and quick-action routing")
struct AppShortcutRoutingTests {

    private static let ios = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // AppFeature
        .deletingLastPathComponent()   // Packages
        .deletingLastPathComponent()   // ios

    // MARK: - Route mapping

    @Test("Continue my lesson opens the next lesson through the reminder route")
    func continueOpensNextLesson() {
        #expect(ShortcutAction.continueLesson.route(nextLessonId: "u1_l3") == .lesson("u1_l3"))
        #expect(ShortcutAction.continueLesson.route(nextLessonId: "b1_l1") == .lesson("b1_l1"))
    }

    @Test("Continue my lesson with no lesson left lands on the path")
    func continueWithoutLessonLandsOnPath() {
        #expect(ShortcutAction.continueLesson.route(nextLessonId: nil) == .tab(.curriculum))
    }

    @Test("Continue my lesson follows the reminders and Home: past an unpassed check, in the learner's course")
    @MainActor
    func continueFollowsProgress() {
        let store = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        let unit1 = MercuriusCurriculum.units[0]
        #expect(ShortcutAction.continueLesson.route(progress: store, track: .deepDive)
                == .lesson(unit1.lessons[0].id))
        #expect(ShortcutAction.continueLesson.route(progress: store, track: .basics)
                == .lesson(BasicsCurriculum.allLessons[0].id))
        // Unit 1's lessons done, its check not taken: the next unit's first
        // lesson, as a tapped reminder and Home's main button open.
        for lesson in unit1.lessons { store.markCompleted(lesson.id) }
        let unit2Lesson1 = MercuriusCurriculum.units[1].lessons[0].id
        #expect(store.nextLessonId(in: .deepDive) == unit2Lesson1)
        #expect(ShortcutAction.continueLesson.route(progress: store, track: .deepDive) == .lesson(unit2Lesson1))
        // Every lesson done: the path.
        for unit in MercuriusCurriculum.units {
            for lesson in unit.lessons { store.markCompleted(lesson.id) }
        }
        #expect(ShortcutAction.continueLesson.route(progress: store, track: .deepDive) == .tab(.curriculum))
    }

    @Test("Continue my lesson reopens a lesson left half-finished, as Home's Continue does")
    @MainActor
    func continueReopensTheLessonLeftMidway() {
        // #123 + #144: Home's Continue reopens a lesson started in a later
        // unit and left mid-way; the shortcut named for it does the same.
        let store = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        let unit1 = MercuriusCurriculum.units[0]
        store.markCompleted(unit1.lessons[0].id)
        let left = MercuriusCurriculum.units[2].lessons[0]
        store.markOpened(left.id)
        store.markInProgress(left.id, conversationId: UUID())
        #expect(store.nextLessonId(in: .deepDive) == unit1.lessons[1].id)
        #expect(ShortcutAction.continueLesson.route(progress: store, track: .deepDive) == .lesson(left.id))
        // Only opened, not started: the path's next lesson, as on Home.
        let other = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        other.markCompleted(unit1.lessons[0].id)
        other.markOpened(left.id)
        #expect(ShortcutAction.continueLesson.route(progress: other, track: .deepDive)
                == .lesson(unit1.lessons[1].id))
    }

    @Test("Chat with Merc shows the Chat tab, whatever the next lesson")
    func chatShowsChatTab() {
        #expect(ShortcutAction.chatWithMerc.route(nextLessonId: nil) == .tab(.chat))
        #expect(ShortcutAction.chatWithMerc.route(nextLessonId: "u1_l3") == .tab(.chat))
    }

    @Test("Every route is a real destination tab, never an action tab")
    func routesAreDestinations() {
        for action in ShortcutAction.allCases {
            for next in [nil, "u2_l1"] as [String?] {
                if case .tab(let tab) = action.route(nextLessonId: next) {
                    #expect(tab.isDestination)
                }
            }
        }
    }

    @Test("The first-run flow ignores shortcuts; the gate-only flow and the app keep them")
    func firstRunIgnoresShortcuts() {
        #expect(ShortcutAction.isIgnored(showsGate: true, hasSeenOnboarding: false))
        #expect(!ShortcutAction.isIgnored(showsGate: true, hasSeenOnboarding: true))
        #expect(!ShortcutAction.isIgnored(showsGate: false, hasSeenOnboarding: true))
        // Finished in this launch (the flag pinned by a launch argument).
        #expect(!ShortcutAction.isIgnored(showsGate: false, hasSeenOnboarding: false))
    }

    // MARK: - Quick-action types

    @Test("Quick-action types round-trip")
    func itemTypesRoundTrip() {
        for action in ShortcutAction.allCases {
            #expect(ShortcutAction(shortcutItemType: action.shortcutItemType) == action)
        }
        #expect(ShortcutAction.continueLesson.shortcutItemType
                == "com.mayoailiteracy.mercurius.native.shortcut.continueLesson")
        #expect(ShortcutAction.chatWithMerc.shortcutItemType
                == "com.mayoailiteracy.mercurius.native.shortcut.chatWithMerc")
    }

    @Test("Other quick-action types are not ours")
    func foreignTypesRejected() {
        #expect(ShortcutAction(shortcutItemType: "") == nil)
        #expect(ShortcutAction(shortcutItemType: "continueLesson") == nil)
        #expect(ShortcutAction(shortcutItemType: "com.example.shortcut.continueLesson") == nil)
        #expect(ShortcutAction(shortcutItemType: ShortcutAction.itemTypePrefix) == nil)
        #expect(ShortcutAction(shortcutItemType: ShortcutAction.itemTypePrefix + "deleteEverything") == nil)
    }

    @Test("project.yml declares exactly the quick actions ShortcutAction knows, each declared once")
    func projectDeclaresQuickActions() throws {
        let yml = try String(contentsOf: Self.ios.appendingPathComponent("project.yml"), encoding: .utf8)
        let declared = yml.split(separator: "\n")
            .compactMap { line -> String? in
                let parts = line.split(separator: ":", maxSplits: 1)
                guard parts.count == 2,
                      parts[0].trimmingCharacters(in: .whitespaces) == "- UIApplicationShortcutItemType"
                else { return nil }
                return parts[1].trimmingCharacters(in: .whitespaces)
            }
        #expect(Set(declared) == Set(ShortcutAction.allCases.map(\.shortcutItemType)))
        #expect(declared.count == ShortcutAction.allCases.count)
    }

    @Test("The app target's App Shortcuts open both actions")
    func appIntentsOpenBothActions() throws {
        let source = try String(
            contentsOf: Self.ios.appendingPathComponent("Mercurius/App/MercuriusShortcuts.swift"),
            encoding: .utf8)
        #expect(source.contains("AppShortcutRouter.shared.open(.continueLesson)"))
        #expect(source.contains("AppShortcutRouter.shared.open(.chatWithMerc)"))
        #expect(source.contains("AppShortcutsProvider"))
    }

    // MARK: - Router

    @Test("An action before anyone listens is held, then delivered once")
    @MainActor
    func heldUntilHandlerSet() {
        let router = AppShortcutRouter()
        router.open(.chatWithMerc)
        #expect(router.heldAction == .chatWithMerc)

        var received: [ShortcutAction] = []
        router.onAction = { received.append($0) }
        #expect(received == [.chatWithMerc])
        #expect(router.heldAction == nil)

        router.open(.continueLesson)
        #expect(received == [.chatWithMerc, .continueLesson])
    }

    @Test("Only our quick-action types reach the handler")
    @MainActor
    func openByItemType() {
        let router = AppShortcutRouter()
        var received: [ShortcutAction] = []
        router.onAction = { received.append($0) }
        #expect(router.open(shortcutItemType: ShortcutAction.continueLesson.shortcutItemType))
        #expect(!router.open(shortcutItemType: "com.example.other"))
        #expect(received == [.continueLesson])
    }

    @Test("A requested tab is taken once")
    @MainActor
    func requestedTabTakenOnce() {
        let router = AppShortcutRouter()
        #expect(router.takeRequestedTab() == nil)
        router.requestedTab = .chat
        #expect(router.takeRequestedTab() == .chat)
        #expect(router.takeRequestedTab() == nil)
        #expect(router.requestedTab == nil)
    }

    @Test("A tab asked for while the shell is up can be taken when the change arrives")
    @MainActor
    func requestedTabChangeDeliversAfterStore() async {
        // The shell takes the tab in its onReceive callback. With the raw
        // `$requestedTab` (willSet) that take found nil, so a quick action
        // chosen while the shell was up never switched tabs.
        let router = AppShortcutRouter()
        var taken: [AppShellView.Tab] = []
        let subscription = router.requestedTabChanges.sink { _ in
            if let tab = router.takeRequestedTab() { taken.append(tab) }
        }
        router.requestedTab = .chat
        for _ in 0..<50 where taken.isEmpty {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(taken == [.chat])
        #expect(router.requestedTab == nil)
        subscription.cancel()
    }
}
