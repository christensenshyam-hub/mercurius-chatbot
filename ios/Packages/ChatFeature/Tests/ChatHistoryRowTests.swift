import Testing
import Foundation
@testable import ChatFeature
import NetworkingKit
import PersistenceKit

// Chat History rows (Spec R2 bug 2026-12-20): every thread was tagged "Ask"
// whatever its mode, and a brand-new chat read "in 0s".

private func summary(_ mode: ChatMode, tutoring: TutoringStyle? = nil, messages: Int = 2) -> ConversationSummary {
    ConversationSummary(id: UUID(), mode: mode.rawValue, title: "t", preview: "p", messageCount: messages,
                        createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
                        tutoring: tutoring?.rawValue)
}

@Suite("Chat History mode label")
struct ChatHistoryModeLabelTests {

    @Test("With coaching on, an ordinary thread is named by its recorded style")
    func recordedStyle() {
        #expect(ChatHistoryView.label(for: summary(.socratic, tutoring: .answerFirst), coach: true) == "Answer first")
        #expect(ChatHistoryView.label(for: summary(.socratic, tutoring: .guideFirst), coach: true) == "Guide me first")
    }

    @Test("A thread saved before Spec R2 (no style, has messages) guides first, as it opens")
    func legacyThread() {
        #expect(ChatHistoryView.label(for: summary(.socratic), coach: true) == "Guide me first")
        #expect(ChatHistoryView.label(for: summary(.socratic), coach: true, newChatTutoring: .answerFirst)
                == "Guide me first")
    }

    @Test("An empty thread with no style takes the new-chat default")
    func emptyThread() {
        #expect(ChatHistoryView.label(for: summary(.socratic, messages: 0), coach: true) == "Answer first")
        #expect(ChatHistoryView.label(for: summary(.socratic, messages: 0), coach: true,
                                      newChatTutoring: .guideFirst) == "Guide me first")
    }

    @Test("Debate and Discussion keep their names whatever the style field says")
    func otherModes() {
        #expect(ChatHistoryView.label(for: summary(.debate), coach: true) == "Debate")
        #expect(ChatHistoryView.label(for: summary(.discussion, tutoring: .answerFirst), coach: true) == "Discussion")
        #expect(ChatHistoryView.label(for: summary(.debate), coach: false) == "Debate")
    }

    @Test("With coaching off every ordinary thread guides first, as it teaches")
    func coachOff() {
        #expect(ChatHistoryView.label(for: summary(.socratic, tutoring: .answerFirst), coach: false) == "Guide me first")
        #expect(ChatHistoryView.label(for: summary(.socratic), coach: false) == "Guide me first")
    }

    @Test("A mode this build doesn't know shows its raw name")
    func unknownMode() {
        let future = ConversationSummary(id: UUID(), mode: "brainstorm", title: "t", preview: "", messageCount: 1,
                                         createdAt: Date(), updatedAt: Date())
        #expect(ChatHistoryView.label(for: future, coach: true) == "Brainstorm")
    }

    @Test("Labels match the title menu's")
    func matchesMenu() {
        let names = Set(ModeSelectorView.choices(coach: true).map(\.title))
        for style in TutoringStyle.allCases {
            #expect(names.contains(ChatHistoryView.label(for: summary(.socratic, tutoring: style), coach: true)))
        }
    }
}

@Suite("Chat History timestamp")
struct ChatHistoryTimestampTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("A just-created chat reads Just now, never a future time")
    func justNow() {
        #expect(ChatHistoryView.timestamp(for: now, relativeTo: now) == "Just now")
        #expect(ChatHistoryView.timestamp(for: now.addingTimeInterval(-59), relativeTo: now) == "Just now")
        // A save stamped a moment after the row's clock read.
        #expect(ChatHistoryView.timestamp(for: now.addingTimeInterval(0.5), relativeTo: now) == "Just now")
        #expect(ChatHistoryView.timestamp(for: now.addingTimeInterval(30), relativeTo: now) == "Just now")
    }

    @Test("Older chats read in the past tense")
    func past() {
        for interval: TimeInterval in [-60, -3600, -259_200] {
            let label = ChatHistoryView.timestamp(for: now.addingTimeInterval(interval), relativeTo: now)
            #expect(label != "Just now")
            #expect(!label.hasPrefix("in "), "\(label)")
        }
    }
}
