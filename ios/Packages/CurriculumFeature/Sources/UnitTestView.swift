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
    @Environment(\.brandLook) private var look
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var reportedMastery = false
    @State private var merc = MercMotion(isOffstage: true)
    @FocusState private var isWriting: Bool
    #if os(macOS)
    /// The question the keyboard answers (A–D, 1–4); Tab, ↑ and ↓ move it.
    @FocusState private var focusedQuestion: String?
    @NightSettings private var night
    #endif
    /// What the host shows under a passed result (the certificate card).
    @Environment(\.unitMasteryAccessory) private var masteryAccessory
    private let onMastered: (String) -> Void
    private let onExit: () -> Void

    public init(
        unit: Unit,
        test: UnitTest,
        gradeDefense: @escaping (String) async throws -> UnitTestViewModel.DefenseResult,
        onMastered: @escaping (String) -> Void,
        onExit: @escaping () -> Void
    ) {
        _model = State(initialValue: UnitTestViewModel(unit: unit, test: test, gradeDefense: gradeDefense))
        self.onMastered = onMastered
        self.onExit = onExit
    }

    /// Hosts a model the caller already holds (DEBUG previews drive one to a
    /// given phase).
    public init(
        model: UnitTestViewModel,
        onMastered: @escaping (String) -> Void,
        onExit: @escaping () -> Void
    ) {
        _model = State(initialValue: model)
        self.onMastered = onMastered
        self.onExit = onExit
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
                        page
                            .padding(.horizontal, isWhite ? BrandSpacing.xl : BrandSpacing.lg)
                            .padding(.vertical, isWhite ? BrandSpacing.xl : BrandSpacing.lg)
                            // The Mac's reading column, centred in a wide window.
                            .macReadableColumn()
                            // The white page's.
                            .frame(maxWidth: isWhite ? WhitePathMetrics.columnWidth : nil)
                            .frame(maxWidth: isWhite ? .infinity : nil)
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

    /// The white page. Support keeps its own layout in every look.
    private var isWhite: Bool {
        #if os(iOS)
        look == .white && model.phase != .support
        #else
        false
        #endif
    }

    /// White at the accessibility sizes: the title opens the page and scrolls
    /// away with it, and the header, which can't, keeps to one size (the
    /// lesson header's rule).
    private var titleOpensPage: Bool { isWhite && dynamicTypeSize.isAccessibilitySize }

    @ViewBuilder private var page: some View {
        if titleOpensPage {
            VStack(alignment: .leading, spacing: BrandSpacing.lg) {
                unitTitle
                    .fixedSize(horizontal: false, vertical: true)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    // The header's label says it.
                    .accessibilityHidden(true)
                content
            }
        } else {
            content
        }
    }

    // MARK: - Header

    private var unitTitle: some View {
        Text(model.unit.title)
            .brandType(.question, night: BrandFont.subheading)
            .foregroundStyle(BrandColor.text)
    }

    private var header: some View {
        // Done sits on the title's baseline, as a nav bar lines up its button.
        // On white it is a capsule, and centres on both lines.
        HStack(alignment: isWhite ? .center : .lastTextBaseline, spacing: BrandSpacing.md) {
            // On the support screen the test is set aside: no unit/test
            // title, just the way out, so the hotlines sit higher.
            if model.phase != .support {
                VStack(alignment: .leading, spacing: 4) {
                    let place = "UNIT \(model.unit.number) · UNIT TEST"
                    eyebrow(place)
                        .accessibilityLabel(titleOpensPage ? "\(place), \(model.unit.title)" : place)
                    if !titleOpensPage { unitTitle }
                }
                // One heading for VoiceOver's rotor (AUD-49).
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: BrandSpacing.sm)
            doneButton
                .accessibilityLabel("Done. Exit unit test.")
        }
        .padding(.horizontal, isWhite ? BrandSpacing.xl : BrandSpacing.lg)
        .padding(.top, BrandSpacing.md)
        .padding(.bottom, BrandSpacing.sm)
        .dynamicTypeSize(...(titleOpensPage ? DynamicTypeSize.accessibility2 : .accessibility5))
    }

    @ViewBuilder private var doneButton: some View {
        if isWhite {
            Button { onExit() } label: {
                Text("Done")
                    .font(BrandFont.caption.weight(.semibold))
                    .foregroundStyle(BrandColor.text)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .controlSurface(radius: 22, style: .circular)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BrandPressStyle())
        } else {
            plainDone
        }
    }

    private var plainDone: some View {
        Button { onExit() } label: {
            Text("Done")
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.accentText)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The small line over a title.
    private func eyebrow(_ text: String) -> some View {
        Text(text)
            .brandType(.label, night: BrandFont.caption)
            .tracking(isWhite ? 0 : 1.2)
            .foregroundStyle(isWhite ? BrandColor.label : BrandColor.accentText)
    }

    @ViewBuilder private var content: some View {
        #if os(macOS)
        // Night Studio (SPEC.md §5.5): the same model, phases and keys.
        NightUnitTestContent(model: model, focusedQuestion: $focusedQuestion,
                             reportedMastery: $reportedMastery, onMastered: onMastered, onExit: onExit)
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
        VStack(alignment: .leading, spacing: isWhite ? BrandSpacing.xxl : BrandSpacing.lg) {
            Text("Answer all \(model.mcqTotal) questions, then submit. You need \(model.mcqCorrectNeeded) of \(model.mcqTotal) correct to move on.")
                .brandType(.reading, night: BrandFont.body)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Array(model.questions.enumerated()), id: \.element.id) { index, question in
                questionCard(index: index, question: question)
            }

            if model.quizSubmitted {
                VStack(spacing: isWhite ? BrandSpacing.lg : BrandSpacing.sm) {
                    Text("You got \(model.mcqScore) of \(model.mcqTotal) correct.")
                        .brandType(.button, night: BrandFont.bodyEmphasized)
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
                .brandType(.label, night: BrandFont.caption)
                .textCase(.uppercase)
                .tracking(isWhite ? 0 : 1.2)
                .foregroundStyle(BrandColor.label)
            Text(question.q)
                .brandType(.button, night: BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(question.options.indices, id: \.self) { i in
                UnitTestOptionRow(state: model.optionState(for: question, index: i)) {
                    model.select(UnitTestViewModel.optionLetter(i), for: question.id)
                }
            }

            if model.quizSubmitted {
                explanation(question.explanation)
            }
        }
        // White has no card round a question: its rows have edges.
        .modifier(UnitTestCard(style: .bare))
        .id(question.id)
    }

    @ViewBuilder private func explanation(_ text: String) -> some View {
        let words = Text(text)
            .brandType(.reading, night: BrandFont.body)
            .foregroundStyle(BrandColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        if isWhite {
            words
                .padding(.vertical, 18)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BrandColor.surfaceElevated, in: RoundedRectangle(cornerRadius: BrandRadius.card, style: .continuous))
                .padding(.top, BrandSpacing.xs)
        } else {
            words.padding(.top, 2)
        }
    }

    // MARK: - Defense phase

    private var defensePhase: some View {
        VStack(alignment: .leading, spacing: isWhite ? BrandSpacing.lg : BrandSpacing.md) {
            eyebrow("WRITTEN DEFENSE")
            Text("Nice — \(model.mcqScore)/\(model.mcqTotal) on the quiz. One written question left, graded by Mercurius.")
                .brandType(.reading, night: BrandFont.body)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(model.test.defensePrompt)
                .brandType(.button, night: BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(UnitTestCard(style: .soft))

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
                            .foregroundStyle(BrandColor.placeholder)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Your written answer")
                .padding(BrandSpacing.sm)
                .modifier(AnswerField(isFocused: isWriting))
                .focused($isWriting)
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

            if model.isGrading {
                HStack(spacing: BrandSpacing.sm) {
                    ProgressView()
                    Text("Grading your answer…")
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, BrandSpacing.xs)
            } else {
                primaryButton("Submit for grading", enabled: model.canSubmitDefense, submitsWithCommandReturn: true) {
                    Task { await model.submitDefense() }
                }
            }
        }
    }

    // MARK: - Result phase

    private var resultPhase: some View {
        let passed = model.overallPassed
        return VStack(spacing: BrandSpacing.lg) {
            if passed {
                // Mastery gets its Merc moment (AUD-22).
                MercHero(merc, .milestone)
                    .padding(.top, BrandSpacing.md)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "arrow.counterclockwise.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(BrandColor.accentText)
                    .padding(.top, BrandSpacing.md)
                    .accessibilityHidden(true)
            }

            Text(passed ? "Unit mastered" : "Almost there")
                .brandType(.lessonTitle, night: BrandFont.title)
                .foregroundStyle(BrandColor.text)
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
            .modifier(UnitTestCard(style: .plain))

            if passed, let masteryAccessory {
                masteryAccessory
            }

            if passed {
                Text("You've shown real command of \(model.unit.title). This unit is now marked mastered.")
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                primaryButton("Done") { onExit() }
            } else {
                Text(model.mcqPassed
                     ? "Your written answer needs more depth. Revisit the unit and try the test again."
                     : "Review the unit's lessons, then retake the test when you're ready.")
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if model.offersRetake {
                    primaryButton("Retake test") { model.retake() }
                }
                if isWhite {
                    BrandButton("Done", style: .ghost) { onExit() }
                } else {
                    plainDone
                }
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

    private func resultRow(label: String, detail: String, ok: Bool) -> some View {
        // Large words side by side break into columns of a few letters.
        let isStacked = titleOpensPage
        let words = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: BrandSpacing.sm))
        return HStack(alignment: isStacked ? .firstTextBaseline : .center, spacing: BrandSpacing.sm) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? BrandColor.successText : BrandColor.errorText)
            words {
                Text(label)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                if !isStacked { Spacer() }
                Text(detail)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
            }
        }
        // "Quiz, 4/5, passed": the mark's meaning in words, not colour.
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label), \(detail), \(ok ? "passed" : "not passed")")
    }

    // MARK: - Shared

    /// Enabled: white on indigo. Not yet enabled: readable secondary text
    /// on a quiet card, not the whole button faded to half (AUD-22).
    /// `submitsWithCommandReturn`: on the Mac, ⌘Return presses it (the
    /// quiz's submit, the written answer's submit).
    @ViewBuilder
    private func primaryButton(_ title: String, enabled: Bool = true, submitsWithCommandReturn: Bool = false,
                               action: @escaping () -> Void) -> some View {
        if isWhite {
            BrandButton(title, isEnabled: enabled, action: action)
        } else {
            Button(action: action) {
                Text(title)
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(enabled ? BrandColor.onAccent : BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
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
    }

    private func announce(_ line: String) {
        AccessibilityNotification.Announcement(line).post()
    }
}

/// The unit test's panels: one card at night, and three kinds on white, where
/// a card and the page are one colour.
private struct UnitTestCard: ViewModifier {
    enum Style {
        /// No panel.
        case bare
        /// The host's soft fill.
        case soft
        /// A hairline.
        case plain
    }

    let style: Style

    @Environment(\.brandLook) private var look

    @ViewBuilder func body(content: Content) -> some View {
        #if os(iOS)
        if look == .white { white(content) } else { classic(content) }
        #else
        classic(content)
        #endif
    }

    @ViewBuilder private func white(_ content: Content) -> some View {
        let padded = content.padding(.vertical, 18).padding(.horizontal, 20).frame(maxWidth: .infinity, alignment: .leading)
        switch style {
        case .bare: content.frame(maxWidth: .infinity, alignment: .leading)
        case .soft: padded.quietCard()
        case .plain: padded.hairlineCard()
        }
    }

    private func classic(_ content: Content) -> some View {
        content
            .padding(BrandSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BrandColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: BrandRadius.md))
    }
}

/// Round the written answer.
private struct AnswerField: ViewModifier {
    let isFocused: Bool

    @Environment(\.brandLook) private var look

    @ViewBuilder func body(content: Content) -> some View {
        #if os(iOS)
        if look == .white {
            let shape = RoundedRectangle(cornerRadius: BrandRadius.answer, style: .continuous)
            content
                .background(BrandColor.surface, in: shape)
                .overlay(shape.strokeBorder(isFocused ? BrandColor.accentText : BrandColor.controlEdge,
                                            lineWidth: isFocused ? 1.5 : 1))
        } else {
            classic(content)
        }
        #else
        classic(content)
        #endif
    }

    private func classic(_ content: Content) -> some View {
        content
            .background(BrandColor.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: BrandRadius.md))
            .overlay(
                RoundedRectangle(cornerRadius: BrandRadius.md)
                    .stroke(BrandColor.controlEdge, lineWidth: 1)
            )
    }
}
