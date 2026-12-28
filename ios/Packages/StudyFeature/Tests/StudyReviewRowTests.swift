#if os(macOS)
import SwiftUI
import Testing
@testable import StudyFeature

/// One row of a finished practice's list.
@Suite("Practice results row")
@MainActor
struct StudyReviewRowTests {

    private func height(_ question: String, _ size: DynamicTypeSize) -> CGFloat {
        let row = StudyReviewRow(number: 1, question: question, verdict: "Correct", icon: "checkmark")
            .environment(\.dynamicTypeSize, size)
            .frame(width: 320)
        return NSHostingController(rootView: row).sizeThatFits(in: CGSize(width: 320, height: 4_000)).height
    }

    @Test("A long question shows whole")
    func wholeQuestion() {
        let words = String(repeating: "How many grams of water form ", count: 8)
        #expect(height(words + words, .large) > height(words, .large) * 1.6)
    }

    @Test("At accessibility sizes the verdict goes under the question")
    func verdictUnder() {
        #expect(height("What is 2 + 2?", .accessibility3) > height("What is 2 + 2?", .large) + 8)
    }
}
#endif
