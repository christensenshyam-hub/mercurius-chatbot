import Testing
import Foundation
import SwiftUI
import NetworkingKit
import PersistenceKit
@testable import ChatFeature

// AUD-23: what VoiceOver hears in a lesson — announcements when a reply lands
// or fails and when a [Q] pick is graded, labels for the [Q] options, and
// which bubbles it walks block by block.
@Suite("VoiceOver in lessons")
struct VoiceOverTests {

    private func reply(_ text: String, status: ChatMessage.Status = .idle) -> ChatMessage {
        ChatMessage(role: .assistant, content: text, status: status)
    }

    private let quiz = QuizBlock(stem: "Which makes a noun?", options: ["-ly", "-ness", "-ize"],
                                 answerIndex: 1, isComplete: true)

    // MARK: Announcements

    @Test("A settled reply is announced, with its question when it asks one")
    func replyLanded() {
        #expect(ChatAnnouncement.afterPhaseChange(from: .streaming, to: .idle,
                                                  latest: reply("Tokens are pieces of words."))
                == "Merc replied.")
        // In a debate Mars is beside it, from the wait to the end.
        #expect(ChatAnnouncement.afterPhaseChange(from: .streaming, to: .idle, latest: reply("Prove it."), speaker: .mars)
                == "Mars replied.")
        #expect(AskScrollPolicy.News.replied.label(by: .mars) == "Mars replied")
        #expect(AskScrollPolicy.News.replied.label(by: .merc) == "Merc replied")
        #expect(AskScrollPolicy.News.replied.hint(by: .mars) == "Shows Mars's reply")
        #expect(AskScrollPolicy.News.asked.hint() == "Shows Merc's question")
        #expect(ChatAnnouncement.afterPhaseChange(
                    from: .streaming, to: .idle,
                    latest: reply("Tokens are pieces.\n\n[CHECK]What is a token?[/CHECK]"))
                == "Merc replied. Question: What is a token?")
        #expect(ChatAnnouncement.afterPhaseChange(
                    from: .sending, to: .idle,
                    latest: reply("Try this.\n[Q]\nWhich makes a noun?\nA) -ly\nB) -ness\nANS: B\n[/Q]"))
                == "Merc replied. Question: Which makes a noun?")
    }

    @Test("A tapped card answer that may bring a second question says so")
    func secondQuestionComing() {
        #expect(ChatAnnouncement.afterPhaseChange(from: .streaming, to: .idle, latest: reply("Not quite."), mayAskAgain: true)
                == "Merc replied. Merc is writing a question…")
    }

    @Test("A failed reply is announced with its reason")
    func replyFailed() {
        #expect(ChatAnnouncement.afterPhaseChange(
                    from: .streaming, to: .failed(reason: "The connection dropped.", isRetryable: true),
                    latest: reply("Partial", status: .failed(reason: "The connection dropped.")))
                == "Merc's reply didn't arrive. The connection dropped.")
        #expect(ChatAnnouncement.afterPhaseChange(
                    from: .sending, to: .failed(reason: "Daily limit reached.", isRetryable: false),
                    latest: nil)
                == "Merc's reply didn't arrive. Daily limit reached.")
    }

    @Test("Nothing is announced at the start of a request, or with no reply to speak of")
    func silentChanges() {
        #expect(ChatAnnouncement.afterPhaseChange(from: .idle, to: .sending, latest: nil) == nil)
        #expect(ChatAnnouncement.afterPhaseChange(from: .sending, to: .streaming, latest: reply("T")) == nil)
        #expect(ChatAnnouncement.afterPhaseChange(from: .idle, to: .idle, latest: reply("Old")) == nil)
        #expect(ChatAnnouncement.afterPhaseChange(
                    from: .failed(reason: "x", isRetryable: true), to: .idle, latest: reply("Old")) == nil)
        #expect(ChatAnnouncement.afterPhaseChange(
                    from: .streaming, to: .idle,
                    latest: ChatMessage(role: .user, content: "Hi")) == nil)
        #expect(ChatAnnouncement.afterPhaseChange(from: .streaming, to: .idle, latest: reply("  ")) == nil)
    }

    @Test("A graded [Q] pick says right, or what the answer was")
    func quizPick() {
        #expect(ChatAnnouncement.quizPick(index: 1, quiz: quiz) == "Correct.")
        #expect(ChatAnnouncement.quizPick(index: 0, quiz: quiz) == "Not quite. The answer is B: -ness.")
        let keyless = QuizBlock(stem: "?", options: ["a", "b"], answerIndex: nil, isComplete: true)
        #expect(ChatAnnouncement.quizPick(index: 0, quiz: keyless) == "Answer sent.")
    }

    // MARK: [Q] option labels

    @Test("Options read 'Option B: …', and after grading say which was right and what the pick was")
    func optionLabels() {
        let open = CheckQuizCard.optionAccessibility(index: 1, option: "-ness", pick: nil, answerIndex: 1)
        #expect(open.label == "Option B: -ness")
        #expect(open.value == nil)

        let rightPick = CheckQuizCard.optionAccessibility(index: 1, option: "-ness", pick: 1, answerIndex: 1)
        #expect(rightPick.value == "Correct answer, your answer")

        let missed = CheckQuizCard.optionAccessibility(index: 1, option: "-ness", pick: 0, answerIndex: 1)
        #expect(missed.value == "Correct answer")
        let wrongPick = CheckQuizCard.optionAccessibility(index: 0, option: "-ly", pick: 0, answerIndex: 1)
        #expect(wrongPick.value == "Your answer, incorrect")
        let other = CheckQuizCard.optionAccessibility(index: 2, option: "-ize", pick: 0, answerIndex: 1)
        #expect(other.value == nil)
    }

    // MARK: Bubble granularity

    @Test("Settled lesson replies are walked block by block; everything else is one element")
    func readsAsBlocks() {
        #expect(MessageBubbleView.readsAsBlocks(reply("Prose"), lessonStyle: true))
        #expect(MessageBubbleView.readsAsBlocks(reply("Cut", status: .interrupted), lessonStyle: true))
        #expect(MessageBubbleView.readsAsBlocks(reply("Partial", status: .failed(reason: "x")), lessonStyle: true))
        // Still streaming: one "Mercurius is replying" element, not a moving tree.
        #expect(!MessageBubbleView.readsAsBlocks(reply("Part", status: .streaming), lessonStyle: true))
        // Failed before any text: just the failure line.
        #expect(!MessageBubbleView.readsAsBlocks(reply("", status: .failed(reason: "x")), lessonStyle: true))
        // Free chat and the student's turns are unchanged.
        #expect(!MessageBubbleView.readsAsBlocks(reply("Prose"), lessonStyle: false))
        #expect(!MessageBubbleView.readsAsBlocks(ChatMessage(role: .user, content: "B"), lessonStyle: true))
    }
}

// A reply with a formula gets a label of its own; it must not bring back the
// Markdown marks the screen leaves out.
@Suite("VoiceOver: a block with a formula reads as it is drawn")
struct SpokenBlockTests {

    @Test("Headings, lists, quotes, rules, code and tables lose their marks", arguments: [
        ("## Water is H2O", "Water is H 2 O"),
        ("Two gases:\n\n- **H2O** as steam\n- CO2", "Two gases:\nH 2 O as steam\nC O 2"),
        ("1. Take x^2\n2. Add 5", "1. Take x squared\n2. Add 5"),
        ("> So x^2 = 9", "So x squared = 9"),
        ("x^2\n\n---\n\nDone", "x squared\nDone"),
        ("| Gas | Formula |\n|---|:---:|\n| Water | H2O |", "Gas, Formula\nWater, H 2 O"),
        ("H2O:\n```\n# a*b*c\n```", "H 2 O:\n# a*b*c"),
        ("If a | b then x^2", "If a | b then x squared"),
    ])
    func marks(block: String, words: String) {
        #expect(InlineMarkdown.blockLabel(block, isFinished: true) == words)
    }

    @Test("Text without a formula keeps its own reading, and so does one still coming")
    func noLabel() {
        #expect(InlineMarkdown.blockLabel("## Plain\n\n- one\n- [two](https://a.example)", isFinished: true) == nil)
        #expect(InlineMarkdown.blockLabel("Water is H2O", isFinished: false) == nil)
    }
}

@Suite("Chat rows and chips at the largest text sizes")
@MainActor
struct LargeTextRowTests {

    @Test("No label in chat is clipped to a capsule, and More has a large content viewer")
    func sources() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let history = try String(contentsOf: folder.appendingPathComponent("ChatHistoryView.swift"), encoding: .utf8)
        #expect(!history.contains("clipShape("))
        let chat = try String(contentsOf: folder.appendingPathComponent("ChatView.swift"), encoding: .utf8)
        let chip = try #require(chat.range(of: "private func followUpChip("))
        #expect(!chat[chip.lowerBound...].prefix(1_600).contains("clipShape("))
        let more = try #require(chat.range(of: #".accessibilityLabel("More")"#))
        #expect(chat[more.upperBound...].prefix(120).contains("accessibilityShowsLargeContentViewer"))
    }

    #if os(macOS)
    @Test("A History row puts the time under the mode when they don't fit side by side")
    func historyRow() {
        func height(_ width: CGFloat) -> CGFloat {
            let chat = ConversationSummary(id: UUID(), mode: "socratic", title: "T", preview: "P", messageCount: 2,
                                           createdAt: .now, updatedAt: .now.addingTimeInterval(-7_200))
            let host = NSHostingController(rootView: ChatHistoryRow(conversation: chat, modeLabel: "Guide me first")
                .frame(width: width))
            return host.sizeThatFits(in: CGSize(width: width, height: 2_000)).height
        }
        #expect(height(130) > height(400) + 8)
    }
    #endif
}
