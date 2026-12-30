import SwiftUI
import DesignSystem

/// The one place the player shows a text field: a short original answer.
/// The learner's text is kept through every state (checking, not graded yet,
/// not yet) so nothing they wrote is lost.
struct ShortResponseView: View {
    let model: LessonPlayerModel
    let record: StepRecord
    let maxCharacters: Int
    let placeholder: String
    @FocusState private var focused: Bool
    @Environment(\.brandLook) private var look
    #if os(iOS)
    @Environment(\.typedAnswerRoom) private var room
    @State private var height: CGFloat = 0
    /// What is over and under the words: the box's padding and the count.
    @ScaledMetric(relativeTo: .caption) private var around: CGFloat = 44
    #endif

    private var text: String { Self.text(of: record) }

    private static func text(of record: StepRecord) -> String {
        if case .text(let t)? = record.draft { return t }
        if case .text(let t)? = record.lastSubmission?.response { return t }
        return ""
    }

    #if os(iOS)
    var body: some View {
        answer
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .id(Self.scrollID)
            .preference(key: TypedAnswerHeight.self, value: focused ? height : nil)
    }

    static let scrollID = "player.response"

    /// While it is typed in, no taller than the page the keyboard leaves: a
    /// long answer moves inside its box, with the line being written in sight.
    private var tallest: CGFloat { focused && room > 0 ? max(room - around, 44) : .infinity }
    #else
    var body: some View { answer }
    #endif

    private var answer: some View {
        let editable = record.phase == .viewing, isWhite = look == .white
        let shape = RoundedRectangle(cornerRadius: isWhite ? BrandRadius.answer : BrandRadius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.placeholder)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .accessibilityHidden(true)
                }
                TextEditor(text: Binding(
                    // While editable this is the model's current step, so read
                    // its live record: the `record` this view was built with
                    // is a snapshot, and with fast typing each keystroke would
                    // land on stale text (only the last letter survives).
                    get: { editable ? Self.text(of: model.record) : text },
                    set: { model.send(.editText($0)) }
                ))
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .scrollContentBackground(.hidden)
                #if os(iOS)
                .modifier(AnswerBox(tallest: tallest))
                #else
                .frame(minHeight: 96)
                #endif
                .focused($focused)
                .disabled(!editable)
                .modifier(AnswerCaret(isEditable: editable))
                .accessibilityLabel(placeholder)
                .accessibilityIdentifier("player.response")
            }
            .padding(BrandSpacing.sm)
            .background(BrandColor.surface, in: shape)
            .overlay {
                if isWhite {
                    shape.strokeBorder(focused ? BrandColor.accentText : BrandColor.controlEdge, lineWidth: focused ? 1.5 : 1)
                } else {
                    shape.stroke(focused ? BrandColor.accent : BrandColor.controlEdge, lineWidth: focused ? 2 : 1)
                }
            }
            Text(PlayerCopy.characters(text.count, of: maxCharacters))
                .brandType(.label, night: BrandFont.caption)
                .foregroundStyle(BrandColor.label)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .onChange(of: record.phase) { _, phase in
            if phase != .viewing { focused = false }
        }
    }
}

#if os(iOS)
/// The height of the answer being typed, with its count; nil while none is.
struct TypedAnswerHeight: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = value ?? nextValue() }
}

extension EnvironmentValues {
    /// The page's height over its button and the keyboard.
    @Entry var typedAnswerRoom: CGFloat = 0
}

/// As tall as its words, from 96 points up to `tallest`.
private struct AnswerBox: ViewModifier {
    let tallest: CGFloat

    func body(content: Content) -> some View { Box(tallest: tallest) { content } }

    private struct Box: Layout {
        let tallest: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let words = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) else { return .zero }
            return CGSize(width: words.width, height: min(max(words.height, 96), tallest))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}
#endif

/// The caret in the page's accent on white, and none in an answer that has
/// been sent: it came back for a moment as the step left.
private struct AnswerCaret: ViewModifier {
    let isEditable: Bool
    @Environment(\.brandLook) private var look

    @ViewBuilder func body(content: Content) -> some View {
        #if os(iOS)
        if look == .white { content.tint(isEditable ? BrandColor.accentText : .clear) } else { content }
        #else
        content
        #endif
    }
}

/// A real first message to the live tutor: a suggestion to send as is, or
/// the learner's own words. Merc's reply appears in the feedback panel.
struct PracticeView: View {
    let model: LessonPlayerModel
    let practice: PracticeActivity
    let record: StepRecord
    @Environment(\.brandLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            if record.phase == .viewing {
                #if os(iOS)
                if look == .white { whiteSuggestion } else { suggestion }
                #else
                suggestion
                #endif
            }
            ShortResponseView(model: model, record: record, maxCharacters: practice.maxCharacters, placeholder: practice.placeholder)
        }
    }

    #if os(iOS)
    private var whiteSuggestion: some View {
        Button {
            model.send(.editText(practice.suggestion))
        } label: {
            Label {
                Text(PlayerCopy.useSuggestion(practice.suggestion)).foregroundStyle(BrandColor.text)
            } icon: {
                Image(systemName: "text.bubble").foregroundStyle(BrandColor.accentText)
            }
            .brandType(.answer)
            .multilineTextAlignment(.leading)
            .padding(.vertical, 13)
            .padding(.horizontal, BrandSpacing.lg)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .controlSurface()
            .contentShape(Rectangle())
        }
        .buttonStyle(BrandPressStyle())
        .accessibilityIdentifier("player.practice.suggestion")
    }
    #endif

    private var suggestion: some View {
        Button {
            model.send(.editText(practice.suggestion))
        } label: {
            Label(PlayerCopy.useSuggestion(practice.suggestion), systemImage: "text.bubble")
                .font(BrandFont.body)
                .multilineTextAlignment(.leading)
                .padding(BrandSpacing.md)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(BrandColor.accentWash(0.10), in: RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(BrandColor.accentText)
        .accessibilityIdentifier("player.practice.suggestion")
    }
}
