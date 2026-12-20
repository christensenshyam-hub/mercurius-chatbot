import SwiftUI
import DesignSystem

/// Pushed from Settings → About. Explains the three pedagogical principles
/// the tutor is built around so a student (or parent, or teacher) knows
/// what to expect.
///
/// Kept deliberately short — anyone who wants more detail will find it in
/// the full pedagogical-philosophy section of the README. It has no
/// `NavigationStack` or Done button of its own: the host's stack provides
/// the title bar and the back button.
public struct HowMercuriusTeachesView: View {
    /// Spec R2 coaching is on: ordinary chats answer first. Off (the
    /// default, and a rollback) describes the question-first tutoring
    /// every chat then gets.
    let answersFirst: Bool

    public init(answersFirst: Bool = false) {
        self.answersFirst = answersFirst
    }

    /// The first principle's copy, for either way of teaching.
    static func firstPrinciple(answersFirst: Bool) -> (title: String, body: String) {
        if answersFirst {
            return ("Get the answer, then understand why",
                    "Ask a question or snap a photo and Mercurius gives you the answer with a short reason, then asks one quick question about how it works. Answer it, skip it or ask something else. Want to work it out yourself first? Tap Guide me first before you ask.")
        }
        return ("Critical thinking over answers",
                "Mercurius uses the Socratic method by default — it asks questions back before answering. The goal is for you to learn about AI, not just from it.")
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BrandSpacing.xl) {
                header

                principle(
                    number: "01",
                    title: Self.firstPrinciple(answersFirst: answersFirst).title,
                    body: Self.firstPrinciple(answersFirst: answersFirst).body
                )
                principle(
                    number: "02",
                    title: "Honest about its limits",
                    body: "When Mercurius isn't sure, it says so — and asks you to check the claim against a real source."
                )
                principle(
                    number: "03",
                    title: "Not a homework machine",
                    body: "Ask Mercurius to write your essay and it will redirect you to the thinking behind the task. The tutor's job is to identify what's hard and work on that with you."
                )

                note
            }
            .padding(.horizontal, BrandSpacing.xl)
            .padding(.vertical, BrandSpacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(BrandColor.background)
        .scrollBounceBehavior(.basedOnSize)
#if os(iOS)
        .navigationTitle("How Mercurius teaches")
        .navigationBarTitleDisplayMode(.inline)
#endif
        // The Mac shows this page in its Help window, whose title is the
        // window's own (`MacHelpView`); an inner title would override it.
    }

    // MARK: - Pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Text("A tutor, not a shortcut")
                .font(BrandFont.title)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)

            Text("Three principles shape every response you'll see.")
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func principle(number: String, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: BrandSpacing.lg) {
            Text(number)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.accentText)
                .frame(width: 32, alignment: .leading)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                Text(title)
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)

                Text(body)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title). \(body)")
    }

    private var note: some View {
        Text("Learn AI effectively, ethically, and intelligently.")
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .padding(.top, BrandSpacing.lg)
    }
}

#Preview("Light") {
    NavigationStack { HowMercuriusTeachesView() }
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    NavigationStack { HowMercuriusTeachesView() }
        .preferredColorScheme(.dark)
}
