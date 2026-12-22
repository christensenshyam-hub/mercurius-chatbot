import SwiftUI
import DesignSystem
import NetworkingKit

/// What the "Merc asks" card can do, wired by the chat host to
/// `ChatViewModel`. Each is optional: a nil action's control isn't drawn.
struct CoachCardActions {
    var answerChoice: (UUID, String) -> Void
    var answerText: (UUID, String) -> Void
    var directHelp: (CoachDirective) -> Void
    var moveOn: (UUID) -> Void
    var reactivate: (UUID) -> Void
    var retryQuestion: ((UUID) -> Void)?
    /// "Practice this" on a live card and "Try one on your own" on a closed
    /// one (Spec R2 Pass 2): one fresh item on the card's skill, at once.
    /// Nil (the Mac, previews), or a card with no skill to practice: the
    /// chip isn't drawn rather than drawn dead.
    var practiceThis: ((UUID) -> Void)?
    /// Pass 3: the individual Save action for the card's skill ("Save for
    /// review"). Nil (no study bank: the Mac, previews): not drawn.
    var saveForReview: ((UUID) -> Void)? = nil
    /// Pass 3: the card's skill is already saved.
    var isSavedForReview: (UUID) -> Bool = { _ in false }
    /// The last tap on "Save for review" didn't save (the device refused).
    var saveFailed: (UUID) -> Bool = { _ in false }
    /// Coaching is off (`COACH_ENABLED=0`, a rollback): saved cards stay
    /// readable, inert (final review data-safety F1).
    var readOnly = false

    /// What a saved card can do while coaching is off: nothing.
    static let readOnlyActions = CoachCardActions(
        answerChoice: { _, _ in }, answerText: { _, _ in }, directHelp: { _ in }, moveOn: { _ in },
        reactivate: { _ in }, retryQuestion: nil, practiceThis: nil, saveForReview: nil, readOnly: true)
}

/// How one card is drawn right now. Decided by the list from the model's
/// state (pure, unit-tested in `MercAsksCardTests`).
struct MercAsksPresentation: Equatable {
    enum Style: Equatable {
        /// A small "Merc is writing a question…" line.
        case pending
        /// The full card. `interactive`: this is the active sequence and
        /// nothing is in flight.
        case full(interactive: Bool)
        /// Folded: "Merc asked: …" with an "Answer" button.
        case folded
        /// Closed: the prompt, with what became of it.
        case closed
        /// Coaching is off: "Merc asked: …", with nothing to tap.
        case readOnly
        /// "Merc's question didn't load" with "Retry question".
        case retry
        /// Nothing at all.
        case hidden
    }

    let style: Style

    static func make(card: CoachCardState, isActive: Bool, canInteract: Bool, canRetry: Bool,
                     readOnly: Bool = false) -> MercAsksPresentation {
        if readOnly {
            // Coaching was rolled back: every saved question stays readable
            // ("cards stay readable", CoachFlag), none can be answered.
            guard card.card != nil, !card.isInvalidated else { return .init(style: .hidden) }
            return .init(style: card.isClosed ? .closed : .readOnly)
        }
        switch card.status {
        case .pending: return .init(style: .pending)
        case .open: return .init(style: .full(interactive: isActive && canInteract))
        case .awaitingReply: return .init(style: .full(interactive: false))
        case .released, .dismissed, .inactive:
            return .init(style: card.card == nil ? .hidden : .folded)
        case .finished, .explained:
            // A card on an answer Merc got wrong is dropped (spec §5.4); the
            // follow-up reply above it says what was corrected.
            return .init(style: card.card == nil || card.isInvalidated ? .hidden : .closed)
        case .unavailable:
            return .init(style: canRetry ? .retry : .hidden)
        }
    }
}

/// Spec R2 §5.3: one lightweight "Merc asks" card under an answer. Merc's
/// icon, a short heading, one question, two to four tappable choices with a
/// separate "I'm not sure", an inline typed reply, compact "Show steps" /
/// "Explain simply" (and "Practice this" once it exists), and a quiet
/// "Move on". Never a modal: it takes no focus, starts no scroll, and the
/// composer below stays usable whatever its state. Correctness is never
/// shown by colour alone (no colour grading here at all: the follow-up
/// reply says how the student did, in words).
struct MercAsksCard: View {
    let messageId: UUID
    let card: CoachCardState
    let presentation: MercAsksPresentation
    let actions: CoachCardActions
    /// "Retry question" is on its way.
    var isRetrying = false

    @State private var typed = ""
    @FocusState private var fieldFocused: Bool
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 22

    var body: some View {
        switch presentation.style {
        case .hidden:
            EmptyView()
        case .pending:
            pendingRow
        case .retry:
            retryRow
        case .folded:
            foldedRow
        case .readOnly:
            readOnlyRow
        case .closed:
            closedCard
        case .full(let interactive):
            fullCard(interactive: interactive)
        }
    }

    // MARK: - Copy (pinned by tests)

    static let heading = "Merc asks"
    static let pendingCopy = "Merc is writing a question…"
    static let unsureLabel = "I'm not sure"
    static let moveOnLabel = "Move on"
    static let fieldPrompt = "Type your thinking…"
    static let retryCopy = "Merc's question didn't load."

    static func foldedLabel(prompt: String) -> String { "Merc asked: \(prompt)" }

    static func closedNote(_ status: CoachCardState.Status) -> String {
        status == .explained ? "Merc explained this one" : "Done"
    }

    static let practiceThisLabel = "Practice this"
    static let tryOnYourOwnLabel = "Try one on your own"
    static let saveForReviewLabel = "Save for review"
    static let savedForReviewLabel = "Saved for review"
    static let saveFailedLabel = "Didn't save. Try again"

    /// The card's skill can be saved: an eligible new question's skill,
    /// never one Merc took back.
    private var canSave: Bool {
        card.bankEligible && card.skill != nil && !card.isInvalidated && actions.saveForReview != nil
    }

    /// "Save for review" (or "Saved for review" once it is in the bank).
    @ViewBuilder
    private var saveChip: some View {
        if canSave, let save = actions.saveForReview {
            if actions.isSavedForReview(messageId) {
                Label(Self.savedForReviewLabel, systemImage: "bookmark.fill")
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .frame(minHeight: 44)
                    .accessibilityLabel("Saved for review in Study")
            } else {
                chip(actions.saveFailed(messageId) ? Self.saveFailedLabel : Self.saveForReviewLabel,
                     systemImage: "bookmark") { save(messageId) }
                    .accessibilityHint("Saves this topic on this device so Study can quiz you on it later")
            }
        }
    }

    // MARK: - Pieces

    private var mercIcon: some View {
        MercMascot(.idle, size: iconSize, presentation: .bust, emphasis: .badge, idleLife: false)
            .frame(width: iconSize * 1.2, height: iconSize * 1.2)
            .accessibilityHidden(true)
    }

    private var eyebrow: some View {
        Text(Self.heading.uppercased())
            .font(BrandFont.caption.weight(.heavy))
            .tracking(1.1)
            .foregroundStyle(BrandColor.accentText)
            .accessibilityHidden(true)
    }

    private var pendingRow: some View {
        HStack(spacing: BrandSpacing.sm) {
            mercIcon
            Text(Self.pendingCopy)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.pendingCopy)
    }

    private var retryRow: some View {
        HStack(spacing: BrandSpacing.sm) {
            mercIcon
            Text(Self.retryCopy)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let retry = actions.retryQuestion {
                if isRetrying {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("Loading Merc's question")
                } else {
                    chip("Retry question", systemImage: "arrow.clockwise") { retry(messageId) }
                }
            }
        }
    }

    private var foldedRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: BrandSpacing.sm) {
                mercIcon
                Text(Self.foldedLabel(prompt: card.card?.prompt ?? ""))
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                chip("Answer", systemImage: "arrow.uturn.down") { actions.reactivate(messageId) }
                    .accessibilityHint("Brings back Merc's question about this answer")
            }
            .accessibilityElement(children: .contain)
            // Pass 3: the topic can still be saved after the card was set aside.
            saveChip
        }
    }

    private var readOnlyRow: some View {
        HStack(alignment: .center, spacing: BrandSpacing.sm) {
            mercIcon
            Text(Self.foldedLabel(prompt: card.card?.prompt ?? ""))
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.foldedLabel(prompt: InlineMarkdown.spoken(card.card?.prompt ?? "")))
    }

    private var closedCard: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            closedSummary
            // Spec §5.4: a finished exchange ends with a fresh practice
            // action (when the server offered one), never a new card.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: BrandSpacing.sm) { closedChips }
                VStack(alignment: .leading, spacing: BrandSpacing.xs) { closedChips }
            }
        }
    }

    @ViewBuilder
    private var closedChips: some View {
        if card.practiceSkill != nil, let practice = actions.practiceThis {
            chip(Self.tryOnYourOwnLabel, systemImage: "pencil.and.list.clipboard") { practice(messageId) }
                .accessibilityHint("Starts a new problem on this skill to try on your own")
        }
        saveChip
    }

    private var closedSummary: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            HStack(spacing: BrandSpacing.sm) {
                mercIcon
                Text("MERC ASKED")
                    .font(BrandFont.caption.weight(.heavy))
                    .tracking(1.1)
                    .foregroundStyle(BrandColor.textSecondary)
                Spacer(minLength: 0)
                Label(Self.closedNote(card.status), systemImage: "checkmark.seal")
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            Text(InlineMarkdown.attributed(card.card?.prompt ?? ""))
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Merc asked: \(InlineMarkdown.spoken(card.card?.prompt ?? "")). \(Self.closedNote(card.status)).")
    }

    private func fullCard(interactive: Bool) -> some View {
        let payload = card.card
        return VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(spacing: BrandSpacing.sm) {
                mercIcon
                eyebrow
                Spacer(minLength: 0)
            }
            Text(InlineMarkdown.attributed(payload?.prompt ?? ""))
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Merc asks: \(InlineMarkdown.spoken(payload?.prompt ?? ""))")
                .accessibilityAddTraits(.isHeader)

            if let payload, !payload.choices.isEmpty {
                ForEach(Array(payload.choices.enumerated()), id: \.element.id) { index, choice in
                    choiceRow(index: index, choice: choice, interactive: interactive)
                }
            }
            if let payload, payload.kind != .singleChoice {
                textReply(interactive: interactive)
            }
            unsureRow(interactive: interactive)

            secondaryActions(interactive: interactive)
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BrandColor.accent.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                .strokeBorder(BrandColor.accent.opacity(0.35), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }

    /// The `CheckQuizCard` row: letter, label, 44 pt, edge-to-edge target.
    /// No grading colours: a pick is marked with a word and a glyph.
    private func choiceRow(index: Int, choice: CoachChoice, interactive: Bool) -> some View {
        let isPicked = card.pendingChoiceId == choice.id
        let spoken = CheckQuizCard.optionAccessibility(index: index, option: choice.label, pick: nil, answerIndex: nil)
        return Button {
            actions.answerChoice(messageId, choice.id)
        } label: {
            HStack(alignment: .top, spacing: BrandSpacing.sm) {
                Text(ChatAnnouncement.letter(index))
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.accentText)
                    .accessibilityHidden(true)
                Text(InlineMarkdown.attributed(choice.label))
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if isPicked {
                    Label("Sent", systemImage: "paperplane.fill")
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, BrandSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(BrandColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: BrandRadius.sm))
            .overlay(
                RoundedRectangle(cornerRadius: BrandRadius.sm)
                    .stroke(isPicked ? BrandColor.accent : BrandColor.border, lineWidth: isPicked ? 2 : 1)
            )
            .contentShape(Rectangle())
            .macHoverHighlight(cornerRadius: BrandRadius.sm, isEnabled: interactive)
        }
        .buttonStyle(.plain)
        .disabled(!interactive)
        .accessibilityLabel(spoken.label)
        .accessibilityValue(isPicked ? "Your answer, sent" : "")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityHint(interactive ? "Double-tap to answer Merc's question with this" : "")
    }

    /// "I'm not sure", kept apart from the choices so it never reads as one
    /// of the graded-looking answers.
    private func unsureRow(interactive: Bool) -> some View {
        let isPicked = card.pendingChoiceId == CoachChoice.unsureId
        return Button {
            actions.answerChoice(messageId, CoachChoice.unsureId)
        } label: {
            HStack(spacing: BrandSpacing.xs) {
                Image(systemName: isPicked ? "paperplane.fill" : "questionmark.circle")
                    .accessibilityHidden(true)
                Text(Self.unsureLabel)
                if isPicked {
                    Text("· Sent")
                }
            }
            .font(BrandFont.caption.weight(.semibold))
            .foregroundStyle(BrandColor.accentText)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!interactive)
        .accessibilityLabel(Self.unsureLabel)
        .accessibilityValue(isPicked ? "Sent" : "")
        .accessibilityHint(interactive ? "Tells Merc you'd like a clue" : "")
    }

    private func textReply(interactive: Bool) -> some View {
        HStack(alignment: .bottom, spacing: BrandSpacing.sm) {
            TextField(text: $typed, prompt: Text(Self.fieldPrompt).foregroundStyle(BrandColor.textSecondary),
                      axis: .vertical) {
                Text(Self.fieldPrompt)
            }
            .textFieldStyle(.plain)
            .lineLimit(1...4)
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.text)
            .padding(.vertical, 8)
            .padding(.horizontal, BrandSpacing.sm)
            .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.sm))
            .overlay(
                RoundedRectangle(cornerRadius: BrandRadius.sm)
                    .stroke(fieldFocused ? BrandColor.accent : BrandColor.border, lineWidth: 1)
            )
            .focused($fieldFocused)
            .submitLabel(.send)
            .onSubmit(sendTyped)
            .disabled(!interactive)
            .accessibilityLabel("Your answer to Merc's question")
            .onChange(of: typed) { _, new in
                if new.utf16.count > CoachReplyPayload.textLimit { typed = new.cappedUTF16(CoachReplyPayload.textLimit) }
            }

            Button(action: sendTyped) {
                Image(systemName: "arrow.up.circle.fill")
                    .resizable()
                    .frame(width: 30, height: 30)
                    .foregroundStyle(canSendTyped(interactive) ? BrandColor.accent : BrandColor.textSecondary.opacity(0.5))
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .disabled(!canSendTyped(interactive))
            .accessibilityLabel("Send answer to Merc")
        }
    }

    private func canSendTyped(_ interactive: Bool) -> Bool {
        interactive && !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func sendTyped() {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        actions.answerText(messageId, text)
        typed = ""
        fieldFocused = false
    }

    /// Compact secondary actions, then a quiet "Move on". None of them is
    /// needed before the student asks anything else.
    private func secondaryActions(interactive: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: BrandSpacing.sm) {
                secondaryChips(interactive: interactive)
                Spacer(minLength: 0)
                moveOn(interactive: interactive)
            }
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                HStack(spacing: BrandSpacing.sm) { secondaryChips(interactive: interactive) }
                moveOn(interactive: interactive)
            }
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                secondaryChips(interactive: interactive)
                moveOn(interactive: interactive)
            }
        }
    }

    @ViewBuilder
    private func secondaryChips(interactive: Bool) -> some View {
        chip("Show steps", systemImage: "list.number") { actions.directHelp(.showSteps) }
            .disabled(!interactive)
            .accessibilityHint("Merc shows the worked steps. No question comes with them.")
        chip("Explain simply", systemImage: "text.bubble") { actions.directHelp(.explainSimply) }
            .disabled(!interactive)
            .accessibilityHint("Merc explains it more simply. No question comes with it.")
        if card.practiceSkill != nil, let practice = actions.practiceThis {
            chip(Self.practiceThisLabel, systemImage: "pencil.and.list.clipboard") { practice(messageId) }
                .disabled(!interactive)
                .accessibilityHint("Starts a new problem on this skill to try on your own")
        }
    }

    private func moveOn(interactive: Bool) -> some View {
        Button(Self.moveOnLabel) { actions.moveOn(messageId) }
            .buttonStyle(.plain)
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .frame(minHeight: 44)
            .disabled(!interactive)
            .accessibilityHint("Folds Merc's question away. You can always ask something else without it.")
    }

    private func chip(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(BrandFont.caption)
                // One line at ordinary sizes; at accessibility sizes the
                // label wraps instead of truncating ("Explain sim…").
                .lineLimit(1...3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 6)
                .padding(.horizontal, BrandSpacing.sm)
                .foregroundStyle(BrandColor.accentText)
                .overlay(Capsule().strokeBorder(BrandColor.accent.opacity(0.4), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .accessibilityLabel(title)
    }
}
