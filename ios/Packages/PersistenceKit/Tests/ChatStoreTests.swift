import Testing
import Foundation
import NetworkingKit
@testable import PersistenceKit

@Suite("InMemoryChatStore")
@MainActor
struct InMemoryChatStoreTests {

    @Test("latestConversationId is nil before any conversation is created")
    func initiallyEmpty() {
        let store = InMemoryChatStore()
        #expect(store.latestConversationId() == nil)
    }

    @Test("createConversation returns a fresh id each time")
    func createReturnsUniqueIds() {
        let store = InMemoryChatStore()
        let a = store.createConversation(mode: .socratic)
        let b = store.createConversation(mode: .socratic)
        #expect(a != b)
    }

    @Test("latestConversationId reflects the most recently touched conversation")
    func latestFollowsActivity() async {
        let store = InMemoryChatStore()
        let a = store.createConversation(mode: .socratic)
        // Slight delay so updatedAt differs; touching `b` via append
        // bumps its updatedAt.
        try? await Task.sleep(for: .milliseconds(5))
        let b = store.createConversation(mode: .socratic)
        #expect(store.latestConversationId() == b)

        try? await Task.sleep(for: .milliseconds(5))
        store.append(
            StoredMessage(id: UUID(), role: "user", content: "hi", createdAt: Date()),
            to: a
        )
        #expect(store.latestConversationId() == a)
    }

    @Test("Messages are returned chronologically")
    func messagesOrdered() {
        let store = InMemoryChatStore()
        let id = store.createConversation(mode: .socratic)
        let t0 = Date()
        let m1 = StoredMessage(id: UUID(), role: "user", content: "first", createdAt: t0.addingTimeInterval(2))
        let m2 = StoredMessage(id: UUID(), role: "user", content: "second", createdAt: t0.addingTimeInterval(1))
        let m3 = StoredMessage(id: UUID(), role: "assistant", content: "third", createdAt: t0.addingTimeInterval(3))
        // Insert out of order.
        store.append(m1, to: id)
        store.append(m2, to: id)
        store.append(m3, to: id)

        let loaded = store.loadMessages(conversationId: id)
        #expect(loaded.map(\.content) == ["second", "first", "third"])
    }

    @Test("append to an unknown conversation is a no-op (not a crash)")
    func appendToUnknownIsNoOp() {
        let store = InMemoryChatStore()
        let phantom = UUID()
        store.append(
            StoredMessage(id: UUID(), role: "user", content: "orphan", createdAt: Date()),
            to: phantom
        )
        #expect(store.loadMessages(conversationId: phantom).isEmpty)
        #expect(store.latestConversationId() == nil)
    }

    @Test("deleteAll clears everything")
    func deleteAllClears() {
        let store = InMemoryChatStore()
        let id = store.createConversation(mode: .socratic)
        store.append(
            StoredMessage(id: UUID(), role: "user", content: "x", createdAt: Date()),
            to: id
        )
        store.deleteAll()
        #expect(store.latestConversationId() == nil)
        #expect(store.loadMessages(conversationId: id).isEmpty)
    }

    // MARK: - Multi-session: per-mode lookup

    @Test("latestConversationId(in:) is mode-scoped")
    func latestPerMode() async {
        let store = InMemoryChatStore()
        let socratic = store.createConversation(mode: .socratic)
        try? await Task.sleep(for: .milliseconds(2))
        let debate = store.createConversation(mode: .debate)
        try? await Task.sleep(for: .milliseconds(2))
        let discussion = store.createConversation(mode: .discussion)

        #expect(store.latestConversationId(in: .socratic) == socratic)
        #expect(store.latestConversationId(in: .debate) == debate)
        #expect(store.latestConversationId(in: .discussion) == discussion)

        // Touching the Socratic conversation must not move the Debate
        // pointer — modes don't share state.
        try? await Task.sleep(for: .milliseconds(2))
        store.append(
            StoredMessage(id: UUID(), role: "user", content: "hi", createdAt: Date()),
            to: socratic
        )
        #expect(store.latestConversationId(in: .socratic) == socratic)
        #expect(store.latestConversationId(in: .debate) == debate)
    }

    // MARK: - Multi-session: loadConversation + listConversations

    @Test("loadConversation surfaces the mode the conversation was created in")
    func loadCarriesMode() {
        let store = InMemoryChatStore()
        let id = store.createConversation(mode: .debate)
        let convo = store.loadConversation(conversationId: id)
        #expect(convo?.mode == ChatMode.debate.rawValue)
    }

    @Test("listConversations returns summaries sorted updatedAt-descending")
    func listSortedByRecency() async {
        let store = InMemoryChatStore()
        let a = store.createConversation(mode: .socratic)
        try? await Task.sleep(for: .milliseconds(5))
        let b = store.createConversation(mode: .debate)

        // Touch a — pushes it to the top.
        try? await Task.sleep(for: .milliseconds(5))
        store.append(
            StoredMessage(id: UUID(), role: "user", content: "ping", createdAt: Date()),
            to: a
        )

        let summaries = store.listConversations()
        #expect(summaries.map(\.id) == [a, b])
        #expect(summaries.first?.mode == ChatMode.socratic.rawValue)
        #expect(summaries.first?.title == "ping")
    }

    @Test("Summary title falls back to 'New chat' when no user messages exist")
    func summaryFallbackTitle() {
        let store = InMemoryChatStore()
        let id = store.createConversation(mode: .socratic)
        // Only an assistant message — title shouldn't pick it up.
        store.append(
            StoredMessage(id: UUID(), role: "assistant", content: "Hello there.", createdAt: Date()),
            to: id
        )
        #expect(store.listConversations().first?.title == "New chat")
    }

    @Test("A summary carries the thread's recorded tutoring style, nil when none")
    func summaryCarriesTutoring() {
        let store = InMemoryChatStore()
        let legacy = store.createConversation(mode: .socratic)
        let guided = store.createConversation(mode: .socratic)
        store.setTutoring("guide_first", for: guided)
        let byId = Dictionary(uniqueKeysWithValues: store.listConversations().map { ($0.id, $0) })
        #expect(byId[legacy]?.tutoring == nil)
        #expect(byId[guided]?.tutoring == "guide_first")
    }

    @Test("The summary preview is the latest reply as plain text")
    func summaryPreviewIsPlain() {
        let store = InMemoryChatStore()
        let id = store.createConversation(mode: .socratic)
        store.append(StoredMessage(id: UUID(), role: "assistant",
                                   content: "**Short answer first.** It's *mostly* water.\n\n[KEY]Ice floats.[/KEY]",
                                   createdAt: Date()), to: id)
        #expect(store.listConversations().first?.preview == "Short answer first. It's mostly water. Ice floats.")
    }

    @Test("delete(conversationId:) removes one conversation, leaves others")
    func deleteSingle() {
        let store = InMemoryChatStore()
        let a = store.createConversation(mode: .socratic)
        let b = store.createConversation(mode: .debate)

        store.delete(conversationId: a)

        #expect(store.loadConversation(conversationId: a) == nil)
        #expect(store.loadConversation(conversationId: b) != nil)
    }

    @Test("delete(conversationId:) is a no-op on unknown id")
    func deleteUnknownIsNoOp() {
        let store = InMemoryChatStore()
        let kept = store.createConversation(mode: .socratic)
        store.delete(conversationId: UUID())
        #expect(store.loadConversation(conversationId: kept) != nil)
    }

    @Test("removeMessage(id:from:) removes that one message; unknown ids are a no-op")
    func removeOneMessage() {
        let store = InMemoryChatStore()
        let id = store.createConversation(mode: .socratic)
        let kept = StoredMessage(id: UUID(), role: "assistant", content: "Earlier reply", createdAt: Date())
        let gone = StoredMessage(id: UUID(), role: "user", content: "Can you check question 3?", createdAt: Date())
        store.append(kept, to: id)
        store.append(gone, to: id)

        store.removeMessage(id: gone.id, from: id)
        #expect(store.loadMessages(conversationId: id).map(\.id) == [kept.id])

        store.removeMessage(id: UUID(), from: id)
        store.removeMessage(id: kept.id, from: UUID())
        #expect(store.loadMessages(conversationId: id).map(\.id) == [kept.id])
    }

    // MARK: - Curriculum lesson threads are hidden from main chat history

    @Test("Curriculum conversations are excluded from latestConversationId + listConversations, but stay loadable for resume")
    func curriculumThreadsHiddenFromHistory() async {
        let store = InMemoryChatStore()
        let main = store.createConversation(mode: .socratic)
        try? await Task.sleep(for: .milliseconds(5))
        // A lesson thread, created AFTER the main chat — so it's the newest.
        let lesson = store.createCurriculumConversation()
        store.append(
            StoredMessage(id: UUID(), role: "assistant", content: "Lesson 1…", createdAt: Date()),
            to: lesson
        )

        // Never resurfaces as the "current" main chat, even though it's newest.
        #expect(store.latestConversationId() == main)
        // Not part of chat history…
        #expect(!store.listConversations().map(\.id).contains(lesson))
        #expect(store.listConversations().map(\.id).contains(main))
        // …but the thread itself is still loadable (this is what resume uses).
        #expect(store.loadConversation(conversationId: lesson)?.messages.count == 1)
    }
}

/// Under `swift test` on GitHub-hosted macOS runners (Xcode 16.2 at
/// time of writing), SwiftData's `ModelContainer(for:...)` fatals with
/// "Unable to determine Bundle Name" — even for `isStoredInMemoryOnly`.
/// The same code path works fine locally and under `xcodebuild test`
/// on the simulator (where the test host app provides a real bundle).
/// We skip on CI only — these behaviors are still exercised by the
/// xcodebuild MercuriusTests run on every CI invocation.
private let isRunningUnderCI: Bool = ProcessInfo.processInfo.environment["CI"] == "true"

@Suite(
    "SwiftDataChatStore (in-memory container)",
    .disabled(if: isRunningUnderCI, "SwiftData ModelContainer fatals under swift test on CI (Xcode 16.2). Covered by the xcodebuild simulator run instead.")
)
@MainActor
struct SwiftDataChatStoreTests {

    @Test("Summaries carry the recorded tutoring style and a plain-text preview")
    func summaryTutoringAndPreview() throws {
        let store = try SwiftDataChatStore.inMemory()
        let id = store.createConversation(mode: .socratic)
        store.setTutoring("answer_first", for: id)
        store.append(StoredMessage(id: UUID(), role: "assistant", content: "## Why\n- **Density** drops",
                                   createdAt: Date()), to: id)
        let summary = try #require(store.listConversations().first)
        #expect(summary.tutoring == "answer_first")
        #expect(summary.preview == "Why Density drops")
    }

    @Test("Round-trips conversations and messages")
    func basicRoundTrip() throws {
        let store = try SwiftDataChatStore.inMemory()
        let id = store.createConversation(mode: .socratic)
        #expect(store.latestConversationId() == id)

        let msg = StoredMessage(
            id: UUID(),
            role: "user",
            content: "hello",
            createdAt: Date()
        )
        store.append(msg, to: id)

        let loaded = store.loadMessages(conversationId: id)
        #expect(loaded.count == 1)
        #expect(loaded.first?.content == "hello")
        #expect(loaded.first?.role == "user")
    }

    @Test("Mode is persisted on the conversation record")
    func modeRoundTrip() throws {
        let store = try SwiftDataChatStore.inMemory()
        let id = store.createConversation(mode: .debate)
        let convo = store.loadConversation(conversationId: id)
        #expect(convo?.mode == ChatMode.debate.rawValue)
    }

    @Test("listConversations returns every persisted conversation")
    func listRoundTrip() throws {
        let store = try SwiftDataChatStore.inMemory()
        _ = store.createConversation(mode: .socratic)
        _ = store.createConversation(mode: .discussion)
        let list = store.listConversations()
        #expect(list.count == 2)
        #expect(Set(list.map(\.mode)) == [
            ChatMode.socratic.rawValue,
            ChatMode.discussion.rawValue,
        ])
    }

    @Test("delete(conversationId:) removes the row from disk")
    func deleteRoundTrip() throws {
        let store = try SwiftDataChatStore.inMemory()
        let a = store.createConversation(mode: .socratic)
        let b = store.createConversation(mode: .debate)
        store.delete(conversationId: a)
        #expect(store.loadConversation(conversationId: a) == nil)
        #expect(store.loadConversation(conversationId: b) != nil)
    }

    @Test("removeMessage(id:from:) removes that one row and leaves the rest")
    func removeOneMessage() throws {
        let store = try SwiftDataChatStore.inMemory()
        let id = store.createConversation(mode: .socratic)
        let kept = StoredMessage(id: UUID(), role: "assistant", content: "Earlier reply", createdAt: Date())
        let gone = StoredMessage(id: UUID(), role: "user", content: "Can you check question 3?", createdAt: Date())
        store.append(kept, to: id)
        store.append(gone, to: id)

        store.removeMessage(id: gone.id, from: id)
        #expect(store.loadMessages(conversationId: id).map(\.id) == [kept.id])
        #expect(store.loadConversation(conversationId: id)?.messages.map(\.content) == ["Earlier reply"])
        #expect(store.listConversations().first?.messageCount == 1)

        store.removeMessage(id: UUID(), from: id)
        #expect(store.loadMessages(conversationId: id).count == 1)
        // The thread keeps taking new turns.
        store.append(StoredMessage(id: UUID(), role: "user", content: "Typed instead", createdAt: Date()), to: id)
        #expect(store.loadMessages(conversationId: id).map(\.content) == ["Earlier reply", "Typed instead"])
    }

    @Test("deleteAll removes conversations and messages")
    func deleteAll() throws {
        let store = try SwiftDataChatStore.inMemory()
        let id = store.createConversation(mode: .socratic)
        store.append(
            StoredMessage(id: UUID(), role: "user", content: "x", createdAt: Date()),
            to: id
        )
        store.deleteAll()
        #expect(store.latestConversationId() == nil)
    }

    @Test("Curriculum conversations are excluded from history queries but remain loadable")
    func curriculumThreadsHidden() throws {
        let store = try SwiftDataChatStore.inMemory()
        let main = store.createConversation(mode: .socratic)
        let lesson = store.createCurriculumConversation()
        #expect(store.latestConversationId() == main)
        #expect(store.listConversations().map(\.id) == [main])
        #expect(store.loadConversation(conversationId: lesson) != nil)
    }
}

// Retention audit finding 9: Home names the chat it offers to pick up.
@Suite("StoredConversation title and exchange")
struct StoredConversationSummaryTests {
    private func convo(_ turns: [(String, String)]) -> StoredConversation {
        let now = Date()
        return StoredConversation(
            id: UUID(), mode: "socratic",
            messages: turns.map { StoredMessage(id: UUID(), role: $0.0, content: $0.1, createdAt: now) },
            createdAt: now, updatedAt: now)
    }

    @Test("The title is the student's first message, by Chat History's rule")
    func title() {
        let long = String(repeating: "a", count: 80)
        #expect(convo([("assistant", "Hi!"), ("user", " Why is the sky blue?\nThanks ")]).title
                == "Why is the sky blue? Thanks")
        #expect(convo([("user", long)]).title == String(repeating: "a", count: 60) + "…")
        #expect(convo([("user", "   ")]).title == nil)
        #expect(convo([("assistant", "Hello")]).title == nil)
        #expect(convo([]).title == nil)
    }

    @Test("An exchange needs words from both the student and Merc")
    func exchange() {
        #expect(convo([("user", "Hi"), ("assistant", "Hello!")]).hasExchange)
        #expect(!convo([("user", "Hi")]).hasExchange)
        #expect(!convo([("user", "Hi"), ("assistant", "  ")]).hasExchange)
        #expect(!convo([("assistant", "Hello!")]).hasExchange)
    }
}

// Chat History previews (Spec R2 bug 2026-12-20): a reply's Markdown and
// markers showed raw ("**Short answer first.**").
@Suite("SummaryText preview")
struct SummaryPreviewTests {
    private func preview(_ text: String?) -> String { SummaryText.preview(from: text) }

    @Test("Inline emphasis, code ticks and links read as plain words")
    func inline() {
        #expect(preview("**Short answer first.**") == "Short answer first.")
        #expect(preview("It's *mostly* __water__, _not_ ice.") == "It's mostly water, not ice.")
        #expect(preview("Call `print(x)` then see [the docs](https://example.com).")
                == "Call print(x) then see the docs.")
        #expect(preview(#"A literal \*star\*"#) == "A literal *star*")
    }

    @Test("Headings, list and quote markers, fences and rules are dropped")
    func blocks() {
        let reply = """
        # Short answer
        > A quote
        - first point
        * second point
        1. numbered
        ---
        ```swift
        let x = 1
        ```
        """
        #expect(preview(reply) == "Short answer A quote first point second point numbered let x = 1")
    }

    @Test("Card and lesson markers never show, nor a quiz's answer key")
    func markers() {
        #expect(preview("[KEY]Tokens are pieces of words.[/KEY] [EX]cat → c-at[/EX]")
                == "Tokens are pieces of words. cat → c-at")
        #expect(preview("Try this.\n[Q]Which is a token?\nA) cat\nB) dog\nANS: A\n[/Q]")
                == "Try this. Which is a token? A) cat B) dog")
        #expect(preview("Well done! [LESSON_COMPLETE]") == "Well done!")
        #expect(preview("[CHECK]What do you think?[/CHECK]") == "What do you think?")
        #expect(preview("[BASICS: Unit 1, Lesson 2] Let's begin.") == "Let's begin.")
        #expect(preview("Yes. [SOURCE: NOAA — noaa.gov]") == "Yes.")
        #expect(preview("Yes. [SOURCE: NOAA — noaa.gov](https://noaa.gov)") == "Yes.")
    }

    @Test("Only real markers go: all-caps link text and bracketed words stay")
    func capsBrackets() {
        #expect(preview("See [NASA](https://nasa.gov) today") == "See NASA today")
        #expect(preview("Pick [A] or [B]") == "Pick [A] or [B]")
        #expect(preview("The [FAQ] says [TODO: later]") == "The [FAQ] says [TODO: later]")
    }

    @Test("An interrupted reply's unclosed bold leaves no stray asterisks")
    func unclosed() {
        #expect(preview("**Short answer first.** Then **the reas") == "Short answer first. Then the reas")
        #expect(preview("Then __the reas") == "Then the reas")
    }

    @Test("Double asterisks and underscores in code or mid-word are not stripped")
    func strongDelimitersKept() {
        #expect(preview("`__init__` is special") == "__init__ is special")
        #expect(preview("Use `a**b` for powers") == "Use a**b for powers")
        #expect(preview("In Python x**2 squares x") == "In Python x**2 squares x")
    }

    // Was "234 = 24": the notation contract turns the stars into × before
    // Markdown can take them for emphasis, here and in the chat bubble.
    @Test("Multiplication stars become ×, as the chat bubble draws them")
    func multiplicationStars() {
        #expect(preview("2*3*4 = 24") == "2 × 3 × 4 = 24")
        #expect(preview("2 * 3 * 4 = 24") == "2 × 3 × 4 = 24")
    }

    @Test("Ordinary text is unchanged; a photo turn keeps its words")
    func plain() {
        #expect(preview("Why is the sky blue?") == "Why is the sky blue?")
        #expect(preview("[Shared an image]") == "[Shared an image]")
        #expect(preview("About -5 degrees, pages 3-5") == "About -5 degrees, pages 3-5")
    }

    @Test("Empty, whitespace and marker-only content preview as nothing")
    func empty() {
        #expect(preview(nil) == "")
        #expect(preview("  \n ") == "")
        #expect(preview("[LESSON_COMPLETE]") == "")
    }

    @Test("A long reply is cut after stripping, at the preview limit")
    func truncation() {
        let words = String(repeating: "word ", count: 40).trimmingCharacters(in: .whitespaces)
        let out = preview("**" + words + "**")
        #expect(!out.contains("*"))
        #expect(out.hasSuffix("…"))
        #expect(out.count == SummaryText.previewMaxLength + 1)
    }

    @Test("Only the head of a long reply is cleaned, bold cut mid-way included")
    func longSourceIsCut() {
        let words = String(repeating: "word ", count: 400)
        let out = preview("**" + words + "**")
        #expect(!out.contains("*"))
        #expect(out.count == SummaryText.previewMaxLength + 1)
        // A cut that drops text still says so, even when what's left is short.
        let gap = "Intro" + String(repeating: "\n", count: SummaryText.previewSourceLimit) + "Tail"
        #expect(preview(gap) == "Intro…")
    }

    @Test("A row reads little of a long reply, and more only when its start is mostly marks")
    func readsLittle() {
        // Fills the line from the first 300 characters: what comes later can't matter.
        let words = String(repeating: "word ", count: 80)
        #expect(preview(words + "$$") == preview(words + "\\("))
        // 400 characters of rules and blank lines, then the words.
        let late = String(repeating: "---\n\n", count: 80) + words
        #expect(preview(late).hasPrefix("word word"))
        #expect(preview(late).count == SummaryText.previewMaxLength + 1)
        let title = SummaryText.title(from: "What is x^2 " + words)
        #expect(title.hasPrefix("What is x² word"))
        #expect(title.count <= SummaryText.titleMaxLength + 1)
    }
}
