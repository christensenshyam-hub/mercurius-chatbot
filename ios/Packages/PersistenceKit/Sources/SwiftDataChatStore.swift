import DesignSystem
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
    /// Not a column: which thread was open is about the app, and an old store
    /// needs no migration for it.
    private let defaults: UserDefaults?
    static let openConversationKey = "chat.openConversationId"

    public var openConversationId: UUID? {
        get { defaults?.string(forKey: Self.openConversationKey).flatMap(UUID.init(uuidString:)) }
        set { defaults?.set(newValue?.uuidString, forKey: Self.openConversationKey) }
    }

    /// Construct a store backed by disk.
    public init() throws {
        let schema = Schema([ConversationRecord.self, MessageRecord.self])
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false
        )
        defaults = .standard
        self.container = try ModelContainer(for: schema, configurations: [config])
    }

    /// Construct a store backed by the file at `url` (tests: the on-disk
    /// upgrade check in `SwiftDataUpgradeTests`).
    public init(url: URL, defaults: UserDefaults? = nil) throws {
        self.defaults = defaults
        let schema = Schema([ConversationRecord.self, MessageRecord.self])
        let config = ModelConfiguration(schema: schema, url: url)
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
        defaults = nil
        self.container = try ModelContainer(for: schema, configurations: [config])
    }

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

    public func latestConversationId(in mode: ChatMode, where matches: (String?, Int) -> Bool) -> UUID? {
        let raw = mode.rawValue
        let descriptor = FetchDescriptor<ConversationRecord>(
            predicate: #Predicate { $0.mode == raw },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let records = (try? context.fetch(descriptor)) ?? []
        return records.first { matches($0.tutoring, $0.messages.count) }?.id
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
                    createdAt: record.createdAt,
                    meta: record.meta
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
                    createdAt: record.createdAt,
                    meta: record.meta
                )
            }
        return StoredConversation(
            id: convo.id,
            mode: convo.mode,
            messages: messages,
            createdAt: convo.createdAt,
            updatedAt: convo.updatedAt,
            tutoring: convo.tutoring
        )
    }

    public func append(_ message: StoredMessage, to conversationId: UUID) {
        guard let convo = fetchConversation(id: conversationId) else { return }
        let record = MessageRecord(
            id: message.id,
            role: message.role,
            content: message.content,
            createdAt: message.createdAt,
            meta: message.meta
        )
        record.conversation = convo
        convo.messages.append(record)
        convo.updatedAt = Date()
        try? context.save()
    }

    public func removeMessage(id messageId: UUID, from conversationId: UUID) {
        guard let convo = fetchConversation(id: conversationId),
              let record = convo.messages.first(where: { $0.id == messageId }) else { return }
        // Out of the relationship first, so the conversation never hands
        // back a deleted record.
        convo.messages.removeAll { $0.id == messageId }
        context.delete(record)
        try? context.save()
    }

    public func update(_ message: StoredMessage, in conversationId: UUID) {
        guard let convo = fetchConversation(id: conversationId),
              let record = convo.messages.first(where: { $0.id == message.id }) else { return }
        record.content = message.content
        record.meta = message.meta
        try? context.save()
    }

    public func setTutoring(_ tutoring: String?, for conversationId: UUID) {
        guard let convo = fetchConversation(id: conversationId) else { return }
        convo.tutoring = tutoring
        try? context.save()
    }

    public func listConversations() -> [ConversationSummary] {
        let descriptor = FetchDescriptor<ConversationRecord>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let records = (try? context.fetch(descriptor)) ?? []
        // Curriculum lesson threads are not part of chat history.
        return records
            .filter { $0.mode != ChatStoreTag.curriculum }
            .map(Self.summary(from:))
    }

    public func delete(conversationId: UUID) {
        if openConversationId == conversationId { openConversationId = nil }
        guard let convo = fetchConversation(id: conversationId) else { return }
        context.delete(convo)
        try? context.save()
    }

    public func deleteAll() {
        openConversationId = nil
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

    /// Builds a `ConversationSummary` from a `ConversationRecord`.
    /// Static so both store implementations can share the same
    /// title / preview derivation rules — drift between them would
    /// surface as inconsistent rendering across the in-memory and
    /// disk-backed paths.
    static func summary(from record: ConversationRecord) -> ConversationSummary {
        let sortedMessages = record.messages.sorted { $0.createdAt < $1.createdAt }
        let firstUser = sortedMessages.first { $0.role == "user" }
        let last = sortedMessages.last
        return ConversationSummary(
            id: record.id,
            mode: record.mode,
            title: SummaryText.title(from: firstUser?.content),
            preview: SummaryText.preview(from: last?.content),
            messageCount: sortedMessages.count,
            createdAt: record.createdAt,
            updatedAt: record.updatedAt,
            tutoring: record.tutoring
        )
    }
}

/// Shared text-shaping rules so both in-memory and disk-backed stores
/// produce identical summaries.
enum SummaryText {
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
        return truncate(head(of: content, filling: titleMaxLength, clean: NotationText.display).text, to: titleMaxLength)
    }

    /// How much of a message a title or preview cleans. `quickSourceLimit`
    /// fills the line for nearly every reply; one whose start is mostly marks
    /// or LaTeX is read up to `previewSourceLimit`. Cleaning is the cost of
    /// opening History and of the Mac sidebar: every chat's row is built on
    /// each `listConversations()`.
    static let quickSourceLimit = 300
    static let previewSourceLimit = 1_000

    /// The start of `content`, cleaned: enough of it to fill `length`
    /// characters, and some more, because the cut can split a mark or a
    /// formula at the end.
    private static func head(of content: String, filling length: Int,
                             clean: (String) -> String) -> (text: String, isCut: Bool) {
        for limit in [quickSourceLimit, previewSourceLimit] {
            let cut = content.index(content.startIndex, offsetBy: limit, limitedBy: content.endIndex) ?? content.endIndex
            let text = clean(String(content[..<cut]))
            let isCut = cut < content.endIndex
            if !isCut || limit == previewSourceLimit || text.count >= length + 80 { return (text, isCut) }
        }
        return ("", false)
    }

    /// The latest message as one line of plain text: a reply's Markdown and
    /// card markers are written for the chat bubble, not for a one-line
    /// snippet ("**Short answer first.**" must read "Short answer first.").
    static func preview(from content: String?) -> String {
        guard let content else { return "" }
        // Notation first: Markdown would take the stars of "2*3*4" for emphasis.
        let (plain, isCut) = head(of: content, filling: previewMaxLength) { plainText(NotationText.display($0)) }
        guard !plain.isEmpty else { return "" }
        let line = truncate(plain, to: previewMaxLength)
        // The cut dropped text even if what survived fits the line.
        return isCut && !line.hasSuffix("…") ? line + "…" : line
    }

    /// `text` without Markdown or the reply's control markers: blocks_v1
    /// tags (`[KEY]`, `[/Q]` …) and their `ANS:` key line, lesson tags
    /// (`[LESSON_COMPLETE]`, `[CURRICULUM: …]`), code fences, headings,
    /// list and quote markers, then inline emphasis (an unclosed `**` too),
    /// code ticks and links. Whitespace runs (line breaks included) become
    /// single spaces. Emphasis reads as the chat bubble's Markdown renderer
    /// reads it.
    static func plainText(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).compactMap { raw -> String? in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("ANS:") || line.hasPrefix("```") || line.hasPrefix("~~~") { return nil }
            // A thematic break ("---", "***", "___").
            if line.count >= 3, Set(line.filter { $0 != " " }).count == 1, "-*_".contains(line.first!) { return nil }
            return line
                .replacingOccurrences(of: #"^(#{1,6}\s+|>\s*|[-*+]\s+|\d+[.)]\s+)+"#, with: "",
                                      options: .regularExpression)
        }
        let unmarked = droppingUnclosedStrong(
            lines.joined(separator: "\n")
                .replacingOccurrences(of: markerPattern, with: "", options: .regularExpression)
        )
        let inline = (try? AttributedString(markdown: unmarked,
                                            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            .map { String($0.characters) } ?? unmarked
        return inline
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Only the markers a reply really carries, so an all-caps word in
    /// brackets ("[NASA](https://nasa.gov)", "pick [A] or [B]") stays text:
    /// blocks_v1 card tags, the lesson outcome tokens, and the tagged
    /// `[CURRICULUM: …]` / `[BASICS: …]` / `[SOURCE: …]` forms (a source the
    /// model wrote as a link takes its URL with it).
    static let markerPattern: String = {
        let cards = #"\[/?(?:CHECK|KEY|EX|Q)\]"#
        let lesson = LessonMarker.allTokens.map(NSRegularExpression.escapedPattern(for:))
        let tagged = #"\[(?:CURRICULUM|BASICS|SOURCE):[^\]\n]*\](?:\([^)\s]*\))?"#
        return ([cards] + lesson + [tagged]).joined(separator: "|")
    }()

    private static let strongDelimiterOrCode = try! NSRegularExpression(pattern: #"`[^`\n]*`|\*\*|__"#)

    /// Drops the last `**` (or `__`) when it has no partner: a reply cut off
    /// mid-stream ("Then **the reas"), or a preview source cut mid-bold. The
    /// parser leaves such a delimiter as literal text. Only an opener goes
    /// (at the start or after a non-alphanumeric), so `x**2` keeps its power
    /// sign, and delimiters inside code spans neither count nor change
    /// ("`__init__`").
    static func droppingUnclosedStrong(_ text: String) -> String {
        let ns = text as NSString
        let hits = strongDelimiterOrCode.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var drop: [NSRange] = []
        for delimiter in ["**", "__"] {
            let ranges = hits.map(\.range).filter { ns.substring(with: $0) == delimiter }
            guard ranges.count % 2 == 1, let last = ranges.last else { continue }
            if last.location > 0 {
                let before = ns.substring(with: NSRange(location: last.location - 1, length: 1))
                if before.unicodeScalars.allSatisfy(CharacterSet.alphanumerics.contains) { continue }
            }
            drop.append(last)
        }
        let out = NSMutableString(string: ns)
        for range in drop.sorted(by: { $0.location > $1.location }) { out.deleteCharacters(in: range) }
        return out as String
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
