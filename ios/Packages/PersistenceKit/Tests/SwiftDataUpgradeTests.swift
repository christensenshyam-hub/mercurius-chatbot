import Testing
import Foundation
import SwiftData
@testable import PersistenceKit
import NetworkingKit

/// The chat store as it was before Spec R2 (398206b): no
/// `MessageRecord.meta`, no `ConversationRecord.tutoring`. Same entity
/// names, so a store file written with it is what an upgrading device has.
enum ChatSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [ConversationRecord.self, MessageRecord.self] }

    @Model
    final class ConversationRecord {
        @Attribute(.unique) var id: UUID
        var mode: String = ChatMode.socratic.rawValue
        var createdAt: Date
        var updatedAt: Date
        @Relationship(deleteRule: .cascade, inverse: \MessageRecord.conversation)
        var messages: [MessageRecord]

        init(id: UUID, mode: String, createdAt: Date) {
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
        var conversation: ConversationRecord?

        init(id: UUID, role: String, content: String, createdAt: Date) {
            self.id = id
            self.role = role
            self.content = content
            self.createdAt = createdAt
        }
    }
}

/// Spec R2's two additive attributes upgrade an existing store in place
/// (SwiftData lightweight migration): every conversation and message reads
/// back, legacy rows have no style (question-first) and no meta, and the
/// new attributes then save and load. PROGRESS.md decision 10.
@Suite("SwiftData upgrade: Spec R2 additive attributes", .serialized)
@MainActor
struct SwiftDataUpgradeTests {
    @Test("A store written before Spec R2 opens, reads back whole, and takes the new attributes")
    func upgradeInPlace() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spec-r2-upgrade-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("chat.store")

        let socraticId = UUID()
        let debateId = UUID()
        let lessonId = UUID()
        let t0 = Date(timeIntervalSince1970: 1_790_000_000)
        let messageIds = (0..<4).map { _ in UUID() }

        // 1. The old app writes its store.
        do {
            let schema = Schema(versionedSchema: ChatSchemaV1.self)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
            let context = ModelContext(container)
            let socratic = ChatSchemaV1.ConversationRecord(id: socraticId, mode: "socratic", createdAt: t0)
            let debate = ChatSchemaV1.ConversationRecord(id: debateId, mode: "debate", createdAt: t0.addingTimeInterval(10))
            let lesson = ChatSchemaV1.ConversationRecord(id: lessonId, mode: "curriculum", createdAt: t0.addingTimeInterval(20))
            for convo in [socratic, debate, lesson] { context.insert(convo) }
            let rows: [(UUID, String, String, ChatSchemaV1.ConversationRecord)] = [
                (messageIds[0], "user", "What is 3(x − 2) = 12?", socratic),
                (messageIds[1], "assistant", "Before I answer — what would you do first?", socratic),
                (messageIds[2], "user", "AI will replace teachers.", debate),
                (messageIds[3], "assistant", "Let's start the lesson.", lesson),
            ]
            for (index, row) in rows.enumerated() {
                let record = ChatSchemaV1.MessageRecord(id: row.0, role: row.1, content: row.2,
                                                        createdAt: t0.addingTimeInterval(Double(index)))
                record.conversation = row.3
                row.3.messages.append(record)
                context.insert(record)
            }
            try context.save()
        }

        // 2. The Spec R2 app opens the same file.
        let store = try SwiftDataChatStore(url: url)
        let socratic = try #require(store.loadConversation(conversationId: socraticId))
        #expect(socratic.mode == "socratic")
        #expect(socratic.tutoring == nil)   // legacy → question-first
        #expect(socratic.messages.map(\.id) == [messageIds[0], messageIds[1]])
        let contents: [String] = socratic.messages.map(\.content)
        #expect(contents == ["What is 3(x − 2) = 12?", "Before I answer — what would you do first?"])
        #expect(socratic.messages.allSatisfy { $0.meta == nil })
        let debate = try #require(store.loadConversation(conversationId: debateId))
        #expect(debate.mode == "debate")
        #expect(debate.messages.map(\.content) == ["AI will replace teachers."])
        // Lessons stay out of history and the latest chat, as before.
        let listed: Set<UUID> = Set(store.listConversations().map(\.id))
        let expected: Set<UUID> = [socraticId, debateId]
        #expect(listed == expected)
        #expect(store.loadConversation(conversationId: lessonId)?.messages.count == 1)

        // 3. The new attributes save and read back, and an update rewrites in place.
        store.setTutoring("answer_first", for: socraticId)
        let meta = Data(#"{"v":1,"serverMessageId":"m1"}"#.utf8)
        store.update(StoredMessage(id: messageIds[1], role: "assistant", content: "4 mol H₂O",
                                   createdAt: t0.addingTimeInterval(1), meta: meta), in: socraticId)
        let newId = UUID()
        store.append(StoredMessage(id: newId, role: "user", content: "oxygen", createdAt: t0.addingTimeInterval(9),
                                   meta: Data(#"{"v":1}"#.utf8)), to: socraticId)
        let reopened = try SwiftDataChatStore(url: url)
        let after = try #require(reopened.loadConversation(conversationId: socraticId))
        #expect(after.tutoring == "answer_first")
        #expect(after.messages.count == 3)
        #expect(after.messages[1].content == "4 mol H₂O")
        #expect(after.messages[1].meta == meta)
        #expect(after.messages.last?.id == newId)
    }

    @Test("update and setTutoring are no-ops for unknown ids")
    func unknownIds() throws {
        let store = try SwiftDataChatStore.inMemory()
        store.update(StoredMessage(id: UUID(), role: "user", content: "x", createdAt: Date()), in: UUID())
        store.setTutoring("guide_first", for: UUID())
        let convo = store.createConversation(mode: .socratic)
        store.update(StoredMessage(id: UUID(), role: "user", content: "x", createdAt: Date()), in: convo)
        #expect(store.loadConversation(conversationId: convo)?.messages.isEmpty == true)
    }

    @Test("The in-memory store mirrors update and setTutoring")
    func inMemoryMirror() {
        let store = InMemoryChatStore()
        let convo = store.createConversation(mode: .socratic)
        let id = UUID()
        store.append(StoredMessage(id: id, role: "assistant", content: "a", createdAt: Date()), to: convo)
        store.update(StoredMessage(id: id, role: "assistant", content: "b", createdAt: Date(),
                                   meta: Data("{}".utf8)), in: convo)
        store.setTutoring("guide_first", for: convo)
        let loaded = store.loadConversation(conversationId: convo)
        #expect(loaded?.messages.first?.content == "b")
        #expect(loaded?.messages.first?.meta == Data("{}".utf8))
        #expect(loaded?.tutoring == "guide_first")
    }
}
