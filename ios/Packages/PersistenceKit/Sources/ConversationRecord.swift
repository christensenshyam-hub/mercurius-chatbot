import Foundation
import SwiftData
import NetworkingKit

/// Persisted conversation — a single chronological chat session,
/// scoped to one `ChatMode` for its entire lifetime.
///
/// Mode immutability is a product invariant: a Debate conversation
/// stays Debate forever. Switching modes opens a different
/// conversation; it never silently mutates the active one.
///
/// Relationship rule: deleting a conversation cascades to its
/// messages. Messages are sorted manually by `createdAt` at read
/// time because SwiftData's sort-on-relationship support is still
/// unreliable on iOS 17.
@Model
public final class ConversationRecord {
    /// Stable identifier. Using `UUID` rather than SwiftData's
    /// persistentIdentifier because it keeps DTOs / test fixtures
    /// decoupled from the persistence layer.
    @Attribute(.unique) public var id: UUID

    /// `ChatMode.rawValue` of the mode this conversation lives in.
    /// Stored as a raw string so unknown / future modes don't crash
    /// hydration — `ChatMode(rawValue:)` validates at the boundary.
    ///
    /// The default value is what SwiftData's lightweight migration
    /// stamps onto records that pre-date this column (i.e., users
    /// upgrading from a build before mode-scoped conversations).
    /// Socratic was the only experience pre-multi-session, so it's
    /// the correct default.
    public var mode: String = ChatMode.socratic.rawValue

    public var createdAt: Date
    public var updatedAt: Date

    @Relationship(deleteRule: .cascade, inverse: \MessageRecord.conversation)
    public var messages: [MessageRecord]

    // MARK: Cached history summary
    //
    // The chat history list (iOS History, the Mac sidebar) reads only these
    // columns, so listing chats never faults `messages`. `SwiftDataChatStore`
    // keeps them in step on every append / remove.
    //
    // Migration: all five are additive columns with defaults, so SwiftData's
    // lightweight migration adds them to stores written by older builds (as
    // it did for `mode`). Those records arrive with `summaryVersion == 0`,
    // which reads as "not cached yet": the store rebuilds the summary from
    // the messages once, the first time it lists them, and saves it.

    /// `SummaryText.cacheVersion` when the fields below were last
    /// built; any other value (0 for records from older builds) means
    /// rebuild from `messages`. Bumping the constant re-derives every
    /// summary, e.g. after a change to the title / preview rules.
    public var summaryVersion: Int = 0

    /// The first user message, already shaped by the title rules. nil
    /// until the thread has a user message (the list shows "New chat").
    public var summaryTitle: String? = nil

    /// The latest message, already shaped by the preview rules.
    public var summaryPreview: String = ""

    /// How many messages the thread holds.
    public var summaryMessageCount: Int = 0

    /// `createdAt` of the message `summaryPreview` came from, so an append
    /// that lands out of order is caught and rebuilt rather than trusted.
    public var summaryLastMessageAt: Date? = nil

    public init(
        id: UUID = UUID(),
        mode: ChatMode,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.mode = mode.rawValue
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.messages = []
        // No messages yet, so the empty summary is already right.
        self.summaryVersion = SummaryText.cacheVersion
    }

    /// Create a record with a raw `mode` string — used for non-`ChatMode`
    /// conversations like curriculum lessons (`ChatStoreTag.curriculum`).
    public init(
        id: UUID = UUID(),
        modeRaw: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.mode = modeRaw
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.messages = []
        // No messages yet, so the empty summary is already right.
        self.summaryVersion = SummaryText.cacheVersion
    }
}
