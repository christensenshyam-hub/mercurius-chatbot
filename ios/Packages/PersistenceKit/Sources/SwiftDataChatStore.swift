import Foundation
import SwiftData
import NetworkingKit

/// SwiftData-backed implementation of `ChatStore`.
///
/// Construction can throw (Swift Data can fail to set up its container
/// on disk); callers should fall back to `InMemoryChatStore` in that
/// unlikely case rather than crashing the app.
@MainActor
public final class SwiftDataChatStore: ChatStore {
    private let container: ModelContainer
    private var context: ModelContext { container.mainContext }

    /// Construct a store backed by disk.
    public init() throws {
        let schema = Schema([ConversationRecord.self, MessageRecord.self])
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false
        )
        self.container = try ModelContainer(for: schema, configurations: [config])
    }

    /// Construct an in-memory-only container — useful for tests that
    /// specifically want to exercise the SwiftData code path without
    /// touching the filesystem.
    public static func inMemory() throws -> SwiftDataChatStore {
        let store = try SwiftDataChatStore(inMemory: true)
        return store
    }

    private init(inMemory: Bool) throws {
        let schema = Schema([ConversationRecord.self, MessageRecord.self])
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: inMemory
        )
        self.container = try ModelContainer(for: schema, configurations: [config])
    }

    /// A store backed by the file at `url`. Tests use it to open a store an
    /// older build wrote and check the migration.
    init(url: URL) throws {
        let schema = Schema([ConversationRecord.self, MessageRecord.self])
        let config = ModelConfiguration(schema: schema, url: url)
        self.container = try ModelContainer(for: schema, configurations: [config])
    }

    /// The context, for tests that seed records the way an older build
    /// left them (summary not cached yet).
    var modelContextForTesting: ModelContext { context }

    /// How many times a summary was rebuilt from a thread's messages. The
    /// history list reads cached columns, so this stays flat across list
    /// calls once each thread is cached; tests hold it to that.
    private(set) var summaryRebuildCount = 0

    // MARK: - ChatStore: lookup

    public func latestConversationId() -> UUID? {
        // Exclude curriculum lesson threads — they must never resurface as the
        // user's "current" main chat on launch.
        let curriculum = ChatStoreTag.curriculum
        var descriptor = FetchDescriptor<ConversationRecord>(
            predicate: #Predicate { $0.mode != curriculum },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        do {
            return try context.fetch(descriptor).first?.id
        } catch {
            return nil
        }
    }

    public func latestConversationId(in mode: ChatMode) -> UUID? {
        // Filter on the raw-value string column. Capture the rawValue
        // into a local before the predicate so the macro can fold it.
        let raw = mode.rawValue
        var descriptor = FetchDescriptor<ConversationRecord>(
            predicate: #Predicate { $0.mode == raw },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        do {
            return try context.fetch(descriptor).first?.id
        } catch {
            return nil
        }
    }

    // MARK: - ChatStore: mutation

    public func createConversation(mode: ChatMode) -> UUID {
        let convo = ConversationRecord(mode: mode)
        context.insert(convo)
        try? context.save()
        return convo.id
    }

    public func createCurriculumConversation() -> UUID {
        let convo = ConversationRecord(modeRaw: ChatStoreTag.curriculum)
        context.insert(convo)
        try? context.save()
        return convo.id
    }

    public func loadMessages(conversationId: UUID) -> [StoredMessage] {
        guard let convo = fetchConversation(id: conversationId) else { return [] }
        return convo.messages
            .sorted { $0.createdAt < $1.createdAt }
            .map { record in
                StoredMessage(
                    id: record.id,
                    role: record.role,
                    content: record.content,
                    createdAt: record.createdAt
                )
            }
    }

    public func loadConversation(conversationId: UUID) -> StoredConversation? {
        guard let convo = fetchConversation(id: conversationId) else { return nil }
        let messages = convo.messages
            .sorted { $0.createdAt < $1.createdAt }
            .map { record in
                StoredMessage(
                    id: record.id,
                    role: record.role,
                    content: record.content,
                    createdAt: record.createdAt
                )
            }
        return StoredConversation(
            id: convo.id,
            mode: convo.mode,
            messages: messages,
            createdAt: convo.createdAt,
            updatedAt: convo.updatedAt
        )
    }

    public func append(_ message: StoredMessage, to conversationId: UUID) {
        guard let convo = fetchConversation(id: conversationId) else { return }
        // `MessageRecord.id` is unique, so re-appending a saved id updates
        // that row at save time instead of adding one. Counting it as a new
        // message would drift the cached count, so recount after the save.
        let replacesSaved = convo.messages.contains { $0.id == message.id }
        let record = MessageRecord(
            id: message.id,
            role: message.role,
            content: message.content,
            createdAt: message.createdAt
        )
        record.conversation = convo
        convo.messages.append(record)
        convo.updatedAt = Date()
        guard replacesSaved else {
            noteAppended(message, to: convo)
            try? context.save()
            return
        }
        try? context.save()
        rebuildSummary(of: convo)
        try? context.save()
    }

    public func removeMessage(id messageId: UUID, from conversationId: UUID) {
        guard let convo = fetchConversation(id: conversationId),
              let record = convo.messages.first(where: { $0.id == messageId }) else { return }
        // Out of the relationship first, so the conversation never hands
        // back a deleted record.
        convo.messages.removeAll { $0.id == messageId }
        context.delete(record)
        // Rare (a photo turn going back to the composer): rebuild outright.
        rebuildSummary(of: convo)
        try? context.save()
    }

    /// Reads only the cached summary columns, so listing never faults any
    /// thread's messages (this runs on the main actor after every finished
    /// reply on the Mac). A thread from an older build is summarised from
    /// its messages once, here, and the result saved.
    public func listConversations() -> [ConversationSummary] {
        // Curriculum lesson threads are not part of chat history: leave them
        // out of the fetch rather than loading and dropping them.
        let curriculum = ChatStoreTag.curriculum
        let descriptor = FetchDescriptor<ConversationRecord>(
            predicate: #Predicate { $0.mode != curriculum },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let records = (try? context.fetch(descriptor)) ?? []
        var rebuiltAny = false
        for record in records where record.summaryVersion != SummaryText.cacheVersion {
            rebuildSummary(of: record)
            rebuiltAny = true
        }
        if rebuiltAny { try? context.save() }
        return records.map(Self.summary(from:))
    }

    public func delete(conversationId: UUID) {
        guard let convo = fetchConversation(id: conversationId) else { return }
        context.delete(convo)
        try? context.save()
    }

    public func deleteAll() {
        // Only delete conversations — the `.cascade` relationship rule
        // on `ConversationRecord.messages` removes their messages too.
        // Deleting messages explicitly alongside would race against the
        // cascade and triggered optimistic-locking failures on iOS 17.
        do {
            try context.delete(model: ConversationRecord.self)
            try context.save()
        } catch {
            // Swallow — "start over" should never fail the UI even if
            // the deletion is partial. The next session will still be
            // clean from the user's perspective because the session
            // id is regenerated in Keychain.
        }
    }

    // MARK: - Private

    private func fetchConversation(id: UUID) -> ConversationRecord? {
        var descriptor = FetchDescriptor<ConversationRecord>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Builds a `ConversationSummary` from a record's cached summary
    /// columns. Never touches `messages`. The title / preview were shaped
    /// by `SummaryText` when cached, the same rules `InMemoryChatStore`
    /// applies, so the two stores render alike.
    static func summary(from record: ConversationRecord) -> ConversationSummary {
        ConversationSummary(
            id: record.id,
            mode: record.mode,
            title: record.summaryTitle ?? SummaryText.title(from: nil),
            preview: record.summaryPreview,
            messageCount: record.summaryMessageCount,
            createdAt: record.createdAt,
            updatedAt: record.updatedAt
        )
    }

    /// Keeps the cached summary in step with one appended message without
    /// re-reading the thread. Messages normally arrive in `createdAt` order;
    /// one that doesn't (or a summary that isn't cached yet) rebuilds the
    /// summary from the thread instead, so the cache never drifts from what
    /// sorting the messages would give.
    private func noteAppended(_ message: StoredMessage, to convo: ConversationRecord) {
        let inOrder = convo.summaryLastMessageAt.map { message.createdAt >= $0 } ?? true
        guard convo.summaryVersion == SummaryText.cacheVersion, inOrder else {
            rebuildSummary(of: convo)
            return
        }
        convo.summaryMessageCount += 1
        convo.summaryPreview = SummaryText.preview(from: message.content)
        convo.summaryLastMessageAt = message.createdAt
        if convo.summaryTitle == nil, message.role == "user" {
            convo.summaryTitle = SummaryText.title(from: message.content)
        }
    }

    /// Rebuilds the cached summary from the thread's messages, with the
    /// rules the list has always used: title from the first user message,
    /// preview from the last message, both by `createdAt`.
    private func rebuildSummary(of convo: ConversationRecord) {
        summaryRebuildCount += 1
        let sorted = convo.messages.sorted { $0.createdAt < $1.createdAt }
        let firstUser = sorted.first { $0.role == "user" }
        convo.summaryTitle = firstUser.map { SummaryText.title(from: $0.content) }
        convo.summaryPreview = SummaryText.preview(from: sorted.last?.content)
        convo.summaryMessageCount = sorted.count
        convo.summaryLastMessageAt = sorted.last?.createdAt
        convo.summaryVersion = SummaryText.cacheVersion
    }
}

/// Shared text-shaping rules so both in-memory and disk-backed stores
/// produce identical summaries.
enum SummaryText {
    /// Version of the summaries `SwiftDataChatStore` caches on
    /// `ConversationRecord`. Bump it whenever the rules below change, and
    /// every cached summary is rebuilt the next time the list loads.
    static let cacheVersion = 1

    /// 60-char ceiling on titles. Keeps long first-message walls of
    /// text from blowing out the row height in the history list.
    static let titleMaxLength = 60

    /// 100-char ceiling on previews. Slightly more breathing room
    /// than the title since previews are secondary text.
    static let previewMaxLength = 100

    static func title(from content: String?) -> String {
        guard let content, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "New chat"
        }
        return truncate(content, to: titleMaxLength)
    }

    static func preview(from content: String?) -> String {
        guard let content, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ""
        }
        return truncate(content, to: previewMaxLength)
    }

    private static func truncate(_ text: String, to limit: Int) -> String {
        let trimmed = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        guard trimmed.count > limit else { return trimmed }
        let endIndex = trimmed.index(trimmed.startIndex, offsetBy: limit)
        return String(trimmed[..<endIndex]) + "…"
    }
}
