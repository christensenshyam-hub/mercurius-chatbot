#if DEBUG
import SwiftUI
import DesignSystem
import NetworkingKit
import PersistenceKit

/// `-NotationGallery YES`: the notation contract's shared strings, as a
/// model might write them, on each real surface. `-NotationSurface
/// chat|card|practice|study|history` opens one (chat by default), and
/// `-NotationFit YES` scales it down until all of it is on one screen.
public struct NotationGallery<Study: View>: View {
    public enum Surface: String, CaseIterable, Sendable { case chat, card, practice, study, history }

    @State private var surface: Surface
    @State private var contentHeight: CGFloat = 0
    private let fits = ProcessInfo.processInfo.arguments.contains("-NotationFit")
    private let study: ([String]) -> Study

    /// `study` draws Study's own row (ChatFeature doesn't know Study).
    public init(@ViewBuilder study: @escaping ([String]) -> Study) {
        let asked = UserDefaults.standard.string(forKey: "NotationSurface") ?? ""
        _surface = State(initialValue: Surface(rawValue: asked) ?? .chat)
        self.study = study
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Surface", selection: $surface) {
                ForEach(Surface.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(BrandSpacing.sm)
            if fits {
                GeometryReader { screen in
                    content
                        .padding(.horizontal, BrandSpacing.md)
                        .frame(width: screen.size.width)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                        .scaleEffect(min(1, screen.size.height / max(contentHeight, 1)), anchor: .top)
                }
            } else {
                ScrollView {
                    content.padding(.horizontal, BrandSpacing.md)
                }
            }
        }
        .background(BrandColor.background.ignoresSafeArea())
    }

    @ViewBuilder private var content: some View {
        let strings = NotationGalleryStrings.raw
        switch surface {
        case .chat:
            MessageBubbleView(message: ChatMessage(role: .assistant, content: strings.joined(separator: "\n\n")))
        case .card:
            VStack(spacing: BrandSpacing.md) {
                // Three strings fill a card's question and its choices.
                ForEach(Array(stride(from: 0, to: strings.count, by: 3)), id: \.self) { start in
                    let group = Array(strings[start..<min(start + 3, strings.count)])
                    card(prompt: group[0], choices: Array(group.dropFirst()))
                }
            }
        case .practice:
            VStack(spacing: BrandSpacing.lg) {
                practice(strings[2], choices: [strings[3], strings[6], strings[7]], explanation: strings[12])
                practice(strings[8], choices: [strings[9], strings[10], strings[11]],
                         explanation: [strings[0], strings[1], strings[4], strings[5]].joined(separator: "\n\n"))
            }
        case .study:
            study(strings)
        case .history:
            VStack(spacing: 0) {
                ForEach(Array(strings.enumerated()), id: \.offset) { index, text in
                    ChatHistoryRow(conversation: row(text, after: strings[(index + 1) % strings.count]),
                                   modeLabel: TutoringStyle.answerFirst.displayName)
                    Divider()
                }
            }
        }
    }

    private func card(prompt: String, choices: [String]) -> some View {
        let listed = choices.enumerated().map { CoachChoice(id: "c\($0.offset)", label: $0.element) }
        let payload = CoachCardPayload(cardId: "gallery", turn: 1, kind: listed.isEmpty ? .shortText : .singleChoice,
                                       prompt: prompt, choices: listed)
        return MercAsksCard(messageId: UUID(), card: CoachCardState(status: .open, card: payload, token: "gallery"),
                            presentation: MercAsksPresentation(style: .full(interactive: true)),
                            actions: .readOnlyActions)
    }

    private func practice(_ question: String, choices: [String], explanation: String) -> some View {
        let item = PracticeItem(itemToken: "gallery", itemId: question, origin: "practice", responseType: .singleChoice,
                                question: question,
                                choices: choices.enumerated().map { CoachChoice(id: "c\($0.offset)", label: $0.element) })
        var state = PracticeItemState(item: item)
        state.selectedChoiceId = "c0"
        _ = state.beginSubmit(newId: "gallery")
        state.applyGrade(PracticeGradeResult(submissionId: "gallery", itemId: question, outcome: .correct,
                                             solution: choices[0], explanation: explanation))
        state.showExplanation()
        return PracticeItemPanel(state: state, notice: nil, driver: NotationGalleryDriver())
    }

    /// The row a chat with this question and this answer gets in History.
    private func row(_ question: String, after answer: String) -> ConversationSummary {
        let store = InMemoryChatStore()
        let id = store.createConversation(mode: .socratic)
        store.append(StoredMessage(id: UUID(), role: "user", content: question, createdAt: Date()), to: id)
        store.append(StoredMessage(id: UUID(), role: "assistant", content: answer, createdAt: Date()), to: id)
        return store.listConversations()[0]
    }
}

private final class NotationGalleryDriver: PracticeItemDriving {
    func select(choiceId: String) {}
    func setTypedAnswer(_ text: String) {}
    func submit() async {}
    func requestFeedback() async {}
    func answerFeedback(_ reply: PracticeAnswer) async -> Bool { true }
    func showExplanation() {}
}

/// The `raw` strings of tests/fixtures/notation/strings.json, in order
/// (`NotationGalleryTests` holds the two together).
enum NotationGalleryStrings {
    static let raw = [
        "\\frac{3}{4} of 80 is 60.",
        "$y = \\frac{x + 1}{2x}$",
        "x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}",
        "x^2 - 5x + 6 = 0",
        "6.02 x 10^23 atoms and 1.5 \\times 10^{-3} m",
        "a^m * a^n = a^(m+n), and x^(1/2) = sqrt(x)",
        "3x^2y^3 + 5 and 2^3^2",
        "a = 4 m/s^2, so F = 1200 kg \\cdot 4 m/s^2 = 4800 N",
        "6CO2 + 6H2O -> C6H12O6 + 6O2",
        "N_2 + 3H_2 \\rightleftharpoons 2NH_3",
        "Na+ + Cl- -> NaCl",
        "Ca^2+ and SO4^2- make CaSO4; NH4+ keeps its charge.",
        "3x + 7 = 22\n3x = 22 - 7\n3x = 15\nx = 15/3 = 5"
    ]
}
#endif
