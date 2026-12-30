import Foundation
import Testing
import NetworkingKit
@testable import PersistenceKit

/// The id a launch opens the chat with, on disk: it outlives the process, and
/// goes with the chat it names.
@Suite("The open chat's id on disk")
@MainActor
struct OpenConversationTests {
    private func withStore(_ body: (() throws -> SwiftDataChatStore, UserDefaults) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("open-chat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "open-chat-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        try body({ try SwiftDataChatStore(url: dir.appendingPathComponent("chat.store"), defaults: defaults) }, defaults)
    }

    @Test("The next launch reads what this one saved")
    func outlives() throws {
        try withStore { open, _ in
            let store = try open()
            #expect(store.openConversationId == nil)
            let id = store.createConversation(mode: .debate)
            store.openConversationId = id
            let next = try open()
            #expect(next.openConversationId == id)
        }
    }

    @Test("Deleting that chat, or every chat, forgets it; deleting another doesn't")
    func forgets() throws {
        try withStore { open, defaults in
            let store = try open()
            let debate = store.createConversation(mode: .debate), other = store.createConversation(mode: .socratic)
            store.openConversationId = debate
            store.delete(conversationId: other)
            #expect(store.openConversationId == debate)
            store.delete(conversationId: debate)
            #expect(store.openConversationId == nil)

            store.openConversationId = store.createConversation(mode: .discussion)
            store.deleteAll()
            #expect(store.openConversationId == nil)
            #expect(defaults.object(forKey: SwiftDataChatStore.openConversationKey) == nil)
        }
    }

    @Test("Something unreadable in its place is no chat")
    func unreadable() throws {
        try withStore { open, defaults in
            defaults.set("not an id", forKey: SwiftDataChatStore.openConversationKey)
            let store = try open()
            #expect(store.openConversationId == nil)
        }
    }
}
