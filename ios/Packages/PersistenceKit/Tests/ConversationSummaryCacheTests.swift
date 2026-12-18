import Testing
import Foundation
import SwiftData
import NetworkingKit
@testable import PersistenceKit

/// Same CI carve-out as `SwiftDataChatStoreTests`: SwiftData's
/// `ModelContainer` fatals under `swift test` on GitHub-hosted runners.
private let isRunningUnderCI: Bool = ProcessInfo.processInfo.environment["CI"] == "true"

/// The chat history list reads summaries cached on `ConversationRecord`
/// instead of faulting every thread's messages on the main actor.
@Suite(
    "SwiftDataChatStore cached history summaries",
    .disabled(if: isRunningUnderCI, "SwiftData ModelContainer fatals under swift test on CI (Xcode 16.2). Covered by the xcodebuild simulator run instead.")
)
@MainActor
struct ConversationSummaryCacheTests {

    private func message(_ role: String, _ content: String, at seconds: TimeInterval) -> StoredMessage {
        StoredMessage(id: UUID(), role: role, content: content, createdAt: Date(timeIntervalSince1970: seconds))
    }

    /// Seeds a thread the way a build from before the cache left it:
    /// messages saved, summary columns at their migration defaults.
    @discardableResult
    private func seedUncachedThread(
        in context: ModelContext,
        messages count: Int,
        startingAt base: TimeInterval
    ) -> UUID {
        let convo = ConversationRecord(mode: .socratic, createdAt: Date(timeIntervalSince1970: base))
        convo.summaryVersion = 0
        context.insert(convo)
        for i in 0..<count {
            let record = MessageRecord(
                role: i.isMultiple(of: 2) ? "user" : "assistant",
                content: "Message \(i) in thread \(Int(base))",
                createdAt: Date(timeIntervalSince1970: base + Double(i))
            )
            record.conversation = convo
            convo.messages.append(record)
        }
        return convo.id
    }

    @Test("Summaries match the in-memory store's across appends, removals and out-of-order turns")
    func parityWithInMemoryStore() throws {
        let disk = try SwiftDataChatStore.inMemory()
        let memory = InMemoryChatStore()
        let long = String(repeating: "How do language models pick the next word? ", count: 5)
        let a = disk.createConversation(mode: .socratic)
        let b = memory.createConversation(mode: .socratic)
        func both(_ m: StoredMessage) {
            disk.append(m, to: a)
            memory.append(m, to: b)
        }
        func expectSame(_ comment: Comment) {
            let d = disk.listConversations().first
            let m = memory.listConversations().first
            #expect(d?.title == m?.title, comment)
            #expect(d?.preview == m?.preview, comment)
            #expect(d?.messageCount == m?.messageCount, comment)
        }

        expectSame("empty thread")
        both(message("assistant", "Hi! What are we looking at today?", at: 10))
        expectSame("assistant only: title stays New chat")
        #expect(disk.listConversations().first?.title == "New chat")
        both(message("user", "   \n  ", at: 20))
        expectSame("a blank first user turn")
        both(message("user", long, at: 30))
        expectSame("a long user turn after the blank one")
        both(message("assistant", long + "\nSecond line.", at: 40))
        expectSame("long multi-line preview")
        // Lands before the last message: the cache must not take it as the preview.
        let early = message("user", "Earlier question", at: 15)
        both(early)
        expectSame("out-of-order append")
        disk.removeMessage(id: early.id, from: a)
        memory.removeMessage(id: early.id, from: b)
        expectSame("after removing a message")
        #expect(disk.listConversations().first?.messageCount == 4)
    }

    @Test("Listing 200 threads x 100 messages summarises each thread once, then reads only the cache")
    func listingReadsCacheNotMessages() throws {
        let store = try SwiftDataChatStore.inMemory()
        let context = store.modelContextForTesting
        var ids: [UUID] = []
        for t in 0..<200 {
            ids.append(seedUncachedThread(in: context, messages: 100, startingAt: Double(t * 1_000)))
        }
        try context.save()

        // First list after the upgrade: every old thread is summarised once.
        let first = store.listConversations()
        #expect(first.count == 200)
        #expect(store.summaryRebuildCount == 200)
        let sample = try #require(first.first { $0.id == ids[7] })
        #expect(sample.title == "Message 0 in thread 7000")
        #expect(sample.preview == "Message 99 in thread 7000")
        #expect(sample.messageCount == 100)

        // Every later list (the Mac refreshes after each finished reply)
        // reads the cached columns and never goes back to the messages.
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for _ in 0..<5 { _ = store.listConversations() }
        }
        #expect(store.summaryRebuildCount == 200)
        print("listConversations, 200 cached threads x 100 messages, 5 calls: \(elapsed)")

        // A new turn updates its thread's summary in place.
        store.append(message("assistant", "A fresh reply", at: 7_500), to: ids[7])
        let after = try #require(store.listConversations().first)
        #expect(after.id == ids[7], "the thread that just got a reply sorts first")
        #expect(after.preview == "A fresh reply")
        #expect(after.messageCount == 101)
        #expect(after.title == "Message 0 in thread 7000")
        #expect(store.summaryRebuildCount == 200)
    }

    @Test("Threads built through append are cached from the start")
    func appendKeepsCacheCurrent() throws {
        let store = try SwiftDataChatStore.inMemory()
        let id = store.createConversation(mode: .debate)
        store.append(message("assistant", "Pick a side.", at: 1), to: id)
        store.append(message("user", "Phones in class", at: 2), to: id)
        store.append(message("assistant", "Why?", at: 3), to: id)
        let summary = try #require(store.listConversations().first)
        #expect(summary.title == "Phones in class")
        #expect(summary.preview == "Why?")
        #expect(summary.messageCount == 3)
        #expect(store.summaryRebuildCount == 0)
    }

    @Test("Re-appending a saved message id keeps the cached count equal to the saved messages")
    func reappendedIdDoesNotDriftCount() throws {
        let store = try SwiftDataChatStore.inMemory()
        let id = store.createConversation(mode: .socratic)
        store.append(message("user", "What is a token?", at: 1), to: id)
        let reply = message("assistant", "A small", at: 2)
        store.append(reply, to: id)
        // Same id again: the unique id makes SwiftData update the saved row.
        store.append(StoredMessage(id: reply.id, role: "assistant", content: "A small chunk of text.",
                                   createdAt: reply.createdAt), to: id)
        let saved = store.loadMessages(conversationId: id)
        let summary = try #require(store.listConversations().first)
        #expect(summary.messageCount == saved.count)
        #expect(summary.preview == saved.last?.content)
        #expect(summary.title == "What is a token?")
    }

    @Test("A store written by the build before the cache opens, keeps its chats, and lists them")
    func opensStoreFromOlderSchema() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("summary-cache-migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("default.store")

        let threadId = UUID()
        let lessonId = UUID()
        do {
            let schema = Schema([PreCacheSchema.ConversationRecord.self, PreCacheSchema.MessageRecord.self])
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
            let context = ModelContext(container)
            let convo = PreCacheSchema.ConversationRecord(id: threadId, mode: ChatMode.socratic.rawValue)
            context.insert(convo)
            for (i, (role, text)) in [("assistant", "Welcome back."), ("user", "What is a token?"), ("assistant", "A small chunk of text.")].enumerated() {
                let m = PreCacheSchema.MessageRecord(role: role, content: text, createdAt: Date(timeIntervalSince1970: Double(i)))
                m.conversation = convo
                convo.messages.append(m)
            }
            context.insert(PreCacheSchema.ConversationRecord(id: lessonId, mode: ChatStoreTag.curriculum))
            try context.save()
        }

        let store = try SwiftDataChatStore(url: url)
        let list = store.listConversations()
        #expect(list.map(\.id) == [threadId])
        #expect(list.first?.title == "What is a token?")
        #expect(list.first?.preview == "A small chunk of text.")
        #expect(list.first?.messageCount == 3)
        #expect(store.loadMessages(conversationId: threadId).count == 3)
        #expect(store.loadConversation(conversationId: lessonId) != nil)

        // The backfill was saved: a fresh open reads it without rebuilding.
        let reopened = try SwiftDataChatStore(url: url)
        #expect(reopened.listConversations().first?.messageCount == 3)
        #expect(reopened.summaryRebuildCount == 0)
    }
}

/// `ConversationRecord` / `MessageRecord` exactly as builds before the
/// summary cache shipped them (same entity names, no summary columns),
/// to write a store the way an existing install has one on disk.
enum PreCacheSchema {
    @Model
    final class ConversationRecord {
        @Attribute(.unique) var id: UUID
        var mode: String = ChatMode.socratic.rawValue
        var createdAt: Date
        var updatedAt: Date
        @Relationship(deleteRule: .cascade, inverse: \PreCacheSchema.MessageRecord.conversation)
        var messages: [PreCacheSchema.MessageRecord]

        init(id: UUID, mode: String, createdAt: Date = Date()) {
            self.id = id
            self.mode = mode
            self.createdAt = createdAt
            self.updatedAt = createdAt
            self.messages = []
        }
    }

    @Model
    final class MessageRecord {
        @Attribute(.unique) var id: UUID
        var role: String
        var content: String
        var createdAt: Date
        var conversation: PreCacheSchema.ConversationRecord?

        init(id: UUID = UUID(), role: String, content: String, createdAt: Date) {
            self.id = id
            self.role = role
            self.content = content
            self.createdAt = createdAt
        }
    }
}
