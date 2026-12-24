import Foundation
import SwiftData

/// Persisted chat message. `role` is stored as a raw string ("user"
/// or "assistant") to match the server contract and stay forward-
/// compatible if we ever add more roles.
@Model
public final class MessageRecord {
    @Attribute(.unique) public var id: UUID
    public var role: String
    public var content: String
    public var createdAt: Date

    /// Spec R2: versioned JSON about the message that isn't its text (the
    /// server's message id, an answer's "Merc asks" card, a card reply's
    /// binding). Optional and additive: records from before it read as nil
    /// (SwiftData lightweight migration; `SwiftDataUpgradeTests`).
    public var meta: Data?

    public var conversation: ConversationRecord?

    public init(
        id: UUID = UUID(),
        role: String,
        content: String,
        createdAt: Date = Date(),
        meta: Data? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.meta = meta
    }
}
