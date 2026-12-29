import Foundation
import NetworkingKit

/// Sentinel conversation tags that are deliberately NOT `ChatMode` cases.
public enum ChatStoreTag {
    /// `mode` value for curriculum lesson conversations. Kept out of the main
    /// chat's latest-conversation + history reads so lessons never surface as
    /// the user's "current chat" or in Chat History.
    public static let curriculum = "curriculum"
}

/// Plain-old-value representation of a stored message, decoupled from
/// the SwiftData `@Model` class. Features consume this type — they
/// never see `MessageRecord` directly.
public struct StoredMessage: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let role: String
    public let content: String
    public let createdAt: Date
    /// Spec R2 metadata (`MessageRecord.meta`); nil for most messages and
    /// every message saved before it.
    public let meta: Data?

    public init(id: UUID, role: String, content: String, createdAt: Date, meta: Data? = nil) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.meta = meta
    }
}

/// Lightweight summary of a stored conversation — enough to render a
/// row in the chat-history list without hydrating every message.
///
/// Sorted by `updatedAt` descending so the most recently active
/// conversation comes first. `title` is a short, derived label
/// (typically the first user message); `preview` is a snippet from
/// the most recent message regardless of role.
public struct ConversationSummary: Identifiable, Equatable, Sendable, Hashable {
    public let id: UUID
    /// `ChatMode.rawValue` — string form is forward-compatible with
    /// future modes the client might not know about. Consumers map
    /// to `ChatMode` at the UI boundary.
    public let mode: String
    public let title: String
    public let preview: String
    public let messageCount: Int
    public let createdAt: Date
    public let updatedAt: Date
    /// `ConversationRecord.tutoring` (Spec R2): how an ordinary thread
    /// teaches, `TutoringStyle.rawValue`; nil when none is recorded.
    public let tutoring: String?

    public init(
        id: UUID,
        mode: String,
        title: String,
        preview: String,
        messageCount: Int,
        createdAt: Date,
        updatedAt: Date,
        tutoring: String? = nil
    ) {
        self.id = id
        self.mode = mode
        self.title = title
        self.preview = preview
        self.messageCount = messageCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.tutoring = tutoring
    }
}

/// Full-fidelity conversation read — id, mode, every message,
/// timestamps. Used when reopening an archived chat to seed
/// `ChatViewModel.messages` and synchronize `currentMode`.
public struct StoredConversation: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let mode: String
    public let messages: [StoredMessage]
    public let createdAt: Date
    public let updatedAt: Date
    /// `ConversationRecord.tutoring`: nil for a thread with no recorded style.
    public let tutoring: String?

    public init(
        id: UUID,
        mode: String,
        messages: [StoredMessage],
        createdAt: Date,
        updatedAt: Date,
        tutoring: String? = nil
    ) {
        self.id = id
        self.mode = mode
        self.messages = messages
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.tutoring = tutoring
    }
}

extension StoredConversation {
    /// The thread's on-device title, by Chat History's rule (its first
    /// message from the student, trimmed to one short line). Nil when the
    /// student hasn't written anything yet — History calls that "New chat".
    public var title: String? {
        let first = messages.first { $0.role == "user" }?.content
        guard let first, !first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return SummaryText.title(from: first)
    }

    /// At least one full exchange: a message from the student and a reply
    /// from Merc, each with words in it.
    public var hasExchange: Bool {
        func said(_ role: String) -> Bool {
            messages.contains { $0.role == role && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        return said("user") && said("assistant")
    }
}

/// Narrow persistence interface `ChatFeature` depends on. `ChatViewModel`
/// gets one of these injected — in production a `SwiftDataChatStore`,
/// in tests an `InMemoryChatStore`.
///
/// All methods are MainActor-isolated because SwiftData's
/// `ModelContext` is also main-actor-isolated on iOS 17.
@MainActor
public protocol ChatStore: AnyObject {
    /// The thread the student had open last, for `ChatViewModel` to open again
    /// after the app was closed. It goes with the thread it names (`delete`,
    /// `deleteAll`) and never changes an `updatedAt`.
    var openConversationId: UUID? { get set }

    /// Most recently updated conversation across every mode. Used by
    /// `ChatViewModel` on first launch to land on whatever the user
    /// was last working on.
    func latestConversationId() -> UUID?

    /// Most recently updated conversation in `mode`, or nil if there
    /// isn't one yet. Used when the user switches modes — we resume
    /// their last conversation in that mode rather than starting a
    /// fresh one every time.
    func latestConversationId(in mode: ChatMode) -> UUID?

    /// The same, among the threads `matches` accepts by their recorded
    /// tutoring style and number of messages. Builds no titles or previews.
    func latestConversationId(in mode: ChatMode, where matches: (_ tutoring: String?, _ messageCount: Int) -> Bool) -> UUID?

    /// Create a new conversation in `mode` and return its id. Mode is
    /// fixed at creation time and never changes for the life of the
    /// conversation — a Debate chat is Debate forever.
    func createConversation(mode: ChatMode) -> UUID

    /// Create a curriculum lesson conversation, tagged `ChatStoreTag.curriculum`
    /// so it's excluded from `latestConversationId()` and `listConversations()`
    /// (the main chat never picks it up or lists it). Returns its id.
    func createCurriculumConversation() -> UUID

    /// Load the chronologically-ordered messages for a conversation.
    /// Returns an empty array if the conversation doesn't exist.
    func loadMessages(conversationId: UUID) -> [StoredMessage]

    /// Load the full conversation including its mode. Returns nil if
    /// the id is unknown. Used by "reopen archived chat" flows that
    /// need to know which mode to switch the app into.
    func loadConversation(conversationId: UUID) -> StoredConversation?

    /// Append a single message to a conversation. If the conversation
    /// id is unknown, the call is a no-op (defensive).
    func append(_ message: StoredMessage, to conversationId: UUID)

    /// Remove one message from a conversation. A no-op when either id is
    /// unknown. Used when a photo turn goes back to the composer because
    /// today's photo uploads are used up: it was never sent, so it must not
    /// come back after a relaunch as a turn still waiting for its reply.
    func removeMessage(id messageId: UUID, from conversationId: UUID)

    /// List every conversation as a UI-ready summary, sorted by
    /// `updatedAt` descending. Empty list means no history.
    func listConversations() -> [ConversationSummary]

    /// Delete a single conversation (cascades to its messages).
    /// No-op on unknown id. Used by swipe-to-delete in Chat History.
    func delete(conversationId: UUID)

    /// Remove every conversation and message. Used by "Start Over"
    /// in Settings so session reset also clears local history.
    func deleteAll()

    /// Replace an existing message's content and meta in place (Spec R2:
    /// the server's final answer text, a card arriving or changing). A
    /// no-op when either id is unknown, so a late card for a deleted thread
    /// writes nothing. Does not bump the conversation's `updatedAt`.
    func update(_ message: StoredMessage, in conversationId: UUID)

    /// Record a thread's tutoring style (`ConversationRecord.tutoring`).
    /// A no-op on an unknown id.
    func setTutoring(_ tutoring: String?, for conversationId: UUID)
}

public extension ChatStore {
    /// A store that doesn't remember it opens the latest thread.
    var openConversationId: UUID? {
        get { nil }
        set {}
    }
}
