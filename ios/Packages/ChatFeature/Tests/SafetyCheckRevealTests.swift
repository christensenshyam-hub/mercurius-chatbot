import Testing
import SwiftUI
@testable import ChatFeature

// Basics safety lessons re-ask the same check after a wrong pick (same
// options, same order), so the graded card must not hand over the answer:
// VoiceOver and the pick announcement stay quiet about it there.
@Suite("Safety check: a wrong pick doesn't reveal the answer")
struct SafetyCheckRevealTests {

    private let quiz = QuizBlock(stem: "Which is safe?", options: ["Pay now", "Call the number on your card", "Click the link"],
                                 answerIndex: 1, isComplete: true)

    @Test("Revealing is the default everywhere else")
    func defaultReveals() {
        #expect(EnvironmentValues().quizRevealsAnswerOnWrongPick)
    }

    @Test("After a wrong pick the unpicked answer row says nothing")
    func answerRowSilent() {
        let spoken = CheckQuizCard.optionAccessibility(index: 1, option: "x", pick: 0, answerIndex: 1,
                                                       revealsAnswer: false)
        #expect(spoken.label == "Option B: x")
        #expect(spoken.value == nil)
    }

    @Test("Revealing still reads 'Correct answer' on that row")
    func answerRowRevealed() {
        #expect(CheckQuizCard.optionAccessibility(index: 1, option: "x", pick: 0, answerIndex: 1,
                                                  revealsAnswer: true).value == "Correct answer")
        #expect(CheckQuizCard.optionAccessibility(index: 1, option: "x", pick: 0,
                                                  answerIndex: 1).value == "Correct answer")
    }

    @Test("The wrong pick and a right pick still read their grade")
    func pickedRowsUnchanged() {
        #expect(CheckQuizCard.optionAccessibility(index: 0, option: "x", pick: 0, answerIndex: 1,
                                                  revealsAnswer: false).value == "Your answer, incorrect")
        #expect(CheckQuizCard.optionAccessibility(index: 1, option: "x", pick: 1, answerIndex: 1,
                                                  revealsAnswer: false).value == "Correct answer, your answer")
        #expect(CheckQuizCard.optionAccessibility(index: 2, option: "x", pick: 0, answerIndex: 1,
                                                  revealsAnswer: false).value == nil)
    }

    @Test("A wrong pick is announced without the answer")
    func wrongPickAnnouncement() {
        #expect(ChatAnnouncement.quizPick(index: 0, quiz: quiz, revealsAnswer: false) == "Not quite.")
        #expect(ChatAnnouncement.quizPick(index: 2, quiz: quiz, revealsAnswer: false) == "Not quite.")
        #expect(ChatAnnouncement.quizPick(index: 0, quiz: quiz)
                == "Not quite. The answer is B: Call the number on your card.")
    }

    @Test("A right pick is still 'Correct.'")
    func rightPickAnnouncement() {
        #expect(ChatAnnouncement.quizPick(index: 1, quiz: quiz, revealsAnswer: false) == "Correct.")
    }

    @Test("A keyless quiz is still 'Answer sent.'")
    func keylessAnnouncement() {
        let keyless = QuizBlock(stem: "?", options: ["a", "b"], answerIndex: nil, isComplete: true)
        #expect(ChatAnnouncement.quizPick(index: 0, quiz: keyless, revealsAnswer: false) == "Answer sent.")
    }
}
