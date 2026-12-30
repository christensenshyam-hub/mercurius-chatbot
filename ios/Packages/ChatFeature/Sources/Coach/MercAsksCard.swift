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
    /// Folds the card away. No control says so any more (the composer is
    /// always free); closing the help card a card's own reply brought does it.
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
    /// "Report this question" in the menu, "Report a problem" beside the label
    /// once Merc has explained something. Nil: not offered.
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
        /// A card-sized stand-in, "Merc is writing a question…".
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

    /// Merc has a place in its head.
    var hasMercsPlace: Bool {
        switch style {
        case .pending, .full, .closed: return true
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

/// Spec R2 §5.3, R2 fixes section 6: the "Merc asks" card under an answer.
/// Header, one question, its choices, then one quiet row: "I'm not sure" and
/// "More help". With a two-line question and three two-line choices it is at
/// most 340 pt tall at the default text size on a 393 pt wide screen (the UI
/// test measures it). Never a modal: it takes no focus, and the composer
/// below stays usable whatever its state. Correctness is never shown by
/// colour alone: the right option gets an icon and a word.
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
    /// The chat's Merc, on its newest card: he stands in the head of it once he
    /// has brought it. Nil: a small still face.
    var merc: MercMotion? = nil
    /// "Your turn: one like it", in place of the card's own practice button.
    var yourTurn = YourTurnOffer()
    /// Where a part of the card is in the message list, for its scrolling.
    var onPartMoved: (Part, CGRect) -> Void = { _, _ in }

    /// The parts the list brings into view.
    enum Part: String, Sendable {
        /// The header, the question and its first option.
        case lead
        /// What became of the answer: the reason, Merc's help, the button.
        case outcome
        /// An open card on white, down to "I'm not sure" and "More help".
        case whole

        func scrollID(_ messageId: UUID) -> String { "merc-asks-\(rawValue)-\(messageId)" }
    }

    @State private var typed = ""
    @Environment(\.brandLook) private var look
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var fieldFocused: Bool
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 18

    private var face: CoachCardFace { CoachCardFace(card) }

    /// On white the card has no panel: its question and answers stand on the
    /// page, each at a distance of its own (`gap`).
    private var isWhite: Bool { look == .white }
    /// Space over or under one part of the card, where white has no shared one.
    private func gap(_ points: CGFloat) -> CGFloat { isWhite ? points : 0 }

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
            skeleton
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
    static let closedHeading = "Merc asked"
    static let pendingCopy = "Merc is writing a question…"
    static let sendingCopy = "Merc is replying…"
    static let unsureLabel = "I'm not sure"
    static let moreHelpLabel = "More help"
    static let fieldPrompt = "Type your thinking…"
    static let retryCopy = "Merc's question didn't load."
    static let heldCopy = "Merc didn't finish replying to your answer."
    static let resendLabel = "Try again"

    static func foldedLabel(prompt: String) -> String { "Merc asked: \(InlineMarkdown.plain(prompt))" }

    static let pickedMark = "Your answer"
    static let correctMark = "Correct"
    static func pickedCopy(_ pick: String) -> String { "You picked: \(pick)" }
    static func loadingHelpCopy(_ kind: CoachHelpKind) -> String {
        kind == .showSteps ? "Merc is writing the steps…" : "Merc is writing…"
    }

    static let showStepsLabel = "Show steps"
    static let explainSimplyLabel = "Explain simply"
    static let practiceThisLabel = "Practice this"
    static let tryOnYourOwnLabel = "Try one on your own"
    static let tryOnYourOwnHint = "Starts a new problem on this skill to try on your own"
    static let saveForReviewLabel = "Save for review"
    static let savedForReviewLabel = "Saved for review"
    static let saveFailedLabel = "Didn't save. Try again"
    static let reportLabel = "Report this question"

    /// How VoiceOver reads an option: "A, It would increase".
    static func optionLabel(index: Int, label: String) -> String {
        "\(ChatAnnouncement.letter(index)), \(InlineMarkdown.spoken(label))"
    }

    // MARK: - The card

    /// The shared frame of an open, a closed and a coming card. `spacing`: the
    /// one between its parts on white.
    private func framed<Content: View>(spacing: CGFloat = 0, @ViewBuilder _ content: () -> Content) -> some View {
        panel(VStack(alignment: .leading, spacing: isWhite ? spacing : 6, content: content))
            .background {
                // All of it but its head, which is his.
                if merc != nil {
                    GeometryReader { card in
                        let head: CGFloat = isWhite ? 24 : 32
                        Color.clear.mercKeepsClear(in: CGRect(x: 0, y: head, width: card.size.width,
                                                              height: max(card.size.height - head, 0)))
                    }
                }
            }
    }

    @ViewBuilder
    private func panel(_ content: some View) -> some View {
        if isWhite {
            content.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            content
                .padding(.top, BrandSpacing.sm)
                .padding(.bottom, BrandSpacing.xxs)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BrandColor.accentWash(0.08),
                            in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                        .strokeBorder(BrandColor.accentEdge(0.35, isControl: false), lineWidth: 1)
                )
        }
    }

    /// How far a mark reaches below its part, clear of the fade at the foot of
    /// the list.
    static let markReach: CGFloat = 18

    private func mark(_ part: Part) -> some View {
        Color.clear
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(messageListSpace)) } action: {
                onPartMoved(part, $0)
            }
            .id(part.scrollID(messageId))
            .padding(.bottom, -Self.markReach)
    }

    /// One of the parts the list scrolls to.
    private func part<Content: View>(_ part: Part, spacing: CGFloat = 0,
                                     @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: isWhite ? spacing : 6, content: content)
            .background(alignment: .top) { mark(part) }
    }

    @ViewBuilder
    private var mercIcon: some View {
        if let merc {
            MercSlot(merc: merc, spot: .besideCard) { mercFace }
        } else {
            mercFace
        }
    }

    private var mercFace: some View {
        // A label, not a picture: it stops growing with its words.
        let size = min(iconSize, 28)
        return Group {
            if isWhite, isClue {
                CastBadge(.sol, size: size * 1.2)
            } else {
                MercMascot(.idle, size: size, presentation: .bust, emphasis: .badge, idleLife: false)
                    .frame(width: size * 1.2, height: size * 1.2)
            }
        }
        .accessibilityHidden(true)
    }

    private func eyebrow(_ text: String, color: Color = BrandColor.accentText) -> some View {
        Group {
            if isWhite {
                Text(text).brandType(.hostName)
            } else {
                Text(text.uppercased())
                    .font(BrandFont.caption.weight(.heavy))
                    .tracking(1.1)
            }
        }
            .foregroundStyle(color)
            // The question under it needs the room at the largest sizes.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityHidden(true)
    }

    private func fullCard(interactive: Bool) -> some View {
        let face = face
        return framed {
            part(.lead) {
                HStack(spacing: BrandSpacing.sm) {
                    mercIcon
                    eyebrow(isClue ? CastMember.sol.name : Self.heading,
                            color: isClue ? CastMember.sol.nameColor : BrandColor.accentText)
                }
                if let pick = face.firstPick { pickedLine(pick).padding(.top, gap(4)) }
                if let feedback = face.feedback { words(feedback, from: isClue ? .sol : .merc).padding(.top, gap(4)) }
                Text(InlineMarkdown.attributed(face.prompt))
                    .font(questionFont)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, gap(4))
                    .padding(.bottom, gap(rowGap))
                    .accessibilityLabel("Merc asks: \(InlineMarkdown.spoken(face.prompt))")
                    .accessibilityAddTraits(.isHeader)
                if let first = face.choices.first {
                    choiceRow(index: 0, choice: first, isSending: face.isSending, interactive: interactive)
                }
                if face.takesText { textReply(interactive: interactive) }
            }
            ForEach(Array(face.choices.enumerated().dropFirst()), id: \.element.id) { index, choice in
                choiceRow(index: index, choice: choice, isSending: face.isSending, interactive: interactive)
                    .padding(.top, gap(rowGap))
            }
            if face.help != nil || face.isHeld || helpProgress != nil {
                part(.outcome, spacing: 8) {
                    heldStatus(face)
                    explanation(face)
                    helpStatus()
                }
                .padding(.top, gap(8))
            } else if face.hasExplanation {
                explanation(face)
            }
            quietRow(face, interactive: interactive)
        }
        .background(alignment: .top) { if isWhite { mark(.whole) } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("card.asks")
    }

    /// The question in the card's own size: at the kit's 22 the fullest one
    /// takes a third line, and the card is over its 340 points.
    private var questionFont: Font { isWhite ? BrandFont.body.weight(.medium) : BrandFont.bodyEmphasized }
    /// Between the question and the answers, and between two answers, on white.
    private let rowGap: CGFloat = 8

    /// The question as it ended: the student's option and the right one
    /// marked, why, and one button.
    private var closedCard: some View {
        let face = face
        return framed(spacing: 8) {
            closedSummary(face)
            if let notice = face.notice { words(notice) }
            if face.choices.contains(where: \.isCorrect) {
                ForEach(Array(face.choices.enumerated()), id: \.element.id) { index, choice in
                    choiceRow(index: index, choice: choice, isSending: false, interactive: false)
                }
                if face.isUnsure { unsureButton(face, interactive: false) }
            } else if let answer = face.correctAnswer {
                correctLine(answer)
            }
            part(.outcome, spacing: 8) {
                explanation(face)
                // Spec §5.4: a finished exchange ends with a fresh practice
                // action (when the server offered one), never a new card.
                if card.practiceSkill != nil, yourTurn.messageId == messageId {
                    YourTurnView(onStart: yourTurn.onStart, onNotNow: yourTurn.onNotNow)
                } else if card.practiceSkill != nil, let practice = actions.practiceThis {
                    if yourTurn.isOn {
                        Button { practice(messageId) } label: {
                            quietLabel(Self.tryOnYourOwnLabel, systemImage: "pencil.and.list.clipboard")
                        }
                        .pressStyle(on: look)
                        .accessibilityLabel(Self.tryOnYourOwnLabel)
                        .accessibilityHint(Self.tryOnYourOwnHint)
                        .accessibilityIdentifier("card.tryone")
                    } else {
                        BrandButton(Self.tryOnYourOwnLabel) { practice(messageId) }
                            .accessibilityHint(Self.tryOnYourOwnHint)
                    }
                }
            }
            HStack(spacing: BrandSpacing.md) {
                saveButton
                Spacer(minLength: 0)
                if !face.hasExplanation, let report = actions.report {
                    Menu { reportReasons(report) } label: { quietLabel(ExplanationLabel.report, systemImage: "flag") }
                        .accessibilityLabel(Self.reportLabel)
                        .accessibilityIdentifier("card.report")
                }
            }
            // Room under the last line when nothing quiet follows it.
            Color.clear.frame(height: BrandSpacing.xxs).accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("card.asked")
    }

    private func closedSummary(_ face: CoachCardFace) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            // At the accessibility sizes how it ended broke in the middle of a
            // word beside the heading.
            let isTall = isWhite && dynamicTypeSize.isAccessibilitySize
            HStack(spacing: BrandSpacing.sm) {
                mercIcon
                eyebrow(Self.closedHeading, color: BrandColor.textSecondary)
                Spacer(minLength: 0)
                if !isTall { endingLabel(face) }
            }
            if isTall { endingLabel(face) }
            Text(InlineMarkdown.attributed(card.card?.prompt ?? ""))
                .font(questionFont)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Merc asked: \(InlineMarkdown.spoken(card.card?.prompt ?? "")). \(note(face)).")
    }

    private func endingLabel(_ face: CoachCardFace) -> some View {
        Label(note(face), systemImage: (face.ending ?? .done).symbol)
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
    }

    private func note(_ face: CoachCardFace) -> String { (face.ending ?? .done).note }

    /// A card is coming: about the height it will have, so nothing jumps.
    private var skeleton: some View {
        framed {
            // Says where the card will be, before it is there.
            part(.lead) {
                HStack(spacing: BrandSpacing.sm) {
                    mercIcon
                    Text(Self.pendingCopy)
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("What would happen to the amount if you added more of the first one?")
                    .font(questionFont)
                    .foregroundStyle(BrandColor.textSecondary)
                    .redacted(reason: .placeholder)
                    .padding(.top, isWhite ? 4 : BrandSpacing.xxs)
                    .padding(.bottom, isWhite ? rowGap : BrandSpacing.xxs)
                skeletonChoice
            }
            skeletonChoice.padding(.top, gap(rowGap))
            skeletonChoice.padding(.top, gap(rowGap))
            Color.clear.frame(height: 44)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.pendingCopy)
        .accessibilityIdentifier("card.skeleton")
    }

    @ViewBuilder
    private var skeletonChoice: some View {
        if isWhite {
            Color.clear.frame(height: 44).hairlineCard(radius: BrandRadius.answer)
        } else {
            RoundedRectangle(cornerRadius: BrandRadius.sm)
                .fill(BrandColor.surface)
                .overlay(RoundedRectangle(cornerRadius: BrandRadius.sm).stroke(BrandColor.border, lineWidth: 1))
                .frame(height: 44)
        }
    }

    // MARK: - The small rows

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
                    .accessibilityLabel(Self.foldedLabel(prompt: InlineMarkdown.spoken(card.card?.prompt ?? "")))
                Spacer(minLength: 0)
                chip("Answer", systemImage: "arrow.uturn.down") { actions.reactivate(messageId) }
                    .accessibilityHint("Brings back Merc's question about this answer")
            }
            .accessibilityElement(children: .contain)
            // Pass 3: the topic can still be saved after the card was set aside.
            saveButton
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

    // MARK: - Merc's words

    private func correctLine(_ answer: String) -> some View {
        Label {
            Text("\(Self.correctMark): \(InlineMarkdown.plain(answer))")
        } icon: {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(isWhite ? BrandColor.successText : BrandColor.text)
        }
        .font(BrandFont.body)
        .foregroundStyle(BrandColor.text)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("\(Self.correctMark): \(InlineMarkdown.spoken(answer))")
    }

    /// What the student chose on the question that is gone.
    private func pickedLine(_ pick: String) -> some View {
        Text(InlineMarkdown.attributed(Self.pickedCopy(pick)))
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(InlineMarkdown.spoken(Self.pickedCopy(pick)))
    }

    private static func firstQuestionLine(_ prompt: String?) -> String {
        [CoachCardFace.firstQuestionLabel, prompt].compactMap { $0 }.joined(separator: ": ")
    }

    /// The question the second one took the place of, with its own answer.
    private func firstQuestion(_ first: CoachCardFace.First) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Text(Self.firstQuestionLine(first.prompt.map(InlineMarkdown.plain)))
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Self.firstQuestionLine(first.prompt.map(InlineMarkdown.spoken)))
            if let pick = first.pick { pickedLine(pick) }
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
            }, merc: merc)
        }
    }

    /// Sol has brought the clue they asked for (`RequestedClue`).
    private var isClue: Bool { merc?.cast.member == .sol }

    private func words(_ text: String, from member: CastMember = .merc) -> some View {
        Text(InlineMarkdown.attributed(text))
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(member == .merc ? InlineMarkdown.spoken(text) : "\(member.name): \(InlineMarkdown.spoken(text))")
    }

    /// The tap went out and Merc didn't finish answering it.
    @ViewBuilder
    private func heldStatus(_ face: CoachCardFace) -> some View {
        if face.isHeld, actions.canResend(messageId) {
            Text(Self.heldCopy)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
            BrandButton(Self.resendLabel) { actions.resend(messageId) }
                .accessibilityHint("Sends the same answer to Merc again")
        }
    }

    @ViewBuilder
    private func helpStatus() -> some View {
        switch helpProgress {
        case .loading(let kind)?:
            progress(Self.loadingHelpCopy(kind))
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

    private func progress(_ copy: String) -> some View {
        HStack(spacing: BrandSpacing.sm) {
            ProgressView().controlSize(.small)
            Text(copy)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Answering

    /// Letter and label, at least 44 pt, tappable edge to edge. The student's
    /// pick, and the right option once the card is over, are marked with a
    /// word and a glyph.
    private func choiceRow(index: Int, choice: CoachCardFace.Choice, isSending: Bool, interactive: Bool) -> some View {
        let isPicked = choice.isPicked
        let marks = [isPicked ? (isSending ? "Your answer, sent" : Self.pickedMark) : nil,
                     choice.isCorrect ? Self.correctMark : nil].compactMap { $0 }
        return Button {
            actions.answerChoice(messageId, choice.id)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: isWhite ? 10 : BrandSpacing.sm) {
                Text(ChatAnnouncement.letter(index))
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(letterColor(choice))
                VStack(alignment: .leading, spacing: BrandSpacing.xxs) {
                    Text(InlineMarkdown.attributed(choice.label))
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if choice.isCorrect || isPicked { choiceMarks(choice, isSending: isSending) }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, isWhite ? 6 : 5)
            .padding(.horizontal, isWhite ? 14 : 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .modifier(ChoiceRowSurface(isPicked: isPicked, isCorrect: choice.isCorrect, isOpen: interactive))
            .contentShape(Rectangle())
            .macHoverHighlight(cornerRadius: BrandRadius.sm, isEnabled: interactive)
        }
        .modifier(ChoiceRowPress())
        .disabled(!interactive)
        .accessibilityLabel(Self.optionLabel(index: index, label: choice.label))
        .accessibilityValue(marks.joined(separator: ", "))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("card.option.\(ChatAnnouncement.letter(index))")
        .mercOption(index)
    }

    private func letterColor(_ choice: CoachCardFace.Choice) -> Color {
        guard isWhite else { return BrandColor.accentText }
        if choice.isCorrect { return BrandColor.successText }
        return choice.isPicked ? BrandColor.accentText : BrandColor.textSecondary
    }

    /// Side by side, or one under the other where the text is large.
    private func choiceMarks(_ choice: CoachCardFace.Choice, isSending: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: BrandSpacing.md) { choiceMarkLabels(choice, isSending: isSending) }
            VStack(alignment: .leading, spacing: 0) { choiceMarkLabels(choice, isSending: isSending) }
        }
        .font(BrandFont.caption.weight(.semibold))
    }

    @ViewBuilder
    private func choiceMarkLabels(_ choice: CoachCardFace.Choice, isSending: Bool) -> some View {
        if choice.isCorrect {
            Label(Self.correctMark, systemImage: "checkmark.circle.fill")
                .foregroundStyle(BrandColor.successText)
        }
        if choice.isPicked {
            Label(isSending ? "Sent" : Self.pickedMark, systemImage: isSending ? "paperplane.fill" : "person.fill")
                .foregroundStyle(BrandColor.textSecondary)
        }
    }

    /// "I'm not sure", kept apart from the choices so it never reads as one
    /// of the graded-looking answers.
    private func unsureButton(_ face: CoachCardFace, interactive: Bool) -> some View {
        let isPicked = face.isUnsure
        let mark = face.isSending ? "Sent" : Self.pickedMark
        return Button {
            actions.answerChoice(messageId, CoachChoice.unsureId)
        } label: {
            Text(isPicked ? "\(Self.unsureLabel) · \(mark)" : Self.unsureLabel)
                .font(BrandFont.caption.weight(.semibold))
                // `.plain` fades it where it is off; white's press doesn't.
                .foregroundStyle(isWhite && !interactive && !isPicked ? BrandColor.textSecondary : BrandColor.accentText)
                .multilineTextAlignment(.leading)
                .tapTarget()
        }
        .pressStyle(on: look)
        .disabled(!interactive)
        .accessibilityLabel(Self.unsureLabel)
        .accessibilityValue(isPicked ? mark : "")
        .accessibilityHint(interactive ? "Tells Merc you'd like a clue" : "")
        .accessibilityIdentifier("card.unsure")
    }

    private func textReply(interactive: Bool) -> some View {
        HStack(alignment: .bottom, spacing: BrandSpacing.sm) {
            TextField(text: $typed, prompt: Text(Self.fieldPrompt).foregroundStyle(BrandColor.placeholder),
                      axis: .vertical) {
                Text(Self.fieldPrompt)
            }
            .textFieldStyle(.plain)
            .lineLimit(1...4)
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.text)
            .padding(.vertical, isWhite ? 11 : 8)
            .padding(.horizontal, isWhite ? 14 : BrandSpacing.sm)
            .frame(minHeight: 44)
            .modifier(ReplyFieldSurface(isFocused: fieldFocused) { fieldFocused = true })
            .focused($fieldFocused)
            .submitLabel(.send)
            .onSubmit(sendTyped)
            .disabled(!interactive)
            .accessibilityLabel("Your answer to Merc's question")
            .onChange(of: typed) { _, new in
                if new.utf16.count > CoachReplyPayload.textLimit { typed = new.cappedUTF16(CoachReplyPayload.textLimit) }
            }

            Button(action: sendTyped) {
                if isWhite {
                    let isOn = canSendTyped(interactive)
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isOn ? BrandColor.onAccent : BrandColor.textSecondary)
                        .frame(width: 36, height: 36)
                        .background(isOn ? BrandColor.accent : BrandColor.surfaceElevated, in: Circle())
                        .overlay(Circle().strokeBorder(isOn ? BrandColor.accentButtonEdge : .clear, lineWidth: 1))
                        .tapTarget()
                } else {
                    Image(systemName: "arrow.up.circle.fill")
                        .resizable()
                        .frame(width: 30, height: 30)
                        .foregroundStyle(canSendTyped(interactive) ? BrandColor.accent : BrandColor.textSecondary.opacity(0.5))
                        .tapTarget()
                }
            }
            .pressStyle(on: look)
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

    // MARK: - The quiet row

    /// "I'm not sure" on the left; on the right "More help", or what Merc is
    /// doing about the answer just sent.
    private func quietRow(_ face: CoachCardFace, interactive: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: BrandSpacing.sm) {
                unsureButton(face, interactive: interactive).fixedSize()
                Spacer(minLength: 0)
                quietEnd(face, interactive: interactive).fixedSize()
            }
            VStack(alignment: .leading, spacing: 0) {
                unsureButton(face, interactive: interactive)
                quietEnd(face, interactive: interactive)
            }
        }
    }

    @ViewBuilder
    private func quietEnd(_ face: CoachCardFace, interactive: Bool) -> some View {
        if presentation.isWritingNext {
            progress(Self.pendingCopy)
        } else if face.isSending {
            progress(Self.sendingCopy)
        } else {
            moreHelp(face, interactive: interactive)
        }
    }

    private func moreHelp(_ face: CoachCardFace, interactive: Bool) -> some View {
        let canHelp = interactive && !isLoadingHelp
        return Menu {
            if face.offersSteps {
                Button(Self.showStepsLabel, systemImage: "list.number") { actions.help(messageId, .showSteps) }
                    .disabled(!canHelp)
            }
            Button(Self.explainSimplyLabel, systemImage: "text.bubble") { actions.help(messageId, .explainSimply) }
                .disabled(!canHelp)
            if card.practiceSkill != nil, let practice = actions.practiceThis {
                Button(Self.practiceThisLabel, systemImage: "pencil.and.list.clipboard") { practice(messageId) }
                    .disabled(!interactive)
            }
            if canSave, let save = actions.saveForReview {
                let saved = actions.isSavedForReview(messageId)
                Button(saveTitle(saved: saved), systemImage: saved ? "bookmark.fill" : "bookmark") { save(messageId) }
                    .disabled(saved)
            }
            // Beside the label instead, once Merc has explained something.
            if !face.hasExplanation, let report = actions.report {
                Menu(Self.reportLabel, systemImage: "flag") { reportReasons(report) }
            }
        } label: {
            quietLabel(Self.moreHelpLabel, systemImage: "chevron.down")
        }
        .accessibilityLabel(Self.moreHelpLabel)
        .accessibilityHint("Steps, a simpler explanation, practice, or report this question")
        .accessibilityIdentifier("card.more")
    }

    private func quietLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: BrandSpacing.xs) {
            Text(title)
            Image(systemName: systemImage).imageScale(.small)
        }
        .font(BrandFont.caption.weight(.semibold))
        .foregroundStyle(BrandColor.accentText)
        .tapTarget()
    }

    private func reportReasons(_ report: @escaping (UUID, ReportReason) -> Void) -> some View {
        ForEach(ReportReason.allCases, id: \.self) { reason in
            Button(reason.title) { report(messageId, reason) }
                .accessibilityIdentifier("card.report.\(reason.rawValue)")
        }
    }

    private var isLoadingHelp: Bool {
        if case .loading? = helpProgress { return true }
        return false
    }

    // MARK: - Save for review

    /// The card's skill can be saved: an eligible new question's skill,
    /// never one Merc took back.
    private var canSave: Bool {
        card.bankEligible && card.skill != nil && !card.isInvalidated && actions.saveForReview != nil
    }

    private func saveTitle(saved: Bool) -> String {
        if saved { return Self.savedForReviewLabel }
        return actions.saveFailed(messageId) ? Self.saveFailedLabel : Self.saveForReviewLabel
    }

    /// "Save for review" (or "Saved for review" once it is in the bank).
    @ViewBuilder
    private var saveButton: some View {
        if canSave, let save = actions.saveForReview {
            if actions.isSavedForReview(messageId) {
                Label(Self.savedForReviewLabel, systemImage: "bookmark.fill")
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .frame(minHeight: 44)
                    .accessibilityLabel("Saved for review in Study")
            } else {
                Button { save(messageId) } label: {
                    quietLabel(saveTitle(saved: false), systemImage: "bookmark")
                }
                .pressStyle(on: look)
                .accessibilityHint("Saves this topic on this device so Study can quiz you on it later")
            }
        }
    }

    private func chip(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(isWhite ? BrandFont.caption.weight(.semibold) : BrandFont.caption)
                // One line at ordinary sizes; at accessibility sizes the
                // label wraps instead of truncating.
                .lineLimit(1...3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 6)
                .padding(.horizontal, isWhite ? BrandSpacing.md : BrandSpacing.sm)
                .foregroundStyle(BrandColor.accentText)
                .modifier(ChipSurface())
                .tapTarget()
        }
        .pressStyle(on: look)
        .accessibilityLabel(title)
    }
}

/// An answer's fill and edge. On white what it is shows in the fill too: the
/// host's soft fill for a pick, green for the right one (which also has a word
/// and a check).
private struct ChoiceRowSurface: ViewModifier {
    let isPicked: Bool
    let isCorrect: Bool
    /// It can be tapped.
    let isOpen: Bool
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            let shape = RoundedRectangle(cornerRadius: BrandRadius.answer, style: .continuous)
            content
                .background(fill, in: shape)
                .overlay(shape.strokeBorder(edge, lineWidth: isCorrect || isPicked ? 1.5 : 1))
        } else {
            content
                .background(BrandColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: BrandRadius.sm))
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.sm)
                        .stroke(isCorrect ? BrandColor.success
                                    : (isPicked ? BrandColor.accent : (isOpen ? BrandColor.controlEdge : BrandColor.border)),
                                lineWidth: isCorrect || isPicked ? 2 : 1)
                )
        }
    }

    private var fill: Color {
        isCorrect ? BrandColor.successSoft : (isPicked ? BrandColor.accentSoft : BrandColor.surface)
    }
    private var edge: Color {
        if isCorrect { return BrandColor.success }
        if isPicked { return BrandColor.accentText }
        return isOpen ? BrandColor.controlEdge : BrandColor.border
    }
}

/// The field for an answer in the student's own words.
private struct ReplyFieldSurface: ViewModifier {
    let isFocused: Bool
    let focus: () -> Void
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: look == .white ? BrandRadius.answer : BrandRadius.sm)
        if look == .white {
            content
                .background { FieldFill(shape: shape, focus: focus) }
                .overlay(shape.strokeBorder(isFocused ? BrandColor.accentText : BrandColor.controlEdge,
                                            lineWidth: isFocused ? 1.5 : 1))
        } else {
            content.background(BrandColor.surface, in: shape)
                .overlay(shape.stroke(isFocused ? BrandColor.accent : BrandColor.controlEdge, lineWidth: 1))
        }
    }
}

/// What a white text field stands on. The field itself takes a tap only on its
/// line of words; this takes the rest of the box.
struct FieldFill<S: Shape>: View {
    let shape: S
    let focus: () -> Void

    var body: some View {
        shape.fill(BrandColor.surface)
            .contentShape(shape)
            .onTapGesture(perform: focus)
            .accessibilityHidden(true)
    }
}

private struct ChipSurface: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            // Not a capsule: at the largest text the words take several lines.
            content.controlSurface(radius: 16, style: .circular)
        } else {
            content.overlay(Capsule().strokeBorder(BrandColor.accentEdge(0.4), lineWidth: 1))
        }
    }
}

/// `.plain` fades a disabled button, and an answered card's options are the
/// ones worth reading again: they keep their contrast.
private struct ChoiceRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// How an answer on the card takes a press. Neither style fades a row that is
/// off.
private struct ChoiceRowPress: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white { content.buttonStyle(BrandPressStyle()) } else { content.buttonStyle(ChoiceRowStyle()) }
    }
}

extension View {
    /// The quiz's and a practice question's rows: `.plain`, but on white an
    /// answered row keeps its contrast as this card's do (`.plain`'s fade
    /// leaves the words under 4.5:1 there).
    @ViewBuilder func answerRowStyle(on look: BrandLook) -> some View {
        if look == .white { buttonStyle(ChoiceRowStyle()) } else { buttonStyle(.plain) }
    }

    /// The small controls of a chat: white's press, or `.plain` as they were.
    @ViewBuilder func pressStyle(on look: BrandLook) -> some View {
        if look == .white { buttonStyle(BrandPressStyle()) } else { buttonStyle(.plain) }
    }
}
