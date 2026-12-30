import SwiftUI
import DesignSystem

struct ActivityStepView: View {
    let model: LessonPlayerModel
    let step: LessonStep
    let activity: Activity
    /// This step's own record, not the model's current one: while a step
    /// fades out, the model has already moved on (see `StepTransition`).
    let record: StepRecord
    var headingFocused: AccessibilityFocusState<Bool>.Binding
    /// Brings the feedback into view; called as the panel starts to appear.
    var scrollToFeedback: () -> Void = {}
    /// Called as a row takes a line more than it had when that happened.
    var answersGrew: () -> Void = {}
    var scrollToHint: () -> Void = {}
    /// The result, for the foot of a white page.
    @Binding var dock: FeedbackDock?
    let screenHeight: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.brandLook) private var look
    /// The submission whose result has fully played. A step that opens on a
    /// result (a resumed attempt) shows it as it is.
    @State private var settledIndex: Int?
    @State private var playing: (index: Int, reveal: FeedbackReveal)?
    @State private var playTask: Task<Void, Never>?
    /// After Try again, while the options ease back to neutral.
    @State private var easingBack = false
    /// Hints already showing when the step opened don't animate in.
    @State private var hintsAtOpen: Int
    /// After Try again, the last result's panel stays in the layout while it
    /// fades out, so nothing slides under it; then it leaves and the hint
    /// appears. The index is the submission whose panel has gone.
    @State private var dismissedPanelIndex: Int?
    @State private var leavingPanelOpacity: Double = 1
    @State private var popTick = 0
    @State private var pulseTick = 0
    @State private var shakeTick = 0
    @State private var successTick = 0
    @State private var warningTick = 0
    /// The hint they asked for, by its number, until they answer. Hints that
    /// come by themselves after a miss are only the list.
    @State private var askedHint: Int?
    @Environment(\.playerHandoff) private var handoff
    @AccessibilityFocusState private var hintFocused: Bool

    init(model: LessonPlayerModel, step: LessonStep, activity: Activity, record: StepRecord,
         headingFocused: AccessibilityFocusState<Bool>.Binding, scrollToFeedback: @escaping () -> Void = {},
         answersGrew: @escaping () -> Void = {}, scrollToHint: @escaping () -> Void = {}, dock: Binding<FeedbackDock?> = .constant(nil), screenHeight: CGFloat = 844) {
        self.model = model
        self.step = step
        self.activity = activity
        self.record = record
        self.headingFocused = headingFocused
        self.scrollToFeedback = scrollToFeedback
        self.answersGrew = answersGrew
        self.scrollToHint = scrollToHint
        _dock = dock
        self.screenHeight = screenHeight
        // A result still being checked hasn't been shown: when it arrives,
        // it plays (and scrolls) like any other.
        _settledIndex = State(initialValue: record.lastSubmission?.status == .pending ? nil : record.lastSubmission?.index)
        _hintsAtOpen = State(initialValue: record.hintsShown)
        _dismissedPanelIndex = State(initialValue: record.phase == .viewing ? record.lastSubmission?.index : nil)
    }

    /// Try again has just been tapped and the old panel is still fading.
    private var leavingPanel: Submission? {
        guard choreographed, record.phase == .viewing, let last = record.lastSubmission,
              last.index != dismissedPanelIndex else { return nil }
        return last
    }

    private var showsHintChip: Bool {
        record.phase == .viewing && leavingPanel == nil && record.hintsShown < activity.hints.count
    }

    /// Every activity plays its result (`FeedbackChoreography`): choice and
    /// claim steps animate the options first; written answers and practice
    /// replies bring in the panel when the result arrives.
    private var choreographed: Bool { true }

    private var reveal: FeedbackReveal {
        guard choreographed else { return .settled }
        return FeedbackReveal.display(record: record, settledIndex: settledIndex,
                                      playing: playing.map { ($0.index, $0.reveal) })
    }

    private var optionMotion: OptionMotion {
        OptionMotion(reveal: reveal, popTick: popTick, pulseTick: pulseTick, shakeTick: shakeTick,
                     interactive: playing == nil && !easingBack)
    }

    /// A key that changes when a new objective result needs playing.
    private var pendingResult: Int? {
        guard choreographed, record.phase == .feedback || record.phase == .done,
              let last = record.lastSubmission, last.index != settledIndex, last.status != .pending else { return nil }
        return last.index
    }

    /// Where this result's words go.
    private var place: FeedbackPlace {
        .of(isWhite: look == .white, hasHugeText: dynamicTypeSize.isAccessibilitySize, screenHeight: screenHeight,
            status: record.lastSubmission?.status)
    }

    private var result: FeedbackDock? {
        FeedbackDock(step: step, current: model.step.id, record: record, place: place, isShown: reveal.panel, isAnimated: playing != nil)
    }

    @ViewBuilder private var parts: some View {
        #if os(iOS)
        if look == .white { whiteParts } else { classicParts }
        #else
        classicParts
        #endif
    }

    #if os(iOS)
    private var whiteParts: some View {
        VStack(alignment: .leading, spacing: LessonColumn.white.spacing) {
            if PlayerCast.owner(lessonId: model.content.lessonId, step: step) == .mina {
                HelperRow(member: .mina, cue: minaCue, isResting: solHasIt)
            }
            if let scenario = activity.scenario { MaterialCard(material: scenario) }
            if let evidence = activity.evidence { MaterialCard(material: evidence, emphasis: true) }
            Text(activity.prompt)
                .brandType(.question)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused(headingFocused)
            VStack(spacing: 0) {
                answers
                // What the page scrolls to under a result: a little air below
                // the last row, or the two touch.
                Color.clear.frame(height: BrandSpacing.md).id(FeedbackPlace.dock.scrollTarget)
            }
            .padding(.bottom, -BrandSpacing.md)
            if record.hintsShown > 0, leavingPanel == nil {
                VStack(spacing: 0) {
                    HintCard(hints: Array(activity.hints.prefix(record.hintsShown)), asked: askedHint, isResting: !solHasIt,
                             newestFocused: $hintFocused)
                    // The page's own gap comes into view with it: on the
                    // button bar's edge the card looks cut.
                    Color.clear.frame(height: LessonColumn.white.spacing).id(HintList.scrollID)
                }
                .padding(.bottom, -LessonColumn.white.spacing)
                .haptic(.lightImpact, trigger: record.hintsShown) { old, new in new > old }
            }
            if place == .page { panel(rises: record.lastSubmission?.status != .ungraded(.support)) }
            depth
        }
    }
    #endif

    private var classicParts: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.lg) {
            if PlayerCast.owner(lessonId: model.content.lessonId, step: step) == .mina {
                HelperRow(member: .mina, cue: minaCue, isResting: solHasIt)
            }
            if let scenario = activity.scenario { MaterialCard(material: scenario) }
            if let evidence = activity.evidence { MaterialCard(material: evidence, emphasis: true) }
            Text(activity.prompt)
                .font(BrandFont.body.weight(.semibold))
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused(headingFocused)

            answers

            if let askedHint, leavingPanel == nil {
                // Up and to the left of the hint, where his glint falls on it.
                HelperRow(member: .sol, cue: .act, isResting: !solHasIt, play: askedHint)
                    .padding(.bottom, -BrandSpacing.sm)
            }
            if record.hintsShown > 0, leavingPanel == nil {
                HintList(hints: Array(activity.hints.prefix(record.hintsShown)), animateFrom: hintsAtOpen, newestFocused: $hintFocused)
                    .id(HintList.scrollID)
                    .haptic(.lightImpact, trigger: record.hintsShown) { old, new in new > old }
            }
            panel()
            depth
        }
    }

    @ViewBuilder private var answers: some View {
        switch activity.kind {
        case .choice(let choice):
            ChoiceList(model: model, choice: choice, record: record, motion: optionMotion)
                .animation(easeBackAnimation, value: record.phase == .viewing)
        case .claimSelection(let selection):
            ClaimSelectionView(model: model, selection: selection, record: record, motion: optionMotion)
                .animation(easeBackAnimation, value: record.phase == .viewing)
        case .shortResponse(let response):
            ShortResponseView(model: model, record: record, maxCharacters: response.maxCharacters, placeholder: response.placeholder)
        case .practice(let practice):
            PracticeView(model: model, practice: practice, record: record)
        }
    }

    /// The result in the page.
    @ViewBuilder private func panel(rises: Bool = true) -> some View {
        if record.phase == .feedback || record.phase == .done, let last = record.lastSubmission, reveal.panel {
            FeedbackPanel(activity: activity, submission: last, revealed: record.revealed)
                // Joins the layout at once (so the scroll can reach it and
                // nothing glides through it), then fades and rises itself.
                .modifier(Arrival(animated: playing != nil && rises, rise: reduceMotion ? 0 : FeedbackChoreography.panelRise,
                                  animation: panelAnimation))
        }
        if let leaving = leavingPanel {
            FeedbackPanel(activity: activity, submission: leaving, revealed: false)
                .opacity(leavingPanelOpacity)
                .transition(.identity)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var depth: some View {
        if showsHintChip || !step.depth.isEmpty || model.canAskMerc {
            DepthSection(model: model, step: step, record: record,
                         onShowHint: showsHintChip ? { showHint() } : nil)
        }
    }

    var body: some View {
        parts
        .onChange(of: result, initial: true) { _, result in dock = result }
        .haptic(.success, trigger: successTick)
        .haptic(.warning, trigger: warningTick)
        .onChange(of: askedHint) { _, asked in
            // Sol stands over it: on a small screen that pushed it out.
            if asked != nil { scrollToHint() }
        }
        .onChange(of: playing?.reveal.panel == true) { _, shown in
            if shown { scrollToFeedback() }
        }
        .onChange(of: playing?.reveal.answer == true) { _, shown in
            if shown { answersGrew() }
        }
        .onChange(of: pendingResult) { _, index in
            if let index { play(index) }
        }
        .onChange(of: record.phase) { _, phase in
            // Retry after "Not graded yet" re-checks the same submission: let
            // its next result play too.
            if phase == .awaitingGrade { playTask?.cancel(); playing = nil; settledIndex = nil; return }
            guard choreographed, phase == .viewing else { return }
            // Theirs again. His row is already gone with the old result, so
            // nothing moves; the hint stays.
            askedHint = nil
            // Try again (possibly mid-sequence): stop the sequence, settle,
            // and ignore taps while the options ease back.
            playTask?.cancel()
            playing = nil
            let index = record.lastSubmission?.index
            settledIndex = index
            easingBack = true
            withAnimation(Motion.resolved(.easeOut(duration: Motion.Duration.fast), reduceMotion: reduceMotion, fallback: .fade)) {
                leavingPanelOpacity = 0
            }
            playTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(Motion.Duration.fast))
                guard !Task.isCancelled else { return }
                // The panel is gone: let the layout close up and the hint in.
                withAnimation(colorAnimation) { dismissedPanelIndex = index }
                leavingPanelOpacity = 1
                try? await Task.sleep(for: .seconds(Motion.Duration.standard - Motion.Duration.fast))
                guard !Task.isCancelled else { return }
                easingBack = false
            }
        }
        .onDisappear { playTask?.cancel() }
    }

    // MARK: Who helps

    private func showHint() {
        let before = record.hintsShown, isHere = askedHint != nil
        model.send(.showHint)
        askedHint = before + 1
        // Another hint while he stands there: he doesn't come in twice.
        guard !isHere, let handoff else { return }
        let host = PlayerCast.owner(lessonId: model.content.lessonId, step: step)
        let plan = handoff.bringSol(beside: host, isQuiet: model.broughtUpSupport)
        if plan == .none, handoff.reader.isWhite, handoff.reader.voiceOver { hintFocused = true }
        #if os(iOS)
        // The keyboard would stand in front of a scene over the whole screen.
        if case .scene(let kind) = plan, kind != .short {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        #endif
    }

    /// Sol has the page from the tap on Show a hint until the next answer.
    private var solHasIt: Bool { askedHint != nil && record.phase == .viewing }

    /// Mina goes by what the app has decided and shown, never by the answer.
    private var minaCue: CastCue {
        switch record.phase {
        case .awaitingGrade: return .working
        case .feedback, .done:
            guard reveal.panel, let last = record.lastSubmission else { return .ready }
            switch last.status.verdict {
            case .correct: return .pleased
            case .incorrect: return .kind
            // Partly, or no verdict at all: nothing to be glad or sorry about.
            case .partial, nil: return .ready
            }
        // Once a step, not at every try.
        default: return record.lastSubmission == nil ? .act : .ready
        }
    }

    // MARK: The result sequence

    /// Ease-out, not ease-in-out: the change starts at full speed, so the
    /// answer reacts in the frame it's checked.
    private var colorAnimation: Animation? {
        Motion.resolved(.easeOut(duration: Motion.Duration.standard), reduceMotion: reduceMotion, fallback: .fade)
    }

    /// Try again: the options ease back to neutral. Only the options: the
    /// rest of the step changes at once, so nothing fades over anything.
    /// (On Check the rows look the same until the result beat, which
    /// animates them itself.)
    private var easeBackAnimation: Animation? { choreographed ? colorAnimation : nil }

    private var panelAnimation: Animation? {
        Motion.resolved(Motion.gentle, reduceMotion: reduceMotion, fallback: .fade)
    }

    private func play(_ index: Int) {
        guard let last = record.lastSubmission, last.index == index, last.status != .pending else { return }
        let outcome: FeedbackChoreography.Outcome
        if activity.isDeterministic, let verdict = last.status.verdict {
            outcome = .init(verdict: verdict, revealed: record.revealed)
        } else {
            outcome = .response(verdict: last.status.verdict)
        }
        playTask?.cancel()
        easingBack = false
        playing = (index, FeedbackReveal())
        let beats = FeedbackChoreography.beats(for: outcome)
        // The first beat lands in the frame Check answer is handled, not
        // after a hop through a task.
        for (at, beat) in beats where at == 0 { apply(beat, outcome: outcome, index: index) }
        playTask = Task { @MainActor in
            var elapsed: TimeInterval = 0
            for (at, beat) in beats where at > 0 {
                if at > elapsed {
                    try? await Task.sleep(for: .seconds(at - elapsed))
                    elapsed = at
                }
                guard !Task.isCancelled, playing?.index == index else { return }
                apply(beat, outcome: outcome, index: index)
            }
        }
    }

    private func apply(_ beat: FeedbackChoreography.Beat, outcome: FeedbackChoreography.Outcome, index: Int) {
        switch beat {
        case .result:
            withAnimation(colorAnimation) { playing?.reveal.apply(.result) }
            if outcome == .correct { successTick += 1 } else { warningTick += 1 }
            // Movement and scale are left out under Reduce Motion.
            if !reduceMotion {
                if outcome == .correct { popTick += 1; pulseTick += 1 } else { shakeTick += 1 }
            }
        case .panel:
            // Not animated: the panel animates its own arrival
            // (`Arrival`); the scroll follows in
            // `onChange(of: playing?.reveal.panel)`, once it's in the layout.
            playing?.reveal.apply(.panel)
            // A written answer's haptic comes with its panel: success when it
            // meets the bar, warning for "not yet", none when nothing was
            // graded (offline, a practice reply).
            if case .response(let verdict?) = outcome {
                if verdict == .correct { successTick += 1 } else { warningTick += 1 }
            }
        case .revealAnswer:
            withAnimation(colorAnimation) { playing?.reveal.apply(.revealAnswer) }
        case .settled:
            settledIndex = index
            playing = nil
        }
    }
}

/// A view's arrival: it takes its place in the layout at once (so a scroll
/// can reach it and nothing glides through it), then fades in from `rise`
/// points lower, after `delay`. One that's already there when its step
/// opens (a resumed step, a settled result) just shows.
struct Arrival: ViewModifier {
    let animated: Bool
    let rise: CGFloat
    let animation: Animation?
    var delay: TimeInterval = 0
    @State private var arrived = false

    func body(content: Content) -> some View {
        let shown = arrived || !animated
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : rise)
            .onAppear {
                guard animated else { return }
                withAnimation(animation?.delay(delay)) { arrived = true }
            }
    }
}

extension View {
    /// `Arrival` with the player's defaults: `Motion.gentle`, or a plain fade
    /// with no rise under Reduce Motion.
    func arrival(_ animated: Bool, rise: CGFloat, reduceMotion: Bool, delay: TimeInterval = 0) -> some View {
        modifier(Arrival(animated: animated, rise: reduceMotion ? 0 : rise,
                         animation: Motion.resolved(Motion.gentle, reduceMotion: reduceMotion, fallback: .fade),
                         delay: delay))
    }
}

/// Options press in slightly under the finger (not under Reduce Motion).
struct OptionPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.brandLook) private var look

    func makeBody(configuration: Configuration) -> some View {
        // On white as everything else there (`BrandPressStyle`).
        let isWhite = look == .white
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? (isWhite ? 0.96 : 0.98) : 1)
            .opacity(isWhite && configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(reduceMotion ? nil : isWhite ? .easeOut(duration: Motion.Duration.fast) : Motion.snappy, value: configuration.isPressed)
    }
}

/// What the option rows show of a result while it plays, and the counters
/// that start each row's one-off movement.
struct OptionMotion: Equatable {
    var reveal: FeedbackReveal = .settled
    var popTick = 0
    var pulseTick = 0
    var shakeTick = 0
    var interactive = true

    /// The row state to show: before the result beat, a submitted pick still
    /// looks selected; the revealed answer waits for its own beat.
    func rowState(id: String, draft: Set<String>, submitted: Set<String>?, correct: Set<String>,
                  phase: StepPhase, revealed: Bool) -> RowState {
        guard reveal.result else {
            return LessonPlayer.rowState(id: id, draft: submitted ?? draft, submitted: nil, correct: correct,
                                         phase: .viewing, revealed: false)
        }
        return LessonPlayer.rowState(id: id, draft: draft, submitted: submitted, correct: correct,
                                     phase: phase, revealed: revealed && reveal.answer)
    }
}

// MARK: - Choice

/// Shows the state of one option row, paired with words so color is never the
/// only signal.
enum RowState: Equatable {
    case idle, selected, correctAnswer, yourCorrectAnswer, yourWrongAnswer, partOfAnswer

    var value: String? {
        switch self {
        case .idle: return nil
        case .selected: return PlayerCopy.selected
        case .correctAnswer: return PlayerCopy.correctAnswer
        case .yourCorrectAnswer: return PlayerCopy.yourCorrectAnswer
        case .yourWrongAnswer: return PlayerCopy.yourWrongAnswer
        case .partOfAnswer: return PlayerCopy.yourCorrectAnswer
        }
    }
}

/// Row states once an answer is graded. The right answer is marked only when
/// it's right, or once it has been revealed.
func rowState(id: String, draft: Set<String>, submitted: Set<String>?, correct: Set<String>,
              phase: StepPhase, revealed: Bool) -> RowState {
    guard phase == .feedback || phase == .done, let submitted else {
        return draft.contains(id) ? .selected : .idle
    }
    let picked = submitted.contains(id)
    let isRight = correct.contains(id)
    let answerShown = revealed || submitted == correct
    switch (picked, isRight) {
    case (true, true): return .yourCorrectAnswer
    case (true, false): return .yourWrongAnswer
    case (false, true): return answerShown ? .correctAnswer : .idle
    case (false, false): return .idle
    }
}

struct ChoiceList: View {
    let model: LessonPlayerModel
    let choice: ChoiceActivity
    let record: StepRecord
    var motion = OptionMotion()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A pick settles on a quick spring, with a selection tick.
    private func select(_ action: PlayerAction) {
        withAnimation(Motion.resolved(Motion.snappy, reduceMotion: reduceMotion, fallback: .fade)) { model.send(action) }
    }

    var body: some View {
        let draft: Set<String> = { if case .options(let s)? = record.draft { return s }; return [] }()
        let submitted: Set<String>? = { if case .options(let s)? = record.lastSubmission?.response { return s }; return nil }()
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            if choice.selection == .multiple {
                Text(PlayerCopy.chooseAll)
                    .brandType(.label, night: BrandFont.caption)
                    .foregroundStyle(BrandColor.label)
            }
            ForEach(Array(choice.options.enumerated()), id: \.element.id) { index, option in
                let state = motion.rowState(id: option.id, draft: draft, submitted: submitted, correct: choice.correct,
                                            phase: record.phase, revealed: record.revealed)
                OptionRow(
                    letter: PlayerCopy.letter(index),
                    text: option.text,
                    state: state,
                    multiple: choice.selection == .multiple,
                    enabled: record.phase == .viewing && motion.interactive,
                    motion: motion
                ) { select(.choose(option.id)) }
                .accessibilityIdentifier("player.option.\(option.id)")
            }
        }
    }
}

struct OptionRow: View {
    let letter: String
    let text: String
    let state: RowState
    let multiple: Bool
    let enabled: Bool
    var motion = OptionMotion()
    let action: () -> Void

    /// Your right pick pops its checkmark and pulses; your wrong pick shakes.
    /// (The counters only move on a result beat, and not under Reduce Motion.)
    private var pops: Bool { state == .yourCorrectAnswer || state == .partOfAnswer }
    private var shakes: Bool { state == .yourWrongAnswer }

    @Environment(\.brandLook) private var look
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The letter's place, which the check or the cross takes over: the same
    /// width for both, so no answer wraps again when it is graded.
    @ScaledMetric(relativeTo: .body) private var slot: CGFloat = 22

    /// What stands before the words on white.
    enum Mark: Equatable {
        case letter
        case icon(String)
    }

    static func mark(_ state: RowState, multiple: Bool) -> Mark {
        switch state {
        case .idle, .selected: multiple ? .icon(icon(state, multiple: true)) : .letter
        default: .icon(icon(state, multiple: multiple))
        }
    }

    var body: some View {
        Button(action: action) {
            #if os(iOS)
            if look == .white { whiteLabel } else { classicLabel }
            #else
            classicLabel
            #endif
        }
        .buttonStyle(OptionPressStyle())
        .haptic(.selection, trigger: state == .selected) { old, new in !old && new }
        .keyframeAnimator(initialValue: CGFloat(1), trigger: motion.pulseTick) { content, scale in
            content.scaleEffect(pops ? scale : 1)
        } keyframes: { _ in
            CubicKeyframe(FeedbackChoreography.pulseScale, duration: 0.14)
            CubicKeyframe(1, duration: 0.2)
        }
        .keyframeAnimator(initialValue: CGFloat(0), trigger: motion.shakeTick) { content, x in
            content.offset(x: shakes ? x : 0)
        } keyframes: { _ in
            let d = FeedbackChoreography.shakeDistance
            let step = FeedbackChoreography.shakeDuration / Double(FeedbackChoreography.shakeOscillations * 2 + 1)
            KeyframeTrack {
                for i in 0..<(FeedbackChoreography.shakeOscillations * 2) {
                    LinearKeyframe(i.isMultiple(of: 2) ? d : -d, duration: step)
                }
                LinearKeyframe(0, duration: step)
            }
        }
        // Not `.disabled`: that dims the text, and an answered row (yours,
        // or the right one) must stay fully readable.
        .allowsHitTesting(enabled)
        .accessibilityRemoveTraits(enabled ? [] : .isButton)
        .accessibilityLabel("\(PlayerCopy.option) \(letter): \(text)")
        .accessibilityValue(state.value ?? "")
        .accessibilityAddTraits(state == .selected ? .isSelected : [])
    }

    #if os(iOS)
    private var whiteLabel: some View {
        let shape = RoundedRectangle(cornerRadius: BrandRadius.answer, style: .continuous)
        // Beside very large words the slot would break them in the middle.
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            // The words 28 from the letter, as in the unit check's rows.
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
        return row {
            // One view for both, so that the check pops as it takes the place.
            popping(ZStack(alignment: .leading) {
                switch Self.mark(state, multiple: multiple) {
                case .letter:
                    Text(letter).foregroundStyle(state == .selected ? BrandColor.accentText : BrandColor.label)
                case .icon(let name):
                    Image(systemName: name).foregroundStyle(tint)
                }
            })
            .brandType(.button)
            .frame(width: slot, alignment: .leading)
            .accessibilityHidden(true)
            words { $0.brandType(.answer) }
        }
        .padding(.vertical, 13)
        .padding(.horizontal, BrandSpacing.lg)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background(background, in: shape)
        .overlay(shape.strokeBorder(state == .selected ? BrandColor.accentText : stroke, lineWidth: state == .idle ? 1 : 1.5))
        .contentShape(shape)
    }
    #endif

    private var classicLabel: some View {
        HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.sm) {
            popping(Image(systemName: Self.icon(state, multiple: multiple))
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(tint))
                .accessibilityHidden(true)
            words { $0.font(BrandFont.body) }
            Spacer(minLength: 0)
        }
        .padding(.vertical, BrandSpacing.md)
        .padding(.horizontal, BrandSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous)
                .stroke(stroke, lineWidth: state == .idle ? 1 : 2)
        )
        .contentShape(Rectangle())
    }

    /// Your right pick's checkmark comes in small and springs to size.
    private func popping(_ mark: some View) -> some View {
        mark.keyframeAnimator(initialValue: CGFloat(1), trigger: motion.popTick) { content, scale in
            content.scaleEffect(pops ? scale : 1)
        } keyframes: { _ in
            MoveKeyframe(FeedbackChoreography.checkmarkStartScale)
            SpringKeyframe(1, duration: Motion.Duration.standard, spring: Spring(duration: Motion.Duration.standard, bounce: 0.15))
        }
    }

    /// The answer, and once it is graded what it was, in words.
    private func words(style: (Text) -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            style(Text(text))
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if let word = statusWord {
                Text(word)
                    .font(BrandFont.caption.weight(.semibold))
                    .foregroundStyle(tint)
            }
        }
    }

    private var statusWord: String? {
        switch state {
        case .idle, .selected: return nil
        default: return state.value
        }
    }

    static func icon(_ state: RowState, multiple: Bool) -> String {
        switch state {
        case .idle: return multiple ? "square" : "circle"
        case .selected: return multiple ? "checkmark.square.fill" : "largecircle.fill.circle"
        case .correctAnswer, .yourCorrectAnswer, .partOfAnswer: return "checkmark.circle.fill"
        case .yourWrongAnswer: return "xmark.circle.fill"
        }
    }

    private var tint: Color {
        switch state {
        case .idle: return BrandColor.textSecondary
        case .selected: return BrandColor.accentText
        case .correctAnswer, .yourCorrectAnswer, .partOfAnswer: return BrandColor.successText
        case .yourWrongAnswer: return BrandColor.errorText
        }
    }

    private var stroke: Color {
        switch state {
        case .idle: return BrandColor.controlEdge
        case .selected: return BrandColor.accent
        case .correctAnswer, .yourCorrectAnswer, .partOfAnswer: return BrandColor.success
        case .yourWrongAnswer: return BrandColor.error
        }
    }

    private var background: Color {
        switch state {
        case .idle: return BrandColor.surface
        case .selected: return BrandColor.accentWash(0.12)
        case .correctAnswer, .yourCorrectAnswer, .partOfAnswer: return BrandColor.successWash(0.12)
        case .yourWrongAnswer: return BrandColor.errorWash(0.12)
        }
    }
}

// MARK: - Claim selection

/// The passage reads as continuous text (claims underlined), and the claims
/// are also listed as rows to choose from: the list is the way to select, so
/// it works the same with VoiceOver, Switch Control and large text.
struct ClaimSelectionView: View {
    let model: LessonPlayerModel
    let selection: ClaimSelectionActivity
    let record: StepRecord
    var motion = OptionMotion()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A pick settles on a quick spring, with a selection tick.
    private func select(_ action: PlayerAction) {
        withAnimation(Motion.resolved(Motion.snappy, reduceMotion: reduceMotion, fallback: .fade)) { model.send(action) }
    }

    var body: some View {
        let draft: Set<String> = { if case .claims(let s)? = record.draft { return s }; return [] }()
        let submitted: Set<String>? = { if case .claims(let s)? = record.lastSubmission?.response { return s }; return nil }()
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Text(PlayerCopy.chooseClaim)
                .brandType(.label, night: BrandFont.caption)
                .foregroundStyle(BrandColor.label)
            ForEach(Array(selection.claims.enumerated()), id: \.offset) { index, segment in
                let id = segment.claimId ?? ""
                OptionRow(
                    letter: PlayerCopy.letter(index),
                    text: "“\(segment.text)”",
                    state: motion.rowState(id: id, draft: draft, submitted: submitted, correct: selection.correct,
                                           phase: record.phase, revealed: record.revealed),
                    multiple: selection.selection == .multiple,
                    enabled: record.phase == .viewing && motion.interactive,
                    motion: motion
                ) { select(.toggleClaim(id)) }
                .accessibilityIdentifier("player.claim.\(id)")
            }
        }
    }
}

// MARK: - Hints and feedback

struct HintList: View {
    static let scrollID = "hints"
    let hints: [String]
    /// Hints from this index on arrived during the step and ease in.
    var animateFrom = Int.max
    var newestFocused: AccessibilityFocusState<Bool>.Binding
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            ForEach(Array(hints.enumerated()), id: \.offset) { index, hint in
                line(hint, isNewest: index == hints.count - 1)
                    .arrival(index >= animateFrom, rise: 8, reduceMotion: reduceMotion)
            }
        }
        .padding(BrandSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous))
        // An edge on white only, where the card and the page are one colour.
        .overlay(RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous).strokeBorder(BrandColor.accentEdge(0, isControl: false), lineWidth: 1))
    }

    @ViewBuilder private func line(_ hint: String, isNewest: Bool) -> some View {
        let label = Label(hint, systemImage: "lightbulb")
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("\(PlayerCopy.hint): \(hint)")
        if isNewest { label.accessibilityFocused(newestFocused) } else { label }
    }
}

#if os(iOS)
/// The hints on white, on one card in Sol's colours. He is on it from the tap
/// on Show a hint until the next answer; the words don't wait for him.
struct HintCard: View {
    let hints: [String]
    /// The hint they asked for, by its number. Nil: these came by themselves,
    /// or were there when the step opened.
    let asked: Int?
    let isResting: Bool
    var newestFocused: AccessibilityFocusState<Bool>.Binding
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if let asked, dynamicTypeSize < .accessibility3 {
                HelperFigure(member: .sol, cue: .act, isResting: isResting, play: asked, visible: 64)
            }
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                if asked != nil {
                    CastLabel(.sol)
                        .accessibilityIdentifier("player.helper.sol")
                }
                ForEach(Array(hints.enumerated()), id: \.offset) { index, hint in
                    line(hint, isNewest: index == hints.count - 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .quietCard()
        .brandHelper(.sol)
    }

    @ViewBuilder private func line(_ hint: String, isNewest: Bool) -> some View {
        let words = Group {
            if asked != nil { Text(hint) } else { Label(hint, systemImage: "lightbulb") }
        }
        .brandType(.reading)
        .foregroundStyle(BrandColor.text)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("\(PlayerCopy.hint): \(hint)")
        if isNewest { words.accessibilityFocused(newestFocused) } else { words }
    }
}

/// A result's words over the button (`PlayerFoot`). Long ones scroll in place,
/// so the answers stay in sight.
struct FeedbackWords: View {
    let dock: FeedbackDock
    /// How tall the words may be before they scroll.
    let tallest: CGFloat
    @State private var hasPopped = false
    @ScaledMetric(relativeTo: .title2) private var iconSize: CGFloat = 32
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let look = FeedbackLook(status: dock.submission.status)
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(spacing: BrandSpacing.sm + 2) {
                Image(systemName: look.icon)
                    .font(.system(size: iconSize * 0.84, weight: .medium))
                    .foregroundStyle(look.ink)
                    .frame(width: iconSize, height: iconSize)
                    .scaleEffect(hasPopped || !dock.isAnimated || reduceMotion ? 1 : 0.6)
                    // The title says it. A checkmark symbol is also read as
                    // "selected".
                    .accessibilityHidden(true)
                Text(look.title)
                    .brandType(.question)
                    .foregroundStyle(look.titleInk)
            }
            AtMost(height: tallest) {
                ViewThatFits(in: .vertical) {
                    lines
                    ScrollView { lines }
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollIndicatorsFlash(onAppear: true)
                        .contentMargins(.bottom, Self.fade, for: .scrollContent)
                        // A cut between two lines would look like the end.
                        .mask {
                            VStack(spacing: 0) {
                                Color.black
                                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                            }
                        }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.feedback")
        .frame(maxWidth: LessonColumn.width, alignment: .leading)
        .padding(.horizontal, LessonColumn.white.margin)
        .padding(.top, BrandSpacing.xl)
        // With the button's own margin, 20 over it.
        .padding(.bottom, BrandSpacing.md)
        .frame(maxWidth: .infinity)
        .onAppear { withAnimation(Motion.snappy.delay(0.12)) { hasPopped = true } }
    }

    private static let fade: CGFloat = 24

    private var lines: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            ForEach(FeedbackPanel.lines(dock.activity, dock.submission, revealed: dock.revealed), id: \.self) { line in
                Text(line)
                    .brandType(.reading)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// As tall as its content, up to `height`.
private struct AtMost: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
#endif

struct FeedbackPanel: View {
    let activity: Activity
    let submission: Submission
    let revealed: Bool

    @Environment(\.brandLook) private var brandLook

    var body: some View {
        let look = FeedbackLook(status: submission.status), isWhite = brandLook == .white
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Label {
                Text(look.title).foregroundStyle(isWhite ? look.titleInk : look.tint)
            } icon: {
                Image(systemName: look.icon).foregroundStyle(isWhite ? look.ink : look.tint).accessibilityHidden(true)
            }
            .brandType(.question, night: BrandFont.bodyEmphasized)
            ForEach(Self.lines(activity, submission, revealed: revealed), id: \.self) { line in
                Text(line)
                    .brandType(.reading, night: BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(isWhite ? 18 : BrandSpacing.md + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isWhite ? look.softFill : look.tint.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: isWhite ? BrandRadius.card : BrandRadius.lg, style: .continuous))
        .overlay {
            if !isWhite {
                RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous).stroke(look.tint.opacity(0.6), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.feedback")
    }

    /// The feedback text: the answer-specific line, then any revealed answer,
    /// misconception correction, hint or fallback guidance. Short by design.
    static func lines(_ activity: Activity, _ submission: Submission, revealed: Bool) -> [String] {
        var out: [String] = []
        switch (activity.kind, submission.status) {
        case (.shortResponse, .ungraded(.support)):
            out.append(PlayerCopy.supportShown)
        case (.shortResponse(let sr), .ungraded):
            out.append(sr.fallbackGuidance)
        case (.shortResponse(let sr), .graded(let verdict)):
            if let f = submission.feedback { out.append(f) }
            for id in submission.flags {
                if let flag = sr.rubric.flags.first(where: { $0.id == id }) { out.append(flag.correction) }
            }
            if verdict != .correct, let hint = submission.hint { out.append("\(PlayerCopy.hint): \(hint)") }
            if verdict != .correct, revealed { out.append(PlayerCopy.exemplar(sr.exemplar)) }
        case (.shortResponse, .pending), (.practice, .pending):
            break
        case (.practice(let p), .notGraded):
            if let reply = submission.feedback { out.append(reply) }
            out.append(p.notice)
        case (.practice, .ungraded(.support)):
            out.append(PlayerCopy.supportShown)
        case (.practice(let p), .ungraded):
            out.append(p.fallbackGuidance)
        default:
            if let f = submission.feedback, !f.isEmpty { out.append(f) }
            if revealed, submission.status.verdict != .correct, let answer = revealedAnswer(activity) {
                out.append(answer)
            }
        }
        return out
    }

    private static func revealedAnswer(_ activity: Activity) -> String? {
        switch activity.kind {
        case .choice(let c):
            let texts = c.options.filter { c.correct.contains($0.id) }.map(\.text)
            return PlayerCopy.revealed(texts.joined(separator: "; "))
        case .claimSelection(let s):
            let texts = s.claims.filter { s.correct.contains($0.claimId ?? "") }.map { "“\($0.text)”" }
            return PlayerCopy.revealed(texts.joined(separator: "; "))
        case .shortResponse, .practice:
            return nil
        }
    }
}

struct FeedbackLook {
    let title: String
    let icon: String
    let tint: Color
    /// The panel on white: a solid soft fill, or grey while there is no
    /// verdict.
    let softFill: Color
    /// The icon and the title on white. A miss is calm there: grey, and its
    /// words say it.
    let ink: Color
    let titleInk: Color

    static func title(for status: GradingStatus) -> String {
        switch status {
        case .graded(.correct): return PlayerCopy.correct
        case .graded(.partial): return PlayerCopy.partly
        case .graded(.incorrect): return PlayerCopy.notQuite
        case .notGraded: return PlayerCopy.mercReplied
        case .pending: return PlayerCopy.checking
        case .ungraded: return PlayerCopy.notGradedYet
        }
    }

    init(status: GradingStatus) {
        switch status {
        case .graded(.correct):
            title = PlayerCopy.correct; icon = "checkmark.circle.fill"; tint = BrandColor.successText
            softFill = BrandColor.successSoft; ink = tint; titleInk = tint
        case .graded(.partial):
            title = PlayerCopy.partly; icon = "circle.lefthalf.filled"; tint = BrandColor.accentText
            softFill = BrandColor.accentSoft; ink = tint; titleInk = tint
        case .graded(.incorrect):
            title = PlayerCopy.notQuite; icon = "arrow.uturn.backward.circle.fill"; tint = BrandColor.errorText
            softFill = BrandColor.surfaceElevated; ink = BrandColor.textSecondary; titleInk = BrandColor.text
        case .notGraded:
            title = PlayerCopy.mercReplied; icon = "bubble.left.fill"; tint = BrandColor.accentText
            softFill = BrandColor.accentSoft; ink = tint; titleInk = tint
        case .pending:
            title = PlayerCopy.checking; icon = "hourglass"; tint = BrandColor.textSecondary
            softFill = BrandColor.surfaceElevated; ink = tint; titleInk = tint
        case .ungraded:
            title = PlayerCopy.notGradedYet; icon = "exclamationmark.circle.fill"; tint = BrandColor.textSecondary
            softFill = BrandColor.surfaceElevated; ink = tint; titleInk = tint
        }
    }
}

// MARK: - Optional depth

struct DepthSection: View {
    let model: LessonPlayerModel
    let step: LessonStep
    let record: StepRecord
    /// The hint chip shares the depth row, so the chips wrap together.
    var onShowHint: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playerHandoff) private var handoff
    /// Cards already open when the step opened don't animate in.
    @State private var openAtStart: Set<String>?

    /// "Why?" explains an activity's answer, so it waits until the answer is
    /// settled (right, shown after misses, or answer-only). Before that, the
    /// step's hints are the help.
    private var whyAvailable: Bool {
        step.activity == nil || model.machine.isResolved(step, record: record)
    }
    private var why: [DepthItem] { whyAvailable ? step.depth.filter { $0.kind == .why } : [] }
    private func shows(_ item: DepthItem) -> Bool { item.kind != .why || whyAvailable }
    private var examples: [DepthItem] { step.depth.filter { $0.kind == .example } }
    private var stages: [DepthItem] {
        step.depth.filter { if case .stage = $0.kind { return true } else { return false } }
    }

    var body: some View {
        let opened = record.depthOpened
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            // What the learner opened sits first, in the order it was
            // authored (Go deeper stages in sequence), above what's left.
            ForEach(step.depth.filter { opened.contains($0.id) && shows($0) }) { item in
                DepthCard(item: item)
                    .arrival(openAtStart.map { !$0.contains(item.id) } ?? false, rise: 8, reduceMotion: reduceMotion)
            }
            FlowLayout(spacing: BrandSpacing.sm) { buttons(opened) }
        }
        .onAppear { if openAtStart == nil { openAtStart = opened } }
        .haptic(.lightImpact, trigger: opened.count) { old, new in new > old }
    }

    @ViewBuilder
    private func buttons(_ opened: Set<String>) -> some View {
        if let onShowHint {
            DepthButton(title: PlayerCopy.showHint, icon: "lightbulb", isHint: true, action: onShowHint)
                .accessibilityIdentifier("player.hint")
                .brandHelper(.sol)
        }
        ForEach(why + examples) { item in
            if !opened.contains(item.id) {
                DepthButton(title: item.title, icon: item.kind == .why ? "questionmark.circle" : "text.quote") {
                    model.send(.openDepth(item.id))
                }
            }
        }
        if let nextStage = stages.first(where: { !opened.contains($0.id) }) {
            DepthButton(title: opened.isDisjoint(with: stages.map(\.id)) ? PlayerCopy.goDeeper : PlayerCopy.goDeeperMore,
                        icon: "arrow.down.right.circle") {
                model.send(.openDepth(nextStage.id))
            }
        }
        if model.canAskMerc {
            DepthButton(title: PlayerCopy.askMerc, icon: "bubble.left.and.text.bubble.right") {
                handoff?.end()
                model.askMerc()
            }
                .accessibilityHint(PlayerCopy.askMercHint)
        }
    }
}

struct DepthButton: View {
    let title: String
    let icon: String
    /// Sol's: on white it has his colours.
    var isHint = false
    let action: () -> Void
    @Environment(\.brandLook) private var look

    var body: some View {
        #if os(iOS)
        if look == .white { whiteBody } else { classicBody }
        #else
        classicBody
        #endif
    }

    #if os(iOS)
    private var whiteBody: some View {
        // Half the usual height, as `WhiteButtonFace`: large words wrap.
        let shape = RoundedRectangle(cornerRadius: 22, style: .circular)
        return Button(action: action) {
            Label(title, systemImage: icon)
                .font(BrandFont.caption.weight(.semibold))
                .foregroundStyle(BrandColor.accentText)
                .padding(.vertical, BrandSpacing.sm)
                .padding(.horizontal, isHint ? 20 : BrandSpacing.lg)
                .frame(minHeight: 44)
                .background(isHint ? BrandColor.accentSoft : BrandColor.surface, in: shape)
                .overlay(shape.strokeBorder(isHint ? BrandColor.accentText : BrandColor.controlEdge, lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(BrandPressStyle())
        // Its press is animated, and a chip that moves as it is let go rode
        // that across the page. Its place changes with its neighbours'.
        .geometryGroup()
    }
    #endif

    private var classicBody: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(BrandFont.roundedCaption)
                .padding(.horizontal, BrandSpacing.md)
                .frame(minHeight: 44)
                .background(BrandColor.surface, in: Capsule())
                .overlay(Capsule().stroke(BrandColor.controlEdge, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .foregroundStyle(BrandColor.accentText)
    }
}

struct DepthCard: View {
    let item: DepthItem
    @Environment(\.brandLook) private var look

    var body: some View {
        let radius = look == .white ? BrandRadius.card : BrandRadius.md
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Text(item.title)
                .brandType(.button, night: BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.accentText)
            Text(item.body)
                .brandType(.reading, night: BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if let origin = item.origin { OriginLabel(origin: origin) }
        }
        .padding(look == .white ? BrandSpacing.lg : BrandSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        // An edge on white only, where the card and the page are one colour.
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(BrandColor.accentEdge(0, isControl: false), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// Lays its children out in rows, wrapping to the next row when one is full
/// (the optional-depth buttons). Each child keeps its natural size, capped
/// at the row width, so large text wraps inside a button instead of clipping.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            if size.width > width {
                size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
            let needed = rows[rows.count - 1].items.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].items.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append((index, size))
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.items.isEmpty }
    }
}
