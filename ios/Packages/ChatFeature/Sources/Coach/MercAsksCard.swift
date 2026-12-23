import SwiftUI
import DesignSystem
import NetworkingKit

/// What the "Merc asks" card can do, wired by the chat host to
/// `ChatViewModel`. Each is optional: a nil action's control isn't drawn.
struct CoachCardActions {
    var answerChoice: (UUID, String) -> Void
    var answerText: (UUID, String) -> Void
    /// "Show steps" / "Explain simply": help inside the card.
    var help: (UUID, CoachHelpKind) -> Void
    var moveOn: (UUID) -> Void
    var reactivate: (UUID) -> Void
    /// "Try again": the choice Merc didn't finish answering goes out again.
    var resend: (UUID) -> Void = { _ in }
    var canResend: (UUID) -> Bool = { _ in false }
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
    /// "Report this question" while it is open, "Report a problem" beside the label
    /// once it is over. Nil: not offered.
    var report: ((UUID, ReportReason) -> Void)?
    /// Coaching is off (`COACH_ENABLED=0`, a rollback): saved cards stay
    /// readable, inert (final review data-safety F1).
    var readOnly = false

    /// What a saved card can do while coaching is off: nothing.
    static let readOnlyActions = CoachCardActions(
        answerChoice: { _, _ in }, answerText: { _, _ in }, help: { _, _ in }, moveOn: { _ in },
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
    /// Merc has answered the tap, and may be writing a smaller question.
    var isWritingNext = false

    /// The card is drawn with what Merc said, not folded to its question.
    var showsWords: Bool {
        switch style {
        case .full, .closed: return true
        default: return false
        }
    }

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
        case .open: return .init(style: .full(interactive: isActive && canInteract && card.heldChoiceId == nil))
        case .awaitingReply:
            // The composer is free again: the answer to the tap is there.
            return .init(style: .full(interactive: false), isWritingNext: canInteract && card.mayAskAgain)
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
/// shown by colour alone: the right option gets an icon and a word.
///
/// What it says comes from `CoachCardFace`; this only draws it.
struct MercAsksCard: View {
    let messageId: UUID
    let card: CoachCardState
    let presentation: MercAsksPresentation
    let actions: CoachCardActions
    /// "Retry question" is on its way.
    var isRetrying = false
    /// Help on its way, or why there is none.
    var helpProgress: CoachHelpProgress? = nil

    @State private var typed = ""
    @FocusState private var fieldFocused: Bool
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 22

    private var face: CoachCardFace { CoachCardFace(card) }

    var body: some View {
        Group {
            if helpProgress == .support {
                // Before any question of Merc's.
                CrisisSupportView(onClose: { actions.moveOn(messageId) })
            } else {
                content
            }
        }
    }

    @ViewBuilder
    private var content: some View {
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
    static let heldCopy = "Merc didn't finish replying to your answer."
    static let resendLabel = "Try again"

    static func foldedLabel(prompt: String) -> String { "Merc asked: \(prompt)" }

    static let pickedMark = "Your answer"
    static let correctMark = "Correct"
    static func loadingHelpCopy(_ kind: CoachHelpKind) -> String {
        kind == .showSteps ? "Merc is writing the steps…" : "Merc is writing…"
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

    static let reportLabel = "Report this question"

    /// A quiet flag with the reasons behind it.
    @ViewBuilder
    private var reportMenu: some View {
        if let report = actions.report {
            Menu {
                ForEach(ReportReason.allCases, id: \.self) { reason in
                    Button(reason.title) { report(messageId, reason) }
                        .accessibilityIdentifier("card.report.\(reason.rawValue)")
                }
            } label: {
                Image(systemName: "flag")
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Self.reportLabel)
            .accessibilityHint("Tell us this question is wrong or not OK")
            .accessibilityIdentifier("card.report")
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
        let face = face
        return VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            HStack(alignment: .top, spacing: 0) {
                closedSummary(face)
                if !face.hasExplanation { reportMenu }
            }
            if let notice = face.notice { words(notice) }
            closedAnswer(face)
            explanation(face)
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

    /// The options as they ended: the student's own, and the right one.
    @ViewBuilder
    private func closedAnswer(_ face: CoachCardFace) -> some View {
        if face.choices.contains(where: \.isCorrect) {
            ForEach(Array(face.choices.enumerated()), id: \.element.id) { index, choice in
                choiceRow(index: index, choice: choice, isSending: false, interactive: false)
            }
            if face.isUnsure { unsureRow(face, interactive: false) }
        } else if let answer = face.correctAnswer {
            correctLine(answer)
        }
    }

    private func correctLine(_ answer: String) -> some View {
        Label("\(Self.correctMark): \(InlineMarkdown.spoken(answer))", systemImage: "checkmark.circle.fill")
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The question the second one took the place of, with its own answer.
    private func firstQuestion(_ first: CoachCardFace.First) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Text([CoachCardFace.firstQuestionLabel, first.prompt.map(InlineMarkdown.spoken)].compactMap { $0 }
                .joined(separator: ": "))
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            correctLine(first.answer)
            if !first.why.isEmpty { words(first.why) }
        }
        .padding(.top, BrandSpacing.xs)
    }

    /// Merc's words about this question, then whether they were checked.
    @ViewBuilder
    private func explanation(_ face: CoachCardFace) -> some View {
        if face.isResolved, let feedback = face.feedback { words(feedback) }
        if let help = face.help { words(help.text) }
        if let why = face.why { words(why) }
        if let first = face.first { firstQuestion(first) }
        if face.hasExplanation {
            ExplanationFooter(checked: face.isChecked, onReport: actions.report.map { report in
                { reason in report(messageId, reason) }
            })
        }
    }

    private func words(_ text: String) -> some View {
        Text(InlineMarkdown.attributed(text))
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(InlineMarkdown.spoken(text))
    }

    /// The tap was answered and the next question may be coming, or Merc
    /// didn't get that far.
    @ViewBuilder
    private func replyStatus(_ face: CoachCardFace) -> some View {
        if presentation.isWritingNext {
            HStack(spacing: BrandSpacing.sm) {
                ProgressView().controlSize(.small)
                Text(Self.pendingCopy)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
        } else if face.isHeld, actions.canResend(messageId) {
            HStack(spacing: BrandSpacing.sm) {
                Text(Self.heldCopy)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                chip(Self.resendLabel, systemImage: "arrow.clockwise") { actions.resend(messageId) }
                    .accessibilityHint("Sends the same answer to Merc again")
            }
        }
    }

    @ViewBuilder
    private func helpStatus() -> some View {
        switch helpProgress {
        case .loading(let kind)?:
            HStack(spacing: BrandSpacing.sm) {
                ProgressView().controlSize(.small)
                Text(Self.loadingHelpCopy(kind))
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
        case .failed(let kind, let message)?:
            HStack(spacing: BrandSpacing.sm) {
                Text(message)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                chip("Retry", systemImage: "arrow.clockwise") { actions.help(messageId, kind) }
            }
        case .support?, nil:
            EmptyView()
        }
    }

    private func closedSummary(_ face: CoachCardFace) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            HStack(spacing: BrandSpacing.sm) {
                mercIcon
                Text("MERC ASKED")
                    .font(BrandFont.caption.weight(.heavy))
                    .tracking(1.1)
                    .foregroundStyle(BrandColor.textSecondary)
                Spacer(minLength: 0)
                Label(note(face), systemImage: (face.ending ?? .done).symbol)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            Text(InlineMarkdown.attributed(card.card?.prompt ?? ""))
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Merc asked: \(InlineMarkdown.spoken(card.card?.prompt ?? "")). \(note(face)).")
    }

    private func note(_ face: CoachCardFace) -> String { (face.ending ?? .done).note }

    private func fullCard(interactive: Bool) -> some View {
        let face = face
        return VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(spacing: BrandSpacing.sm) {
                mercIcon
                eyebrow
                Spacer(minLength: 0)
                // Its 44 pt target reaches into the card's padding.
                // Beside the label instead, once Merc has explained something.
                if !face.hasExplanation {
                    reportMenu.padding(.vertical, -BrandSpacing.sm).padding(.trailing, -BrandSpacing.sm)
                }
            }
            if let feedback = face.feedback { words(feedback) }
            Text(InlineMarkdown.attributed(face.prompt))
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Merc asks: \(InlineMarkdown.spoken(face.prompt))")
                .accessibilityAddTraits(.isHeader)

            ForEach(Array(face.choices.enumerated()), id: \.element.id) { index, choice in
                choiceRow(index: index, choice: choice, isSending: face.isSending, interactive: interactive)
            }
            if face.takesText {
                textReply(interactive: interactive)
            }
            unsureRow(face, interactive: interactive)

            replyStatus(face)
            explanation(face)
            helpStatus()

            secondaryActions(interactive: interactive, canMoveOn: interactive || face.isHeld)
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
    /// A pick, and the right option once the card is over, are marked with a
    /// word and a glyph.
    private func choiceRow(index: Int, choice: CoachCardFace.Choice, isSending: Bool, interactive: Bool) -> some View {
        let isPicked = choice.isPicked
        let marks = [isPicked ? (isSending ? "Your answer, sent" : Self.pickedMark) : nil,
                     choice.isCorrect ? Self.correctMark : nil].compactMap { $0 }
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
                VStack(alignment: .trailing, spacing: 2) {
                    if choice.isCorrect {
                        Label(Self.correctMark, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(BrandColor.successText)
                    }
                    if isPicked {
                        Label(isSending ? "Sent" : Self.pickedMark,
                              systemImage: isSending ? "paperplane.fill" : "person.fill")
                            .foregroundStyle(BrandColor.textSecondary)
                    }
                }
                .font(BrandFont.caption)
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
        .accessibilityValue(marks.joined(separator: ", "))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityHint(interactive ? "Double-tap to answer Merc's question with this" : "")
    }

    /// "I'm not sure", kept apart from the choices so it never reads as one
    /// of the graded-looking answers.
    private func unsureRow(_ face: CoachCardFace, interactive: Bool) -> some View {
        let isPicked = face.isUnsure
        let mark = face.isSending ? "Sent" : Self.pickedMark
        return Button {
            actions.answerChoice(messageId, CoachChoice.unsureId)
        } label: {
            HStack(spacing: BrandSpacing.xs) {
                Image(systemName: isPicked && face.isSending ? "paperplane.fill" : "questionmark.circle")
                    .accessibilityHidden(true)
                Text(Self.unsureLabel)
                if isPicked {
                    Text("· \(mark)")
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
        .accessibilityValue(isPicked ? mark : "")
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
    private func secondaryActions(interactive: Bool, canMoveOn: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: BrandSpacing.sm) {
                secondaryChips(interactive: interactive)
                Spacer(minLength: 0)
                moveOn(interactive: canMoveOn)
            }
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                HStack(spacing: BrandSpacing.sm) { secondaryChips(interactive: interactive) }
                moveOn(interactive: canMoveOn)
            }
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                secondaryChips(interactive: interactive)
                moveOn(interactive: canMoveOn)
            }
        }
    }

    @ViewBuilder
    private func secondaryChips(interactive: Bool) -> some View {
        let canHelp = interactive && !isLoadingHelp
        if face.offersSteps {
            chip("Show steps", systemImage: "list.number") { actions.help(messageId, .showSteps) }
                .disabled(!canHelp)
                .accessibilityHint("Merc shows the worked steps here. That answers this question.")
        }
        chip("Explain simply", systemImage: "text.bubble") { actions.help(messageId, .explainSimply) }
            .disabled(!canHelp)
            .accessibilityHint("Merc explains it more simply, here in the card.")
        if card.practiceSkill != nil, let practice = actions.practiceThis {
            chip(Self.practiceThisLabel, systemImage: "pencil.and.list.clipboard") { practice(messageId) }
                .disabled(!interactive)
                .accessibilityHint("Starts a new problem on this skill to try on your own")
        }
    }

    private var isLoadingHelp: Bool {
        if case .loading? = helpProgress { return true }
        return false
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
