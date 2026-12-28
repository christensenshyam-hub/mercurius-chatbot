#if DEBUG
import SwiftUI
import DesignSystem

/// Study's review rows with the given questions (`-NotationGallery YES`).
public struct StudyNotationGallery: View {
    let questions: [String]

    public init(questions: [String]) { self.questions = questions }

    public var body: some View {
        VStack(spacing: BrandSpacing.sm) {
            ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                StudyReviewRow(number: index + 1, question: question, verdict: "Correct", icon: "checkmark.circle")
            }
        }
    }
}
#endif
