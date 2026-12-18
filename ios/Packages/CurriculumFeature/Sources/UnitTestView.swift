import SwiftUI
import DesignSystem

/// The cumulative unit-test experience: a multiple-choice quiz (scored
/// on-device), then one open-ended "defense" question (graded by the server via
/// the injected `gradeDefense` closure), then a combined result. On an overall
/// pass it calls `onMastered(unitId)` exactly once. When the server answers the
/// written defense with crisis support, the test is set aside for
/// `CrisisSupportView`: no grade, no score, no retake.
public struct UnitTestView: View {
    @State private var model: UnitTestViewModel
    @State private var reportedMastery = false
    #if os(macOS)
    /// The question the keyboard answers (A–D, 1–4); Tab, ↑ and ↓ move it.
    @FocusState private var focusedQuestion: String?
    @NightSettings private var night
    #endif
    /// What the host shows under a passed result (the certificate card).
    @Environment(\.unitMasteryAccessory) private var masteryAccessory
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let onMastered: (String) -> Void
    private let onExit: () -> Void
    /// Where a pass leads (the next unit's lesson), and opening it. Shown on
    /// a passed result in place of "Done" as the main button, unless the
    /// host's mastery accessory (the certificate) is showing.
    private let nextStep: UnitTestNextStep?
    private let onNext: (() -> Void)?

    public init(
        unit: Unit,
        test: UnitTest,
        gradeDefense: @escaping (String) async throws -> UnitTestViewModel.DefenseResult,
        nextStep: UnitTestNextStep? = nil,
        onMastered: @escaping (String) -> Void,
        onNext: (() -> Void)? = nil,
        onExit: @escaping () -> Void
    ) {
        _model = State(initialValue: UnitTestViewModel(unit: unit, test: test, gradeDefense: gradeDefense))
        self.nextStep = nextStep
        self.onMastered = onMastered
        self.onNext = onNext
        self.onExit = onExit
    }

    /// Hosts a model the caller already holds (DEBUG previews drive one to a
    /// given phase).
    public init(
        model: UnitTestViewModel,
        nextStep: UnitTestNextStep? = nil,
        onMastered: @escaping (String) -> Void,
        onNext: (() -> Void)? = nil,
        onExit: @escaping () -> Void
    ) {
        _model = State(initialValue: model)
        self.nextStep = nextStep
        self.onMastered = onMastered
        self.onNext = onNext
        self.onExit = onExit
    }

    /// When the result screen opens on a pass (`passed`) or not: the
    /// condition for its haptic.
    private func resultHaptic(passed: Bool) -> (UnitTestViewModel.Phase, UnitTestViewModel.Phase) -> Bool {
        let model = model
        return { old, new in
            Self.resultOpened(from: old, to: new) && model.overallPassed == passed
        }
    }

    /// The phase just became the result screen.
    static func resultOpened(from old: UnitTestViewModel.Phase, to new: UnitTestViewModel.Phase) -> Bool {
        old != .result && new == .result
    }

    /// The step a passed result offers: only with somewhere to go, a way to
    /// get there, and no mastery accessory (the certificate keeps "Done").
    static func offeredNextStep(_ step: UnitTestNextStep?, hasOnNext: Bool,
                                hasMasteryAccessory: Bool) -> UnitTestNextStep? {
        guard hasOnNext, !hasMasteryAccessory else { return nil }
        return step
    }

    /// The header's eyebrow: "UNIT 01 · UNIT TEST", or the shorter
    /// "UNIT 1 CHECK" at accessibility sizes, where the long one ran out of
    /// room beside Done ("UNIT 01 · UNIT TE…").
    static func headerEyebrow(unitNumber: String, at size: DynamicTypeSize) -> String {
        guard size.isAccessibilitySize else { return "UNIT \(unitNumber) · UNIT TEST" }
        return "UNIT \(UnitTestNextStep.displayUnit(unitNumber)) CHECK"
    }

    /// At accessibility sizes the score card's rows stack the value under
    /// the label: side by side, "Written defense" and "Not reached" broke
    /// mid-word ("Writ-ten de-fense", "Not reac / hed").
    static func stacksResultRows(at size: DynamicTypeSize) -> Bool {
        size.isAccessibilitySize
    }

    private var passNextStep: UnitTestNextStep? {
        Self.offeredNextStep(nextStep, hasOnNext: onNext != nil, hasMasteryAccessory: masteryAccessory != nil)
    }

    public var body: some View {
        ZStack(alignment: .top) {
            #if os(macOS)
            // Night Studio's canvas with its indigo pool; flat behind the
            // support resources (SPEC.md §2.4, §5.9).
            NightCanvas(pools: model.phase == .support ? .flat : .indigo, stars: false)
            #else
            BrandColor.background.ignoresSafeArea()
            #endif
            VStack(spacing: 0) {
                #if os(iOS)
                header
                // Support: just the way out (the header's Done stays visible on this
                // no-swipe cover), with no rule under an otherwise empty band.
                if model.phase != .support {
                    Divider().overlay(BrandColor.border)
                }
                #endif
                ScrollViewReader { proxy in
                    ScrollView {
                        content
                            .padding(.horizontal, BrandSpacing.lg)
                            .padding(.vertical, BrandSpacing.lg)
                            // The Mac's reading column, centred in a wide window.
                            .macReadableColumn()
                    }
                    #if os(macOS)
                    // The question the keyboard moved to comes into view.
                    .onChange(of: focusedQuestion) { _, id in
                        guard let id else { return }
                        // Instant under Reduce Motion (§4.5).
                        withAnimation(night.reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(id) }
                    }
                    // A graded quiz opens at its top, on the score and the
                    // next step.
                    .onChange(of: model.quizSubmitted) { _, submitted in
                        guard submitted else { return }
                        withAnimation(night.reduceMotion ? nil : .easeOut(duration: 0.25)) {
                            proxy.scrollTo(NightUnitTestContent.topID, anchor: .top)
                        }
                    }
                    #endif
                }
                // Each phase is its own screen and opens at its top — the
                // support view must never appear scrolled past its heading.
                .id(model.phase)
            }
        }
        // The result lands with a feel: success on a pass, a gentle warning
        // otherwise (no-ops on the Mac and the iPad).
        .haptic(.success, trigger: model.phase, condition: resultHaptic(passed: true))
        .haptic(.warning, trigger: model.phase, condition: resultHaptic(passed: false))
        #if os(macOS)
        // The window's toolbar carries what the iPhone's header row shows:
        // the title, the unit (subtitle) and the way back.
        .navigationTitle(model.phase == .support ? "Support" : "Unit \(Int(model.unit.number) ?? 0) Check")
        .navigationSubtitle(model.phase == .support ? "" : model.unit.title)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { onExit() } label: {
                    Label("Done", systemImage: "chevron.backward")
                }
                .buttonStyle(.automatic)
                // Escape only when leaving loses nothing (no picks, no
                // written answer, nothing being graded).
                .keyboardShortcut(model.exitLosesNothing ? .cancelAction : nil)
                .help(model.exitLosesNothing ? "Done: back to the path (Esc)" : "Done: back to the path")
                .accessibilityLabel("Done. Exit unit test.")
            }
        }
        #endif
    }

    // MARK: - Header

    private var header: some View {
        // Done sits on the title's baseline, as a nav bar lines up its button.
        HStack(alignment: .lastTextBaseline, spacing: BrandSpacing.md) {
            // On the support screen the test is set aside: no unit/test
            // title, just the way out, so the hotlines sit higher.
            if model.phase != .support {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.headerEyebrow(unitNumber: model.unit.number, at: dynamicTypeSize))
                        .font(BrandFont.caption)
                        .tracking(1.2)
                        .foregroundStyle(BrandColor.accentText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(model.unit.title)
                        .font(BrandFont.subheading)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // The title column gets the room; Done keeps its own width.
                .layoutPriority(1)
                // One heading for VoiceOver's rotor (AUD-49).
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: BrandSpacing.sm)
            Button { onExit() } label: {
                Text("Done")
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.accentText)
                    // One word, never broken ("Don / e" at AX5).
                    .fixedSize()
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Done. Exit unit test.")
        }
        .padding(.horizontal, BrandSpacing.lg)
        .padding(.top, BrandSpacing.md)
        .padding(.bottom, BrandSpacing.sm)
        // The header stays put above the scrolling result: uncapped, at AX5
        // it took half an iPhone 16's height. Capped like the lesson header.
        .dynamicTypeSize(...Self.headerSizeCap)
    }

    /// The largest text size the fixed header grows to (the lesson
    /// header's cap, `CurriculumLessonView`).
    static let headerSizeCap = DynamicTypeSize.accessibility2

    @ViewBuilder private var content: some View {
        #if os(macOS)
        // Night Studio (SPEC.md §5.5): the same model, phases and keys.
        NightUnitTestContent(model: model, focusedQuestion: $focusedQuestion,
                             reportedMastery: $reportedMastery, nextStep: passNextStep,
                             onMastered: onMastered, onNext: onNext, onExit: onExit)
        #else
        switch model.phase {
        case .quiz: quizPhase
        case .defense: defensePhase
        case .result: resultPhase
        case .support: supportPhase
        }
        #endif
    }

    // MARK: - Support phase

    /// The written answer read as a crisis: support resources instead of a
    /// result. The header's Done and this view's button both leave the test.
    private var supportPhase: some View {
        CrisisSupportView(closeTitle: "Back to your path", onClose: onExit)
    }

    // MARK: - Quiz phase

    private var quizPhase: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.lg) {
            Text("Answer all \(model.mcqTotal) questions, then submit. You need \(model.mcqCorrectNeeded) of \(model.mcqTotal) correct to move on.")
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Array(model.questions.enumerated()), id: \.element.id) { index, question in
                questionCard(index: index, question: question)
            }

            if model.quizSubmitted {
                VStack(spacing: BrandSpacing.sm) {
                    Text("You got \(model.mcqScore) of \(model.mcqTotal) correct.")
                        .font(BrandFont.bodyEmphasized)
                        .foregroundStyle(BrandColor.text)
                    primaryButton(model.mcqPassed ? "Continue to the written question" : "See results",
                                  submitsWithCommandReturn: true) {
                        model.continueAfterQuiz()
                    }
                }
            } else {
                primaryButton(model.submitTitle, enabled: model.allAnswered, submitsWithCommandReturn: true) {
                    model.submitQuiz()
                }
            }
        }
        .onChange(of: model.quizSubmitted) { _, submitted in
            if submitted, let line = model.scoreAnnouncement { announce(line) }
        }
    }

    private func questionCard(index: Int, question: UnitTestQuestion) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            // An eyebrow like 'WRITTEN DEFENSE': caps carry the tracking.
            Text("Question \(index + 1) of \(model.mcqTotal)")
                .font(BrandFont.caption)
                .textCase(.uppercase)
                .tracking(1.2)
                .foregroundStyle(BrandColor.textSecondary)
            Text(question.q)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(question.options.indices, id: \.self) { i in
                UnitTestOptionRow(state: model.optionState(for: question, index: i)) {
                    model.select(UnitTestViewModel.optionLetter(i), for: question.id)
                }
            }

            if model.quizSubmitted {
                Text(question.explanation)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .padding(BrandSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BrandColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: BrandRadius.md))
        .id(question.id)
    }

    // MARK: - Defense phase

    private var defensePhase: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            Text("WRITTEN DEFENSE")
                .font(BrandFont.caption)
                .tracking(1.2)
                .foregroundStyle(BrandColor.accentText)
            Text("Nice — \(model.mcqScore)/\(model.mcqTotal) on the quiz. One written question left, graded by Mercurius.")
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(model.test.defensePrompt)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(BrandSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BrandColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: BrandRadius.md))

            TextEditor(text: Binding(get: { model.defenseAnswer }, set: { model.defenseAnswer = $0 }))
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 160)
                // An empty editor says what goes in it; VoiceOver hears a
                // name instead of "text view" (AUD-22).
                .overlay(alignment: .topLeading) {
                    if model.defenseAnswer.isEmpty {
                        Text("Type your answer here…")
                            .font(BrandFont.body)
                            .foregroundStyle(BrandColor.textSecondary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Your written answer")
                .padding(BrandSpacing.sm)
                .background(BrandColor.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: BrandRadius.md))
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.md)
                        .stroke(BrandColor.border, lineWidth: 1)
                )
                .disabled(model.isGrading)

            if let note = model.defenseLengthNote {
                Text(note)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.errorText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let error = model.defenseError {
                Text(error)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.errorText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // One button throughout: while grading it holds the spinner and
            // the status, dimmed, so VoiceOver focus has somewhere to stay
            // instead of being dropped with a removed button.
            primaryButton(model.isGrading ? UnitTestViewModel.gradingStatus : "Submit for grading",
                          enabled: model.canSubmitDefense, busy: model.isGrading,
                          submitsWithCommandReturn: true) {
                Task { await model.submitDefense() }
            }
        }
        // Grading's start and a failed grade are spoken; a grade speaks on
        // the result screen, crisis support on its own.
        .onChange(of: model.isGrading) { old, new in
            if let line = UnitTestViewModel.gradingAnnouncement(wasGrading: old, isGrading: new) { announce(line) }
        }
        .onChange(of: model.defenseError) { old, new in
            if let line = UnitTestViewModel.defenseErrorAnnouncement(old: old, new: new) { announce(line) }
        }
    }

    // MARK: - Result phase

    private var resultPhase: some View {
        let passed = model.overallPassed
        return VStack(spacing: BrandSpacing.lg) {
            if passed {
                // Mastery gets its Merc moment (AUD-22).
                MercMascot(.celebrate, size: 120)
                    .padding(.top, BrandSpacing.md)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "arrow.counterclockwise.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(BrandColor.accentText)
                    .padding(.top, BrandSpacing.md)
                    .accessibilityHidden(true)
            }

            // Centred line by line: at the largest sizes the title wraps
            // ("Unit / mastered"), and a wrapped Text otherwise lines up on
            // its leading edge under the centred mascot.
            Text(passed ? "Unit mastered" : "Almost there")
                .font(BrandFont.title)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: BrandSpacing.sm) {
                resultRow(label: "Quiz", detail: "\(model.mcqScore)/\(model.mcqTotal)", ok: model.mcqPassed)
                if let defense = model.defenseResult {
                    resultRow(label: "Written defense", detail: "Grade \(defense.grade)", ok: defense.pass)
                    // The grader's note on the written answer, under its row.
                    if !defense.feedback.isEmpty {
                        Text(defense.feedback)
                            .font(BrandFont.body)
                            .foregroundStyle(BrandColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    resultRow(label: "Written defense", detail: "Not reached", ok: false)
                }
            }
            .padding(BrandSpacing.md)
            .frame(maxWidth: .infinity)
            .background(BrandColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: BrandRadius.md))

            if passed, let masteryAccessory {
                masteryAccessory
            }

            if passed {
                Text("You've shown real command of \(model.unit.title). This unit is now marked mastered.")
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let step = passNextStep, let onNext {
                    // The pass leads on: the next unit's lesson, named.
                    Text(step.caption)
                        .font(BrandFont.bodyEmphasized)
                        .foregroundStyle(BrandColor.text)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    primaryButton(step.label) { onNext() }
                    textButton("Done") { onExit() }
                } else {
                    primaryButton("Done") { onExit() }
                }
            } else {
                Text(model.mcqPassed
                     ? "Your written answer needs more depth. Revisit the unit and try the test again."
                     : model.quizFailedLine)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.mcqPassed, !model.quizFailedLessons.isEmpty {
                    revisitList(model.quizFailedLessons)
                }
                if model.offersRetake {
                    primaryButton("Retake test") { model.retake() }
                }
                textButton("Done") { onExit() }
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            // Fire the mastery callback exactly once when the student passes.
            if model.overallPassed && !reportedMastery {
                reportedMastery = true
                onMastered(model.unit.id)
            }
            if let line = model.resultAnnouncement { announce(line) }
        }
    }

    /// The lessons a failed quiz points back to, one per row, under the
    /// lead line ("Revisit these lessons, then retake the check:").
    private func revisitList(_ lessons: [String]) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            ForEach(lessons, id: \.self) { lesson in
                HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.sm) {
                    Image(systemName: "book.closed")
                        .foregroundStyle(BrandColor.accentText)
                        .accessibilityHidden(true)
                    Text(lesson)
                        .font(BrandFont.bodyEmphasized)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(BrandSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BrandColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: BrandRadius.md))
    }

    private func resultRow(label: String, detail: String, ok: Bool) -> some View {
        Group {
            if Self.stacksResultRows(at: dynamicTypeSize) {
                stackedResultRow(label: label, detail: detail, ok: ok)
            } else {
                // Side by side while it fits; stacked once it doesn't.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: BrandSpacing.sm) {
                        resultMark(ok)
                        Text(label)
                            .font(BrandFont.body)
                            .foregroundStyle(BrandColor.text)
                        Spacer(minLength: BrandSpacing.sm)
                        Text(detail)
                            .font(BrandFont.body)
                            .foregroundStyle(BrandColor.textSecondary)
                    }
                    stackedResultRow(label: label, detail: detail, ok: ok)
                }
            }
        }
        // "Quiz, 4/5, passed": the mark's meaning in words, not colour.
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label), \(detail), \(ok ? "passed" : "not passed")")
    }

    /// The mark and label on one line, the value on its own line under
    /// them, every line left to wrap between words.
    private func stackedResultRow(label: String, detail: String, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.sm) {
                resultMark(ok)
                Text(label)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(detail)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func resultMark(_ ok: Bool) -> some View {
        Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
            .foregroundStyle(ok ? BrandColor.successText : BrandColor.errorText)
    }

    // MARK: - Shared

    /// Enabled: white on indigo. Not yet enabled: readable secondary text
    /// on a quiet card, not the whole button faded to half (AUD-22).
    /// `submitsWithCommandReturn`: on the Mac, ⌘Return presses it (the
    /// quiz's submit, the written answer's submit).
    /// `busy`: a spinner before the title (the written answer being graded).
    private func primaryButton(_ title: String, enabled: Bool = true, busy: Bool = false,
                               submitsWithCommandReturn: Bool = false,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: BrandSpacing.sm) {
                if busy {
                    ProgressView()
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(enabled ? Color.white : BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, BrandSpacing.md)
            .padding(.vertical, BrandSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(enabled ? BrandColor.accent : BrandColor.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: BrandRadius.md))
            .overlay(
                RoundedRectangle(cornerRadius: BrandRadius.md)
                    .stroke(enabled ? Color.clear : BrandColor.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    /// The quiet way out under a primary button.
    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.accentText)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func announce(_ line: String) {
        AccessibilityNotification.Announcement(line).post()
    }
}
