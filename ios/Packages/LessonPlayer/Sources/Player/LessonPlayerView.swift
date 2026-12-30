import SwiftUI
import DesignSystem

/// The interactive lesson player: one step at a time, one clear task, one
/// primary action (Check answer, then Continue), short feedback, and a way to
/// leave and come back. Text scrolls at every size; nothing essential is
/// clipped to fit one screen.
public struct LessonPlayerView: View {
    @State private var model: LessonPlayerModel
    /// The step on screen trails `model.step` through a two-phase change.
    @State private var transition: StepTransition
    /// The header's progress, which moves when the incoming step starts.
    @State private var shownProgress: Int
    @State private var leaveTask: Task<Void, Never>?
    @State private var handoff: PlayerHandoff
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.brandLook) private var brandLook
    @Environment(\.scenePhase) private var scenePhase
    @AccessibilityFocusState private var headingFocused: Bool

    public init(model: LessonPlayerModel) {
        _model = State(initialValue: model)
        _transition = State(initialValue: StepTransition(stepId: model.step.id))
        _shownProgress = State(initialValue: model.machine.requiredProgress.done)
        _handoff = State(initialValue: PlayerHandoff(book: model.handoffs))
    }

    /// A screen like the SE's: Mina's row takes one line there, or it pushes
    /// the answers under the button. The whole screen, so that a keyboard or
    /// a banner over the page never changes her row under the student's hand.
    static func isShort(_ height: CGFloat) -> Bool { height < 700 }
    /// A guess until the screen has been measured.
    @State private var screenHeight: CGFloat = 844
    /// The result to show under the page, on white. The step on screen says it.
    @State private var dock: FeedbackDock?
    /// A result is coming whose answers have to be seen over it.
    @State private var wantsAnswers = false
    /// Some of the page is under the header.
    @State private var isScrolled = false
    @State private var party: FinishParty?

    private static let pageSpace = "player.page"

    private var isShort: Bool { Self.isShort(screenHeight) }
    private var column: LessonColumn { .of(brandLook) }

    /// Mina's colours are the page's while a step of hers is on it, and not
    /// before a scene has covered the page she comes to.
    private var helper: CastMember? {
        let isHers = PlayerCast.owner(lessonId: model.content.lessonId, step: shownStep) == .mina
        return isHers && !handoff.hidesStep ? .mina : nil
    }

    private var shownStep: LessonStep {
        model.content.step(id: transition.displayedStepId) ?? model.step
    }

    /// The step on screen is fading out, or gone.
    private var isLeaving: Bool { transition.phase == .leaving && !handoff.keepsOldStep }

    private var reader: PlayerHandoff.Reader {
        .init(voiceOver: voiceOver, reduceMotion: reduceMotion, hasHugeText: dynamicTypeSize.isAccessibilitySize, isWhite: brandLook == .white)
    }

    /// Where the student is in their answering.
    private struct Place: Equatable {
        let stepId: String
        let phase: StepPhase
    }

    public var body: some View {
        page
            .overlay { PlayerHandoffLayer(handoff: handoff, isShort: false) }
            .environment(\.playerHandoff, handoff)
            .onChange(of: reader, initial: true) { _, reader in handoff.reader = reader }
            .onChange(of: handoff.run?.hasBegun == true) { _, begun in
                if begun { handoff.hasBegun() }
            }
            .onChange(of: model.showsCrisisSupport) { _, shows in
                if shows { handoff.end() }
            }
            .onChange(of: Place(stepId: model.step.id, phase: model.record.phase)) { before, now in
                // Answered while a short one plays: the result has the page.
                if before.stepId == now.stepId { handoff.end() }
            }
            .onDisappear { handoff.end() }
    }

    private var page: some View {
        VStack(spacing: 0) {
            PlayerHeader(
                title: model.content.title,
                progress: (shownProgress, model.machine.requiredProgress.total),
                onLeave: model.leave,
                isOverPage: isScrolled
            )
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: column.spacing) {
                        Color.clear.frame(height: 0).id("top")
                            #if os(iOS)
                            .onGeometryChange(for: Bool.self) { [top = column.top] in
                                $0.frame(in: .named(Self.pageSpace)).minY < top - 1
                            } action: { isScrolled = $0 }
                            #endif
                        let step = shownStep
                        StepBody(model: model, step: step, record: model.machine.attempt.record(step.id),
                                 headingFocused: $headingFocused,
                                 scrollToFeedback: { bringFeedback(proxy) },
                                 answersGrew: { keepAnswers(proxy) },
                                 scrollToHint: { scrollToHint(proxy) },
                                 dock: $dock, screenHeight: screenHeight,
                                 onParty: { party = $0 })
                            .opacity(isLeaving || handoff.hidesStep ? 0 : 1)
                            .offset(x: isLeaving ? StepMotion.leaveOffset(reduceMotion) : 0)
                            // The outgoing step's controls would act on the
                            // model's new step.
                            .allowsHitTesting(transition.phase == .shown)
                            // The identity goes OUTSIDE the fade: each step
                            // carries its own opacity, so the outgoing one,
                            // kept briefly while the incoming one animates in,
                            // stays at the zero opacity it left with.
                            .id(step.id)
                            .transition(StepMotion.insertion(reduceMotion))
                        Color.clear.frame(height: 1).id(FeedbackPlace.page.scrollTarget)
                    }
                    .frame(maxWidth: LessonColumn.width, alignment: .leading)
                    .padding(.horizontal, column.margin)
                    .padding(.top, column.top)
                    .padding(.bottom, column.spacing)
                    .frame(maxWidth: .infinity)
                }
                .coordinateSpace(.named(Self.pageSpace))
                .scrollDismissesKeyboard(.interactively)
                #if os(iOS)
                .modifier(KeepsTypedAnswerInView { scroll(proxy, to: ShortResponseView.scrollID) })
                #endif
                .overlay { PlayerHandoffLayer(handoff: handoff, isShort: true) }
                .onChange(of: model.step.id) { _, id in stepChanged(to: id, proxy: proxy) }
                .onChange(of: handoff.keepsOldStep) { _, keeps in
                    if !keeps { finishLeave(generation: transition.generation, proxy: proxy, isCovered: handoff.run != nil) }
                }
                .onChange(of: model.revealRevision) { _, _ in
                    if let text = model.announcement {
                        AccessibilityNotification.Announcement(text).post()
                    }
                    // An answer's feedback scrolls as its panel appears
                    // (`FeedbackChoreography`), not before.
                    if model.lastRevealWasFeedback, model.step.activity != nil { return }
                    scrollToFeedback(proxy)
                }
                .onChange(of: footRevision) { _, _ in
                    guard wantsAnswers else { return }
                    wantsAnswers = false
                    // The scroll view learns of its new inset after this
                    // update. Asked now it would aim at the old foot.
                    Task { @MainActor in scroll(proxy, to: FeedbackPlace.dock.scrollTarget) }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { foot }
        .environment(\.isShortLessonPage, isShort)
        .background {
            Color.clear
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
                .ignoresSafeArea()
        }
        .background(BrandColor.background.ignoresSafeArea())
        .overlay { confetti }
        .brandHelper(helper)
        .onChange(of: transition.displayedStepId) { _, _ in
            headingFocused = true
            handoff.run?.pageIsReady()
        }
        .onChange(of: model.machine.requiredProgress.done) { _, done in
            // Progress that moves without a step change shows at once.
            if transition.phase == .shown, transition.displayedStepId == model.step.id { shownProgress = done }
        }
        .sheet(isPresented: Bindable(model).showsCrisisSupport) {
            PlayerCrisisPage { model.showsCrisisSupport = false }
        }
        .onAppear { model.sceneBecameActive() }
        .onDisappear { model.sceneBecameInactive() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.sceneBecameActive() } else { model.sceneBecameInactive() }
        }
    }

    // MARK: The foot

    /// Changes once the foot has its new height in the layout.
    @State private var footRevision = 0

    @ViewBuilder private var foot: some View {
        #if os(iOS)
        if brandLook == .white {
            PlayerFoot(model: model, dock: dock, screenHeight: screenHeight) { footRevision += 1 }
        } else {
            actionBar
        }
        #else
        actionBar
        #endif
    }

    private var actionBar: some View {
        ActionBar(model: model).followsStep(model.step.id, reduceMotion: reduceMotion)
    }

    /// In the page the panel is the last thing on it. Under the page it takes
    /// room from it, so the answers move once that room is gone, not before.
    private func bringFeedback(_ proxy: ScrollViewProxy) {
        if feedbackPlace == .dock { wantsAnswers = true } else { scrollToFeedback(proxy) }
    }

    /// The right answer has just been named under its row, which pushes the
    /// rows below it down, under the result.
    private func keepAnswers(_ proxy: ScrollViewProxy) {
        guard feedbackPlace == .dock else { return }
        Task { @MainActor in scroll(proxy, to: FeedbackPlace.dock.scrollTarget) }
    }

    private var feedbackPlace: FeedbackPlace {
        .of(isWhite: brandLook == .white, hasHugeText: dynamicTypeSize.isAccessibilitySize, screenHeight: screenHeight,
            status: model.record.lastSubmission?.status)
    }

    /// Bring the feedback into view without hiding the question.
    private func scrollToFeedback(_ proxy: ScrollViewProxy) { scroll(proxy, to: FeedbackPlace.page.scrollTarget) }

    private func scroll(_ proxy: ScrollViewProxy, to id: String) {
        withAnimation(Motion.resolved(.easeOut(duration: Motion.Duration.standard),
                                      reduceMotion: reduceMotion, fallback: .none)) {
            proxy.scrollTo(id, anchor: .bottom)
        }
    }

    @ViewBuilder private var confetti: some View {
        #if os(iOS)
        if brandLook == .white, let party {
            GeometryReader { page in
                LessonConfetti(start: party.start, origin: party.origin(in: page.frame(in: .global)))
            }
            .ignoresSafeArea()
        }
        #endif
    }

    /// The hint that was asked for, whole. Moves only as far as it has to.
    private func scrollToHint(_ proxy: ScrollViewProxy) {
        withAnimation(Motion.resolved(.easeOut(duration: Motion.Duration.standard),
                                      reduceMotion: reduceMotion, fallback: .none)) {
            proxy.scrollTo(HintList.scrollID)
        }
    }

    // MARK: Step change

    private func stepChanged(to id: String, proxy: ScrollViewProxy) {
        handoff.end()
        wantsAnswers = false
        if PlayerCast.entrances[model.content.lessonId] == id { handoff.bringMina(isQuiet: model.broughtUpSupport) }
        var next = transition
        switch next.stepChanged(to: id) {
        case .none:
            transition = next
        case .startLeaving(let generation):
            withAnimation(StepMotion.leave(reduceMotion)) { transition = next }
            leaveTask?.cancel()
            // The colour is what takes the old one away.
            guard !handoff.keepsOldStep else { break }
            leaveTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(StepMotion.leaveDuration(reduceMotion)))
                guard !Task.isCancelled else { return }
                finishLeave(generation: generation, proxy: proxy)
            }
        case .returnToShown:
            leaveTask?.cancel()
            withAnimation(StepMotion.enter(reduceMotion)) { transition = next }
        }
    }

    /// The outgoing step is fully gone: reset the scroll while nothing is
    /// visible, then insert the incoming step and move the progress with it.
    /// `isCovered`: nobody sees it come, so it is simply there.
    private func finishLeave(generation: Int, proxy: ScrollViewProxy, isCovered: Bool = false) {
        var next = transition
        guard next.leaveFinished(generation: generation) != nil else { return }
        proxy.scrollTo("top", anchor: .top)
        withAnimation(isCovered ? nil : StepMotion.enter(reduceMotion)) { transition = next }
        withAnimation(StepMotion.enter(reduceMotion)) { shownProgress = model.machine.requiredProgress.done }
    }
}

#if os(iOS)
/// The system scrolls to the line being typed, which the lesson's button then
/// covers: the whole box goes over it, and again as it grows.
private struct KeepsTypedAnswerInView: ViewModifier {
    let scroll: () -> Void
    @State private var room: CGFloat = 0
    @State private var typed: CGFloat?

    private struct Place: Equatable {
        let room: CGFloat, typed: CGFloat?
    }

    func body(content: Content) -> some View {
        content
            .environment(\.typedAnswerRoom, room)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
            .onPreferenceChange(TypedAnswerHeight.self) { height in
                MainActor.assumeIsolated { typed = height }
            }
            .onChange(of: Place(room: room, typed: typed)) { _, place in
                guard place.typed != nil else { return }
                // The scroll view learns of its new size after this update.
                Task { @MainActor in scroll() }
            }
    }
}
#endif

/// The help lines over a lesson. The page scrolls: at the largest text the
/// lines and the way back are taller than the screen.
struct PlayerCrisisPage: View {
    let onClose: () -> Void

    var body: some View {
        #if os(iOS)
        ScrollView { support.padding(BrandSpacing.xl).whitePageColumn() }
            .background(BrandColor.background.ignoresSafeArea())
        #else
        support
        #endif
    }

    private var support: some View { CrisisSupportView(closeTitle: PlayerCopy.backToLesson, onClose: onClose) }
}

/// The step change's timing and distances.
enum StepMotion {
    /// How far a step moves as it leaves (left) and arrives (from the right).
    static let distance: CGFloat = 24
    /// The lesson complete screen's parts start arriving this long after the
    /// step does, so they land while it settles rather than inside its fade.
    static let finishLead: TimeInterval = 0.12

    static func leaveDuration(_ reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? Motion.fadeHalfDuration : Motion.Duration.fast
    }
    static func leave(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? Motion.fadeHalf : .easeIn(duration: Motion.Duration.fast)
    }
    static func enter(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? Motion.fadeHalf : Motion.gentle
    }
    static func leaveOffset(_ reduceMotion: Bool) -> CGFloat {
        reduceMotion ? 0 : -distance
    }
    /// The incoming step arrives; the outgoing one, already invisible, is
    /// removed at once.
    static func insertion(_ reduceMotion: Bool) -> AnyTransition {
        .asymmetric(
            insertion: reduceMotion ? .opacity : .opacity.combined(with: .offset(x: distance)),
            removal: .identity)
    }
}

// MARK: - Header

struct PlayerHeader: View {
    let title: String
    let progress: (done: Int, total: Int)
    let onLeave: () -> Void
    /// Some of the page has gone under it.
    var isOverPage = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At accessibility text sizes the title and the "n of m done" line step
    /// aside (as the legacy lesson's header does), so the step itself has
    /// room. The progress bar keeps its spoken label, and each step's own
    /// heading is first in reading order.
    private var compact: Bool { typeSize.isAccessibilitySize }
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
        VStack(alignment: .leading, spacing: BrandSpacing.lg) {
            HStack(spacing: BrandSpacing.lg) {
                if !compact {
                    VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                        Text(PlayerCopy.progress(progress.done, progress.total))
                            .brandType(.label)
                            .foregroundStyle(BrandColor.label)
                            .accessibilityHidden(true)
                        Text(title)
                            .brandType(.question)
                            .foregroundStyle(BrandColor.text)
                            // Larger text needs the third, and a title is
                            // never cut before it has shrunk a little.
                            .lineLimit(3)
                            .minimumScaleFactor(0.8)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
                Spacer(minLength: 0)
                Button(action: onLeave) {
                    Label(PlayerCopy.finishForNow, systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .brandType(.button)
                        .foregroundStyle(BrandColor.text)
                        // The cross stays inside its circle; held, it shows large.
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(width: 44, height: 44)
                        .controlSurface(radius: 22, style: .circular)
                        .contentShape(Circle())
                }
                .buttonStyle(BrandPressStyle())
                .accessibilityShowsLargeContentViewer()
                .accessibilityLabel(PlayerCopy.finishForNow)
                .accessibilityHint(PlayerCopy.finishForNowHint)
                .accessibilityIdentifier("player.leave")
                // The first thing on the page, as it always was.
                .accessibilitySortPriority(1)
            }
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                .progressViewStyle(LessonBarStyle())
                .accessibilityLabel(PlayerCopy.progress(progress.done, progress.total))
                .accessibilityValue("")
        }
        .accessibilityElement(children: .contain)
        .frame(maxWidth: LessonColumn.width)
        .padding(.horizontal, LessonColumn.white.margin)
        .padding(.top, BrandSpacing.sm)
        .padding(.bottom, BrandSpacing.sm)
        .frame(maxWidth: .infinity)
        .background(BrandColor.background)
        // What scrolls away goes under an edge, not off in mid-letter.
        .overlay(alignment: .bottom) { if isOverPage { BrandColor.border.frame(height: 1) } }
    }
    #endif

    private var classicBody: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(alignment: .center, spacing: BrandSpacing.md) {
                Button(action: onLeave) {
                    Label(PlayerCopy.finishForNow, systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .font(BrandFont.bodyEmphasized)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(BrandColor.textSecondary)
                .accessibilityLabel(PlayerCopy.finishForNow)
                .accessibilityHint(PlayerCopy.finishForNowHint)
                .accessibilityIdentifier("player.leave")

                if compact {
                    Spacer()
                } else {
                    Text(title)
                        .font(BrandFont.roundedHeadline)
                        .foregroundStyle(BrandColor.text)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                .tint(BrandColor.accent)
                .accessibilityLabel(PlayerCopy.progress(progress.done, progress.total))
                .accessibilityValue("")
            if !compact {
                Text(PlayerCopy.progress(progress.done, progress.total))
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, BrandSpacing.lg)
        .padding(.top, BrandSpacing.sm)
        .padding(.bottom, BrandSpacing.md)
        .background(BrandColor.background)
    }
}

#if os(iOS)
/// The lesson's progress on white.
private struct LessonBarStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        Capsule()
            .fill(BrandColor.accentSoft)
            .overlay(alignment: .leading) {
                GeometryReader { track in
                    let share = configuration.fractionCompleted ?? 0
                    Capsule()
                        .fill(BrandColor.accent)
                        // As wide as it is tall at least, or its ends pinch.
                        .frame(width: share > 0 ? max(track.size.width * share, track.size.height) : 0)
                }
            }
            .frame(height: 6)
    }
}
#endif

// MARK: - The foot

extension View {
    /// The button's label change keeps its own timing.
    fileprivate func followsStep(_ id: String, reduceMotion: Bool) -> some View {
        animation(Motion.resolved(.easeInOut(duration: Motion.Duration.standard),
                                  reduceMotion: reduceMotion, fallback: .none),
                  value: id)
    }
}

/// Where a result's words go: in the page, or on white under it, on one fill
/// with the button.
enum FeedbackPlace {
    case page, dock

    /// At the largest sizes the words need the page, and a window this low has
    /// no room under it. The window's height, not the page's: the keyboard
    /// never moves them. Beside the crisis sheet nothing slides.
    static func of(isWhite: Bool, hasHugeText: Bool, screenHeight: CGFloat, status: GradingStatus?) -> FeedbackPlace {
        isWhite && !hasHugeText && screenHeight >= 500 && status != .ungraded(.support) ? .dock : .page
    }

    /// What the page scrolls to the foot when it comes: the panel (or an
    /// opened card) at the page's end, or the last answer over the dock.
    var scrollTarget: String { self == .page ? "bottom" : "answers" }
}

/// The result as the foot shows it.
struct FeedbackDock: Equatable {
    let activity: Activity
    let submission: Submission
    let revealed: Bool
    /// It comes in as the student watches, or it was there when they opened
    /// the step.
    let isAnimated: Bool

    /// Nil: nothing to show, or not under this page. `current` is the model's
    /// step, which has moved on while `step` fades out.
    init?(step: LessonStep, current: String, record: StepRecord, place: FeedbackPlace, isShown: Bool, isAnimated: Bool) {
        guard place == .dock, step.id == current, isShown, record.phase == .feedback || record.phase == .done,
              let activity = step.activity, let last = record.lastSubmission, last.status != .pending else { return nil }
        self.activity = activity
        submission = last
        revealed = record.revealed
        self.isAnimated = isAnimated
    }
}

#if os(iOS)
/// The button at the foot of the page and, when there is a result, its words
/// over it. The words and their fill come up from under the screen; the
/// button stays where it is and is the same button all along.
struct PlayerFoot: View {
    let model: LessonPlayerModel
    let dock: FeedbackDock?
    let screenHeight: CGFloat
    /// It has another height, and the page over it has its new room.
    var onResize: () -> Void = {}

    /// Trails `dock` while the last result goes.
    @State private var shown: FeedbackDock?
    @State private var isUp = false
    @State private var isGoing = false
    @State private var barHeight: CGFloat = 0
    @State private var closing: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if let shown {
                let below = barHeight
                FeedbackWords(dock: shown, tallest: screenHeight * 0.34)
                    .visualEffect { [travels, isUp] words, room in
                        words.offset(y: travels && !isUp ? room.size.height + below : 0)
                    }
                    .opacity(isGoing || (reduceMotion && !isUp) ? 0 : 1)
                    // Never under the button.
                    .clipped()
                    .onAppear(perform: rise)
            }
            ActionBar(model: model, isOnDock: shown != nil)
                .followsStep(model.step.id, reduceMotion: reduceMotion)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
        }
        .background {
            if let shown {
                UnevenRoundedRectangle(topLeadingRadius: BrandRadius.sheet, topTrailingRadius: BrandRadius.sheet, style: .continuous)
                    .fill(FeedbackLook(status: shown.submission.status).softFill)
                    .ignoresSafeArea(edges: .bottom)
                    .visualEffect { [travels, isUp] fill, room in
                        fill.offset(y: travels && !isUp ? room.size.height : 0)
                    }
                    // Under Reduce Motion it is there at once, and only its
                    // words fade in: faded, the page's words show through.
            }
        }
        // The page's own white behind the button until the fill is there.
        .background(alignment: .bottom) {
            if shown != nil {
                Color.clear.frame(height: barHeight).background(BrandColor.background.ignoresSafeArea(edges: .bottom))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in onResize() }
        .onChange(of: dock, initial: true) { _, dock in
            if let dock { show(dock) } else if shown != nil { hide() }
        }
        .onDisappear { closing?.cancel() }
    }

    private var travels: Bool { !reduceMotion }

    private func show(_ dock: FeedbackDock) {
        closing?.cancel()
        if shown == nil { isUp = !dock.isAnimated }
        isGoing = false
        shown = dock
        // It was on its way out: back up.
        if !isUp, closing != nil { rise() }
        closing = nil
    }

    private func rise() {
        guard !isUp else { return }
        withAnimation(reduceMotion ? Motion.fade : Motion.gentle) { isUp = true }
    }

    /// The words fade as the fill goes down, and only then does the page take
    /// its room back.
    private func hide() {
        closing?.cancel()
        withAnimation(reduceMotion ? Motion.fadeHalf : .easeIn(duration: Motion.Duration.fast)) { (isGoing, isUp) = (true, false) }
        closing = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Motion.Duration.fast))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.resolved(.easeOut(duration: Motion.Duration.standard), reduceMotion: reduceMotion, fallback: .none)) {
                shown = nil
            }
            closing = nil
        }
    }
}
#endif

// MARK: - Step body

struct StepBody: View {
    let model: LessonPlayerModel
    /// The step on screen, which during a step change trails `model.step`.
    let step: LessonStep
    let record: StepRecord
    var headingFocused: AccessibilityFocusState<Bool>.Binding
    var scrollToFeedback: () -> Void = {}
    var answersGrew: () -> Void = {}
    var scrollToHint: () -> Void = {}
    var dock: Binding<FeedbackDock?> = .constant(nil)
    var screenHeight: CGFloat = 844
    var onParty: (FinishParty) -> Void = { _ in }
    @Environment(\.brandLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: LessonColumn.of(look).spacing) {
            switch step.kind {
            case .teach(let teach):
                TeachStepView(teach: teach, headingFocused: headingFocused)
            case .activity(let activity):
                ActivityStepView(model: model, step: step, activity: activity, record: record, headingFocused: headingFocused,
                                 scrollToFeedback: scrollToFeedback, answersGrew: answersGrew, scrollToHint: scrollToHint,
                                 dock: dock, screenHeight: screenHeight)
            case .finish(let finish):
                FinishStepView(finish: finish, completion: model.machine.attempt.completion, headingFocused: headingFocused,
                               practiceGame: model.practiceGame, unitShare: model.unitShare,
                               unitLabel: FinishStepView.unitLabel(lessonId: model.content.lessonId), onParty: onParty)
            }
            // Activity steps put the depth row in ActivityStepView, beside the hint chip.
            if step.activity == nil, !step.depth.isEmpty || model.canAskMerc {
                DepthSection(model: model, step: step, record: record)
            }
        }
    }
}

struct TeachStepView: View {
    let teach: TeachContent
    var headingFocused: AccessibilityFocusState<Bool>.Binding
    @Environment(\.brandLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: look == .white ? BrandSpacing.lg : BrandSpacing.md) {
            Text(teach.heading)
                .brandType(.lessonTitle, night: BrandFont.roundedTitle)
                .foregroundStyle(BrandColor.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused(headingFocused)
            Text(teach.body)
                .brandType(.reading, night: BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if let key = teach.keyIdea {
                KeyIdeaBox(text: key)
            }
        }
    }
}

struct KeyIdeaBox: View {
    let text: String
    @Environment(\.brandLook) private var look

    var body: some View {
        let isWhite = look == .white
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Label(PlayerCopy.keyIdea, systemImage: "lightbulb.fill")
                .font(BrandFont.caption.weight(isWhite ? .semibold : .heavy))
                .foregroundStyle(BrandColor.accentText)
                .accessibilityHidden(true)
            Text(text)
                .brandType(.button, night: BrandFont.body.weight(.semibold))
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lessonCard(BrandColor.accentWash(0.10))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(PlayerCopy.keyIdea): \(text)")
    }
}

/// A claim, an excerpt or a scenario, with its real/fictional label printed.
struct MaterialCard: View {
    let material: Material
    var emphasis: Bool = false
    @Environment(\.brandLook) private var look

    var body: some View {
        let isWhite = look == .white
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            if let title = material.title {
                Text(title.uppercased())
                    .font(BrandFont.caption.weight(isWhite ? .regular : .heavy))
                    .tracking(isWhite ? 0 : 0.8)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            Text(material.text)
                .brandType(.reading, night: BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
            OriginLabel(origin: material.origin)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lessonCard(isWhite && emphasis ? BrandColor.accentSoft : BrandColor.surfaceElevated)
        .overlay {
            // On white an accent edge means "picked".
            if !isWhite {
                RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                    .stroke(emphasis ? BrandColor.accent : BrandColor.border, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The room and the shape of a card to read, on `fill`.
    fileprivate func lessonCard(_ fill: Color) -> some View { modifier(LessonCard(fill: fill)) }
}

private struct LessonCard: ViewModifier {
    let fill: Color
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        let isWhite = look == .white
        content
            .padding(.vertical, isWhite ? 18 : BrandSpacing.md + 2)
            .padding(.horizontal, isWhite ? 20 : BrandSpacing.md + 2)
            .background(fill, in: RoundedRectangle(cornerRadius: isWhite ? BrandRadius.card : BrandRadius.lg, style: .continuous))
    }
}

struct OriginLabel: View {
    let origin: MaterialOrigin
    var body: some View {
        switch origin {
        case .fictional:
            Label(PlayerCopy.fictional, systemImage: "theatermasks")
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
        case .real(let source):
            Label(PlayerCopy.realSource(source.citation), systemImage: "checkmark.seal")
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
        }
    }
}

// MARK: - Finish

/// The finish of a lesson that brought its unit further: confetti, from where
/// Merc stands.
struct FinishParty: Equatable {
    let start: Date
    /// In global points.
    var middle: CGPoint

    func origin(in page: CGRect) -> UnitPoint {
        guard page.width > 0, page.height > 0 else { return .center }
        return UnitPoint(x: (middle.x - page.minX) / page.width, y: (middle.y - page.minY) / page.height)
    }
}

struct FinishStepView: View {
    let finish: FinishContent
    let completion: CompletionRecord?
    var headingFocused: AccessibilityFocusState<Bool>.Binding
    var practiceGame: PracticeGameOffer?
    let unitLabel: String?
    let onParty: (FinishParty) -> Void
    /// As it was when the step came.
    @State private var share: UnitShare?
    @State private var start = Date.now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var celebrated = false
    @State private var merc = MercMotion(isOffstage: true)
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isShortLessonPage) private var isShort
    @Environment(\.brandLook) private var look

    init(finish: FinishContent, completion: CompletionRecord?, headingFocused: AccessibilityFocusState<Bool>.Binding,
         practiceGame: PracticeGameOffer? = nil, unitShare: UnitShare? = nil, unitLabel: String? = nil,
         onParty: @escaping (FinishParty) -> Void = { _ in }) {
        self.finish = finish
        self.completion = completion
        self.headingFocused = headingFocused
        self.practiceGame = practiceGame
        self.unitLabel = unitLabel
        self.onParty = onParty
        _share = State(initialValue: unitShare)
    }

    /// "u1_l3" is in "UNIT 01", as every other lesson screen says it.
    static func unitLabel(lessonId: String) -> String? {
        guard lessonId.first == "u", let number = Int(lessonId.dropFirst().prefix { $0.isNumber }) else { return nil }
        return String(format: "UNIT %02d", number)
    }

    /// Merc first, then each part a stagger later, once the step has come in.
    private func arrives(_ index: Int) -> TimeInterval { StepMotion.finishLead + Motion.staggerDelay(index) }

    private var isWhite: Bool { look == .white }

    var body: some View {
        VStack(alignment: .leading, spacing: LessonColumn.of(look).spacing) {
            hero
            #if os(iOS)
            if isWhite { whiteTitle } else { heading }
            #else
            heading
            #endif
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                eyebrow(PlayerCopy.youPracticed)
                Text(finish.practiced)
                    .brandType(.reading, night: BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .arrival(true, rise: 12, reduceMotion: reduceMotion, delay: arrives(2))
            if let success = completion?.success, let line = PlayerCopy.success(success) {
                Text(line)
                    .brandType(.reading, night: BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .arrival(true, rise: 12, reduceMotion: reduceMotion, delay: arrives(3))
            }
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                eyebrow(PlayerCopy.upNext)
                Text(finish.next)
                    .brandType(.reading, night: BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .arrival(true, rise: 12, reduceMotion: reduceMotion, delay: arrives(4))
            if let practiceGame {
                PracticeGameButton(practiceGame)
                    .arrival(true, rise: 12, reduceMotion: reduceMotion, delay: arrives(5))
            }
        }
        .haptic(.success, trigger: celebrated) { _, new in new }
        .onAppear { celebrated = true }
    }

    @ViewBuilder private var hero: some View {
        #if os(iOS)
        if isWhite, let share, !dynamicTypeSize.isAccessibilitySize {
            let diameter: CGFloat = isShort ? 184 : 240
            LessonRing(share, merc: merc, diameter: diameter, start: start)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ring in
                    guard share.hasGrown, Date.now.timeIntervalSince(start) < 0.6 else { return }
                    onParty(FinishParty(start: start, middle: CGPoint(x: ring.midX, y: ring.midY + LessonRing.confettiDrop(diameter: diameter))))
                }
        } else {
            mercAlone
        }
        #else
        mercAlone
        #endif
    }

    private var mercAlone: some View {
        HStack {
            Spacer()
            MercHero(merc, .milestone, after: reduceMotion ? 0 : arrives(0))
            Spacer()
        }
    }

    private var heading: some View {
        Text(finish.heading)
            .brandType(.screenTitle, night: BrandFont.roundedTitle)
            .foregroundStyle(BrandColor.text)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused(headingFocused)
            // VoiceOver focus lands here as the screen opens: with
            // VoiceOver on, it's there at once rather than fading in.
            .arrival(!voiceOver, rise: 12, reduceMotion: reduceMotion, delay: arrives(1))
    }

    #if os(iOS)
    private var whiteTitle: some View {
        VStack(spacing: BrandSpacing.xs) {
            heading
            if let share {
                Text([unitLabel, share.line].compactMap { $0 }.joined(separator: " · "))
                    .brandType(.label)
                    .foregroundStyle(BrandColor.label)
                    .accessibilityLabel(share.spoken)
                    .arrival(!voiceOver, rise: 12, reduceMotion: reduceMotion, delay: arrives(1))
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
    #endif

    private func eyebrow(_ words: String) -> some View {
        Text(words)
            .brandType(.label, night: BrandFont.caption.weight(.heavy))
            .foregroundStyle(isWhite ? BrandColor.label : BrandColor.accentText)
    }
}
