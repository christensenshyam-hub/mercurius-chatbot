import SwiftUI
import DesignSystem
import NetworkingKit

/// What a practice item's controls do. `PracticeSessionModel` (one item at a
/// time, Pass 2) and Pass 3's Study sessions (a run of items) both drive the
/// same `PracticeItemPanel`, so an item looks and behaves the same wherever
/// it is answered.
@MainActor
public protocol PracticeItemDriving: AnyObject {
    func select(choiceId: String)
    func setTypedAnswer(_ text: String)
    /// Grade the current answer (unused while `collectsOnly`).
    func submit() async
    /// The one targeted question after a miss (or "Retry" for it).
    func requestFeedback() async
    /// A reply to the targeted question; false when it came back.
    @discardableResult
    func answerFeedback(_ reply: PracticeAnswer) async -> Bool
    func showExplanation()
}

extension PracticeSessionModel: PracticeItemDriving {}

/// One practice item: the question, its answer controls, and after grading
/// the verdict with the targeted question and the worked explanation on
/// request. The solution never appears before grading (it isn't on the
/// device). Moved out of `PracticeView` in Pass 3 so Study reuses it.
public struct PracticeItemPanel: View {
    let state: PracticeItemState
    let notice: String?
    let driver: any PracticeItemDriving
    /// A test before it is submitted: answers are held, nothing is checked
    /// (no submit button; spec §7 test mode withholds feedback).
    let collectsOnly: Bool
    let submitLabel: String
    /// "Report a problem" beside an explanation's label.
    let onReport: ((ReportReason) -> Void)?

    @State private var feedbackTyped = ""
    @Environment(\.brandLook) private var look
    /// Merc on this screen: at his lens while the item is checked, and beside
    /// the verdict.
    @State private var merc = MercMotion()
    /// "Your turn": he sits on the problem's top edge and looks away until
    /// the answer is in. Not in a Study session or a test.
    var perches = false
    @FocusState private var answerFocused: Bool
    @FocusState private var feedbackFocused: Bool
    /// The item that was on this screen before it had its verdict, which then
    /// comes up. A graded one opened again is simply there.
    @State private var awaitsVerdict: String?
    /// White's icon, which grows with the text.
    @ScaledMetric(relativeTo: .title3) private var verdictIcon: CGFloat = 28

    private var isWhite: Bool { look == .white }

    public init(state: PracticeItemState, notice: String?, driver: any PracticeItemDriving,
                collectsOnly: Bool = false, submitLabel: String = PracticeView.submitLabel,
                perches: Bool = false, onReport: ((ReportReason) -> Void)? = nil) {
        self.perches = perches
        self.state = state
        self.notice = notice
        self.driver = driver
        self.collectsOnly = collectsOnly
        self.submitLabel = submitLabel
        self.onReport = onReport
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.lg) {
            itemCard(state)
                .mercSpot(.perch, when: perches)
                .mercKeepsClear(when: perches)
                .overlay(alignment: .topTrailing) {
                    // The stage draws him only where he has a home. It stays
                    // here while the item is checked: moved to the row under
                    // the card, it took him across the answers.
                    if perches, state.result == nil {
                        // Where he sits, so he never flies in over the page.
                        let place = CGSize(width: 44, height: MercSpec.size(.asking).target)
                        Color.clear.frame(width: place.width, height: place.height)
                            .mercSpot(.home, fit: .waiting)
                            .offset(x: place.width / 2 - 34, y: -place.height)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .mercHeadroom(when: perches)
            if state.isBeingChecked { checkingRow }
            if let result = state.result {
                verdictCard(state, result: result)
                    .modifier(VerdictArrival(isNew: awaitsVerdict == state.item.itemId))
                    .practicePart(.verdict)
            }
        }
        // A draft belongs to its item's question: the next item starts empty.
        .onChange(of: state.item.itemId) { _, item in
            feedbackTyped = ""
            awaitsVerdict = state.result == nil ? item : nil
            if perches, state.result == nil { merc.send(.yourTurnOpened) }
        }
        .mercStage(merc)
        .mercSkipsOnTouch(merc)
        .onChange(of: state) { old, new in
            if perches, old.result == nil, new.result != nil { merc.send(.yourTurnSubmitted) }
            for event in MercPracticeEvents.events(from: old, to: new) { merc.send(event) }
        }
        .onChange(of: RequestedClue.shows(in: state), initial: true) { old, clue in
            merc.perform(.performing(.general, showsHint: clue), isNew: old == clue)
        }
        .onAppear {
            awaitsVerdict = state.result == nil ? state.item.itemId : nil
            if state.isBeingChecked { merc.send(.auditStarted) }
            if perches, state.result == nil { merc.send(.yourTurnOpened) }
        }
    }

    /// Where he stands on this screen.
    private func mercSlot(_ size: CGSize) -> some View {
        Color.clear
            .frame(width: size.width, height: size.height)
            .mercSpot(.home, fit: .waiting)
            .accessibilityHidden(true)
    }

    private var checkingRow: some View {
        HStack(spacing: BrandSpacing.sm) {
            if state.result == nil, !perches { mercSlot(CGSize(width: 48, height: MercSpec.size(.asking).target)) }
            Text(PracticeView.checkingCopy)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// The label under something Merc wrote. A reported item takes no more.
    private func explanationFooter(_ state: PracticeItemState, checked: Bool) -> some View {
        ExplanationFooter(checked: checked, onReport: state.reported ? nil : onReport, merc: merc)
    }

    // MARK: - The item

    private func itemCard(_ state: PracticeItemState) -> some View {
        VStack(alignment: .leading, spacing: isWhite ? 10 : BrandSpacing.md) {
            Text(InlineMarkdown.attributed(state.item.question))
                .brandType(.question, night: BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(InlineMarkdown.spoken(state.item.question))
                // What the check is about.
                .mercSpot(.numbers, when: state.isBeingChecked)
                .padding(.bottom, isWhite ? 10 : 0)

            switch state.item.responseType {
            case .singleChoice:
                ForEach(Array(state.item.choices.enumerated()), id: \.element.id) { index, choice in
                    choiceRow(state, index: index, choice: choice)
                }
            case .numeric:
                numericField(state)
            }

            if let unclear = unclearMessage(state) {
                Label(unclear, systemImage: "questionmark.circle")
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let notice = notice {
                Label(notice, systemImage: "exclamationmark.triangle")
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.errorText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !collectsOnly, state.acceptsAnswer || state.stage == .grading {
                BrandButton(submitLabel, style: .primary,
                            isEnabled: state.canSubmit) {
                    answerFocused = false
                    Task { await driver.submit() }
                }
                .overlay(alignment: .trailing) {
                    if state.stage == .grading {
                        ProgressView().controlSize(.small).padding(.trailing, BrandSpacing.md)
                            .accessibilityLabel("Checking your answer")
                    }
                }
            }
        }
        .modifier(ItemSurface(isPerch: perches))
    }

    private func unclearMessage(_ state: PracticeItemState) -> String? {
        switch state.stage {
        case .unclear(let message), .invalid(let message): return message
        default: return nil
        }
    }

    private func isInvalid(_ state: PracticeItemState) -> Bool {
        if case .invalid = state.stage { return true }
        return false
    }

    /// The `CheckQuizCard` row layout. Before grading a pick is marked with
    /// a word and a glyph; after it, only the student's own pick is marked
    /// (with its verdict in words) — the key appears only in the worked
    /// explanation, when asked for.
    private func choiceRow(_ state: PracticeItemState, index: Int, choice: CoachChoice) -> some View {
        let picked = state.selectedChoiceId == choice.id
        let graded = state.result
        let enabled = state.acceptsAnswer && state.stage != .grading
        let mark: (String, String)? = {
            guard picked else { return nil }
            switch graded?.outcome {
            case .correct?: return ("Your answer, correct", "checkmark.circle.fill")
            case .incorrect?: return ("Your answer, not correct", "xmark.circle")
            default: return ("Selected", "largecircle.fill.circle")
            }
        }()
        return Button {
            driver.select(choiceId: choice.id)
        } label: {
            if isWhite {
                WhiteAnswerRow(letter: ChatAnnouncement.letter(index), label: choice.label, isPicked: picked,
                               isWrong: picked && graded?.outcome == .incorrect, mark: mark?.1, isOpen: enabled)
            } else {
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
                    if let mark {
                        Image(systemName: mark.1)
                            .foregroundStyle(picked ? BrandColor.accentText : BrandColor.textSecondary)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, BrandSpacing.sm)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(BrandColor.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: BrandRadius.sm))
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.sm)
                        .stroke(picked ? BrandColor.accent : (enabled ? BrandColor.controlEdge : BrandColor.border),
                                lineWidth: picked ? 2 : 1)
                )
                .contentShape(Rectangle())
                .macHoverHighlight(cornerRadius: BrandRadius.sm, isEnabled: enabled)
            }
        }
        .pressStyle(on: look)
        .disabled(!enabled)
        .accessibilityLabel("\(ChatAnnouncement.letter(index)), \(InlineMarkdown.spoken(choice.label))")
        .accessibilityValue(mark?.0 ?? "")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func numericField(_ state: PracticeItemState) -> some View {
        HStack(spacing: BrandSpacing.sm) {
            TextField(text: Binding(get: { state.typedAnswer },
                                    set: { driver.setTypedAnswer($0) }),
                      prompt: Text("Your answer").foregroundStyle(BrandColor.placeholder)) {
                Text("Your answer")
            }
            .textFieldStyle(.plain)
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.text)
            #if os(iOS)
            .keyboardType(.numbersAndPunctuation)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()
            .focused($answerFocused)
            .submitLabel(.done)
            .onSubmit { if !collectsOnly { Task { await driver.submit() } } }
            .disabled(!state.acceptsAnswer || state.stage == .grading)
            .modifier(AnswerFieldSurface(isFocused: answerFocused, nightFill: BrandColor.surfaceElevated,
                                         nightFocus: BrandColor.accent, nightPadding: 10) { answerFocused = true })
            .accessibilityLabel(state.item.unit.map { "Your answer, in \(NotationText.spoken($0))" } ?? "Your answer")
            if let unit = state.item.unit {
                Text(NotationText.display(unit))
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .accessibilityHidden(true)
            }
        }
    }

    private func verdictCard(_ state: PracticeItemState, result: PracticeGradeResult) -> some View {
        let correct = result.outcome == .correct
        return VStack(alignment: .leading, spacing: isWhite ? BrandSpacing.md : BrandSpacing.sm) {
            HStack(spacing: BrandSpacing.sm) {
                mercSlot(MercStageSize.verdict(isCorrect: correct))
                verdictTitle(correct ? PracticeView.correctVerdict : PracticeView.missVerdict,
                             systemImage: correct ? "checkmark.circle.fill" : "arrow.uturn.backward.circle",
                             isCorrect: correct)
                    .accessibilityAddTraits(.isHeader)
            }
            if correct {
                // Spec §7: for correct reasoning, briefly reinforce and move
                // on. No new question follows a correct item.
                if let explanation = state.resultExplanation {
                    Text(InlineMarkdown.attributed(explanation))
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .speaksNotation(in: explanation)
                    explanationFooter(state, checked: result.checked)
                }
            } else {
                if let slip = PracticeItemState.slipNote(reason: result.reason) {
                    Text(slip)
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                feedbackPanel(state)
                explanationBlock(state)
            }
        }
        .modifier(VerdictSurface(isCorrect: correct))
    }

    @ViewBuilder
    private func verdictTitle(_ title: String, systemImage: String, isCorrect: Bool) -> some View {
        if isWhite {
            Label {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isCorrect ? BrandColor.successText : BrandColor.text)
            } icon: {
                Image(systemName: systemImage)
                    .font(.system(size: verdictIcon * 0.84, weight: .medium))
                    .foregroundStyle(isCorrect ? BrandColor.successText : BrandColor.textSecondary)
                    .frame(width: verdictIcon, height: verdictIcon)
            }
            .labelStyle(.titleAndIcon)
        } else {
            Label(title, systemImage: systemImage)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(isCorrect ? BrandColor.successText : BrandColor.text)
        }
    }

    /// The one targeted question after a miss, and its short exchange.
    @ViewBuilder
    private func feedbackPanel(_ state: PracticeItemState) -> some View {
        if let feedback = state.feedback {
            if let verdict = feedback.verdict {
                Text(InlineMarkdown.attributed(verdict))
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .speaksNotation(in: verdict)
            }
            ForEach(Array(feedback.exchange.enumerated()), id: \.offset) { _, line in
                Text(InlineMarkdown.attributed(line.fromStudent ? "You: \(line.text)" : line.text))
                    .font(BrandFont.caption)
                    .foregroundStyle(line.fromStudent ? BrandColor.textSecondary : BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .speaksNotation(in: line.fromStudent ? "You: \(line.text)" : line.text)
            }
            if let question = feedback.question, feedback.isOpen {
                feedbackQuestion(state, feedback: feedback, question: question)
                    .practicePart(.question)
            }
            // The verdict and the question are Merc's own words, always.
            if feedback.hasMercsWords { explanationFooter(state, checked: false) }
        }
        if state.feedbackInFlight {
            HStack(spacing: BrandSpacing.sm) {
                ProgressView().controlSize(.small)
                Text(PracticeView.thinkingCopy)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
        } else if state.feedbackFailed, state.feedback == nil {
            HStack(spacing: BrandSpacing.sm) {
                Text(PracticeView.questionRetry)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if state.canRetryFeedback {
                    chip("Retry", systemImage: "arrow.clockwise") { Task { await driver.requestFeedback() } }
                }
            }
        }
    }

    private func feedbackQuestion(_ state: PracticeItemState, feedback: PracticeItemState.Feedback,
                                  question: String) -> some View {
        let interactive = feedback.pendingReply == nil && !state.feedbackInFlight
        let isClue = RequestedClue.shows(in: state)
        let canSend = interactive && !feedbackTyped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(spacing: BrandSpacing.sm) {
                CastBadge(isClue ? .sol : .merc, size: 20)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                let name = isClue ? CastMember.sol.name : MercAsksCard.heading
                Group {
                    if isWhite {
                        Text(name).brandType(.hostName)
                            .foregroundStyle(isClue ? CastMember.sol.nameColor : BrandColor.accentText)
                    } else {
                        Text(name.uppercased())
                            .font(BrandFont.caption.weight(.heavy))
                            .tracking(1.1)
                            .foregroundStyle(BrandColor.accentText)
                    }
                }
                .accessibilityHidden(true)
            }
            Text(InlineMarkdown.attributed(question))
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("\(isClue ? CastMember.sol.name : "Merc asks"): \(InlineMarkdown.spoken(question))")
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(feedback.choices.enumerated()), id: \.element.id) { index, choice in
                Button {
                    Task { await driver.answerFeedback(.choice(choice.id)) }
                } label: {
                    if isWhite {
                        WhiteAnswerRow(letter: ChatAnnouncement.letter(index), label: choice.label, isOpen: interactive)
                    } else {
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
                        }
                        .padding(.vertical, 10)
                        .padding(.horizontal, BrandSpacing.sm)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(BrandColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: BrandRadius.sm))
                        .overlay(RoundedRectangle(cornerRadius: BrandRadius.sm).stroke(BrandColor.controlEdge, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                }
                .pressStyle(on: look)
                .disabled(!interactive)
                .accessibilityLabel("\(ChatAnnouncement.letter(index)), \(InlineMarkdown.spoken(choice.label))")
                .accessibilityHint(interactive ? "Double-tap to answer Merc's question with this" : "")
            }
            HStack(alignment: .bottom, spacing: BrandSpacing.sm) {
                TextField(text: $feedbackTyped,
                          prompt: Text(MercAsksCard.fieldPrompt).foregroundStyle(BrandColor.placeholder),
                          axis: .vertical) {
                    Text(MercAsksCard.fieldPrompt)
                }
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .focused($feedbackFocused)
                .modifier(AnswerFieldSurface(isFocused: feedbackFocused, nightFill: BrandColor.surface,
                                             nightFocus: BrandColor.controlEdge, nightPadding: 8) { feedbackFocused = true })
                .disabled(!interactive)
                .accessibilityLabel("Your answer to Merc's question")
                .onChange(of: feedbackTyped) { _, new in
                    if new.utf16.count > CoachReplyPayload.textLimit {
                        feedbackTyped = new.cappedUTF16(CoachReplyPayload.textLimit)
                    }
                }
                Button {
                    let text = feedbackTyped
                    feedbackTyped = ""
                    Task {
                        // Preserve the draft (spec §5.5): a reply that comes
                        // back (failed, stale) is put back in the field,
                        // unless the student has typed something new since.
                        let taken = await driver.answerFeedback(.text(text))
                        if !taken, feedbackTyped.isEmpty { feedbackTyped = text }
                    }
                } label: {
                    if isWhite {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(canSend ? BrandColor.onAccent : BrandColor.textSecondary)
                            .frame(width: 36, height: 36)
                            // Off, a quiet fill would be the panel's own colour.
                            .background(canSend ? BrandColor.accent : BrandColor.surface, in: Circle())
                            .overlay(Circle().strokeBorder(canSend ? BrandColor.accentButtonEdge : BrandColor.controlEdge, lineWidth: 1))
                            .tapTarget()
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .resizable()
                            .frame(width: 30, height: 30)
                            .foregroundStyle(canSend ? BrandColor.accent : BrandColor.textSecondary.opacity(0.5))
                            .tapTarget()
                    }
                }
                .pressStyle(on: look)
                .disabled(!canSend)
                .accessibilityLabel("Send answer to Merc")
            }
            Button {
                Task { await driver.answerFeedback(.choice(CoachChoice.unsureId)) }
            } label: {
                if isWhite {
                    whiteChip(MercAsksCard.unsureLabel, systemImage: "questionmark.circle")
                } else {
                    Label(MercAsksCard.unsureLabel, systemImage: "questionmark.circle")
                        .font(BrandFont.caption.weight(.semibold))
                        .foregroundStyle(BrandColor.accentText)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .pressStyle(on: look)
            .disabled(!interactive)
            .accessibilityHint(interactive ? "Tells Merc you'd like a clue" : "")
        }
    }

    /// The worked explanation, on request (opened automatically when the
    /// exchange ended in one).
    @ViewBuilder
    private func explanationBlock(_ state: PracticeItemState) -> some View {
        if state.explanationShown, let explanation = state.workedExplanation {
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                Label("Worked explanation", systemImage: "lightbulb")
                    .font(BrandFont.caption.weight(.semibold))
                    .foregroundStyle(BrandColor.accentText)
                if let solution = state.result?.solution {
                    Text("Answer: \(NotationText.display(solution))")
                        .font(BrandFont.bodyEmphasized)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Answer: \(NotationText.spoken(solution))")
                }
                Text(InlineMarkdown.attributed(explanation))
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .speaksNotation(in: explanation)
                explanationFooter(state, checked: state.isExplanationChecked)
            }
            .modifier(ExplanationSurface())
        } else if state.canShowExplanation {
            chip(PracticeView.explanationLabel, systemImage: "lightbulb") { driver.showExplanation() }
        }
    }

    private func chip(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if isWhite {
                whiteChip(title, systemImage: systemImage)
            } else {
                Label(title, systemImage: systemImage)
                    .font(BrandFont.caption)
                    .lineLimit(1...3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
                    .padding(.horizontal, BrandSpacing.sm)
                    .foregroundStyle(BrandColor.accentText)
                    .overlay(Capsule().strokeBorder(BrandColor.accentEdge(0.4), lineWidth: 1))
                    .tapTarget()
            }
        }
        .pressStyle(on: look)
        .accessibilityLabel(title)
    }

    private func whiteChip(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(BrandFont.caption.weight(.medium))
            .lineLimit(1...3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 7)
            .padding(.horizontal, 14)
            .foregroundStyle(BrandColor.accentText)
            // Not a capsule: at the largest text the words take several lines.
            .controlSurface(radius: 16, style: .circular)
            .tapTarget()
    }
}

/// An answer to tap on white: its letter, the words, and after a pick what
/// became of it (a glyph; the value says it in words).
struct WhiteAnswerRow: View {
    let letter: String
    let label: String
    var isPicked = false
    var isWrong = false
    var mark: String? = nil
    /// It can be tapped.
    let isOpen: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BrandRadius.answer, style: .continuous)
        HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.md) {
            Text(letter)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BrandColor.accentText)
                .accessibilityHidden(true)
            Text(InlineMarkdown.attributed(label))
                .brandType(.answer)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let mark {
                Image(systemName: mark)
                    .foregroundStyle(isWrong ? BrandColor.textSecondary : BrandColor.accentText)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, BrandSpacing.md)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(isWrong ? BrandColor.surfaceElevated : (isPicked ? BrandColor.accentSoft : BrandColor.surface), in: shape)
        .overlay(shape.strokeBorder(edge, lineWidth: isPicked ? 1.5 : 1))
        .contentShape(shape)
    }

    private var edge: Color {
        if isWrong { return BrandColor.controlEdge }
        if isPicked { return BrandColor.accentText }
        return isOpen ? BrandColor.controlEdge : BrandColor.border
    }
}

/// The question and its answers: on white they stand on the page, or in a
/// card where Merc sits on its edge.
private struct ItemSurface: ViewModifier {
    let isPerch: Bool
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            if isPerch { content.padding(BrandSpacing.lg).hairlineCard() } else { content }
        } else {
            content
                .padding(BrandSpacing.lg)
                .background(BrandColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: BrandRadius.lg))
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.lg)
                        .stroke(BrandColor.border, lineWidth: 1)
                )
        }
    }
}

private struct VerdictSurface: ViewModifier {
    let isCorrect: Bool
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(isCorrect ? BrandColor.successSoft : BrandColor.surfaceElevated,
                            in: RoundedRectangle(cornerRadius: BrandRadius.card, style: .continuous))
        } else {
            content
                .padding(BrandSpacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BrandColor.accentWash(0.08), in: RoundedRectangle(cornerRadius: BrandRadius.lg))
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.lg)
                        .strokeBorder(BrandColor.accentEdge(0.35, isControl: false), lineWidth: 1)
                )
        }
    }
}

private struct ExplanationSurface: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            let shape = RoundedRectangle(cornerRadius: BrandRadius.answer, style: .continuous)
            content
                .padding(BrandSpacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BrandColor.surface, in: shape)
                .overlay(shape.strokeBorder(BrandColor.border, lineWidth: 1))
        } else {
            content
                .padding(BrandSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BrandColor.surfaceElevated, in: RoundedRectangle(cornerRadius: BrandRadius.md))
        }
    }
}

/// What the student types an answer in.
private struct AnswerFieldSurface: ViewModifier {
    let isFocused: Bool
    let nightFill: Color
    let nightFocus: Color
    let nightPadding: CGFloat
    let focus: () -> Void
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            let shape = RoundedRectangle(cornerRadius: BrandRadius.answer)
            content
                .padding(.vertical, BrandSpacing.md)
                .padding(.horizontal, 14)
                .frame(minHeight: 50)
                .background { FieldFill(shape: shape, focus: focus) }
                .overlay(shape.strokeBorder(isFocused ? BrandColor.accentText : BrandColor.controlEdge,
                                            lineWidth: isFocused ? 1.5 : 1).allowsHitTesting(false))
        } else {
            content
                .padding(.vertical, nightPadding)
                .padding(.horizontal, BrandSpacing.sm)
                .background(nightFill, in: RoundedRectangle(cornerRadius: BrandRadius.sm))
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.sm)
                        .stroke(isFocused ? nightFocus : BrandColor.controlEdge, lineWidth: 1)
                )
        }
    }
}

/// A new verdict comes up on white. It is in its place from the start, so
/// Merc and the scroll go to where it ends, and its buttons work.
private struct VerdictArrival: ViewModifier {
    let isNew: Bool
    @Environment(\.brandLook) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var hasArrived = false

    func body(content: Content) -> some View {
        if look == .white, isNew, !reduceMotion, !voiceOver {
            content
                // Merc is drawn over the page, not in this card: from nothing,
                // he would stand alone before it.
                .opacity(hasArrived ? 1 : 0.5)
                .offset(y: hasArrived ? 0 : 24)
                .onAppear { withAnimation(.easeOut(duration: 0.35)) { hasArrived = true } }
        } else {
            content
        }
    }
}
