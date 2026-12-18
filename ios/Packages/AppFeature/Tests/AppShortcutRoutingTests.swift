import Foundation
import Testing
@testable import AppFeature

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

    @Test("Continue my lesson opens the frontier lesson through the reminder route")
    func continueOpensFrontierLesson() {
        #expect(ShortcutAction.continueLesson.route(frontierLessonId: "u1_l3") == .lesson("u1_l3"))
        #expect(ShortcutAction.continueLesson.route(frontierLessonId: "b1_l1") == .lesson("b1_l1"))
    }

    @Test("Continue my lesson with no frontier lesson (a unit check, or done) lands on the path")
    func continueWithoutLessonLandsOnPath() {
        #expect(ShortcutAction.continueLesson.route(frontierLessonId: nil) == .tab(.curriculum))
    }

    @Test("Chat with Merc shows the Chat tab, whatever the frontier")
    func chatShowsChatTab() {
        #expect(ShortcutAction.chatWithMerc.route(frontierLessonId: nil) == .tab(.chat))
        #expect(ShortcutAction.chatWithMerc.route(frontierLessonId: "u1_l3") == .tab(.chat))
    }

    @Test("Every route is a real destination tab, never an action tab")
    func routesAreDestinations() {
        for action in ShortcutAction.allCases {
            for frontier in [nil, "u2_l1"] as [String?] {
                if case .tab(let tab) = action.route(frontierLessonId: frontier) {
                    #expect(tab.isDestination)
                }
            }
        }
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
}
