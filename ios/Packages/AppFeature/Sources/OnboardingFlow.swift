import SwiftUI
import ChatFeature
import DesignSystem
import CurriculumFeature
import EngagementFeature
import PersistenceKit

/// The first-run flow and the versioned consent gate, as one small state
/// machine that `AppEntryView` mounts ahead of Home and the shell.
///
/// Nothing here touches the network, and nothing is persisted until the
/// user acts. The buttons that decide something call `AppGate`, which the
/// tests drive too: the age screen's Continue stores the age range (the
/// number is dropped in the view), "Not now" drops any consent on record, and
/// "Got it" on the limits screen makes the anonymous ID and records consent.
/// `hasSeenOnboarding` is written when the full flow finishes.
///
/// - `.full` (first run): Meet Merc → age → disclosure → limits → Your path.
/// - `.gateOnly` (an install whose stored consent is older than
///   `ConsentGate.currentVersion`, or that withdrew consent in Settings):
///   age → disclosure → limits, then the flow unmounts and Home shows.
/// - A device that already holds a 13-or-over age range isn't asked again.
/// - The under-13 stop (`AgeLock.isStopped`) covers every step, the moment it
///   comes up and on every later launch. No control leaves it.
/// - A full run that already recorded consent (the app was closed on Your
///   path) reopens on Your path rather than replaying Meet Merc, the age
///   check and the agreement (AUD-35).
///
/// R2 fixes, section 9 item 3 (`short`, `R2Flag.shortOnboarding`): two screens
/// instead, age → `welcome`, whose one button is the agreement. It always ends
/// on Ask. "What Merc can't do" is then a card under the first answer
/// (`FirstAnswerLimits`), and Settings keeps it. Every rule above still holds.
///
/// Spec R2 Pass 4 (§4, DESIGN §8), without `short`: while answer-first coaching is on, the
/// full flow ends at the limits screen and lands on Ask, with no course to
/// pick ("Your path" is skipped; Learn AI holds both courses, the Progress
/// hub the reminders). The switch is only known after consent, so "Got it"
/// waits up to `askLandingWait` for it (`resolveAskLanding`); unknown or off
/// keeps today's flow, Your path included. An install interrupted on Your
/// path reopens on Ask when the switch it already knows is on.
struct OnboardingFlow: View {
    enum Mode {
        case full
        case gateOnly
    }

    /// Raw values double as the DEBUG `-GateStep <step>` launch-arg spelling.
    enum Step: String, CaseIterable {
        case meet, age, underThirteen, disclosure, paused, limits, path, welcome
    }

    /// Kept as the pre-2.3.0 literal so installs that finished the old
    /// tutorial only see the consent gate, not Meet Merc / Your path again.
    static let storageKey = "hasSeenOnboarding"

    let mode: Mode
    let gate: AppGate
    let reminderStore: ReminderStore
    /// The entry view's scheduler, so "Your path"'s switches queue behind its
    /// re-plans instead of racing them.
    let scheduler: NotificationScheduler
    let streakStore: StreakStore
    /// "Your path" asks about reminders, so Home never repeats the question.
    let reminderCardStore: ReminderCardStore
    /// Full mode: the exits from "Your path" — a course's first lesson
    /// (Basics or the Deep dive), or the free chat.
    let onStartLesson1: (CurriculumTrack) -> Void
    let onJustChat: () -> Void
    /// Gate-only mode: fired at "Got it", right after consent is recorded,
    /// so the host can fall through to Home in this launch.
    let onGateCleared: () -> Void
    /// Spec R2: after consent in full mode, whether the flow lands on Ask
    /// (coaching on) instead of showing Your path. The host bounds the wait.
    let resolveAskLanding: @MainActor () async -> Bool
    /// Two screens instead of four.
    let short: Bool
    /// This student's app will send usage counts: the agreement says so.
    let mentionsUsage: Bool
    /// The agreement's first words (`IdentityCopy.welcome`). Nil:
    /// `R2Flag.identityCopy` is off.
    let welcomeLead: IdentityCopy.Lead?
    /// The courses "Your path" offers.
    let courses: [CurriculumTrack]
    /// Consent was just recorded.
    let onAgreed: () -> Void
    /// The first run is over.
    let onFinished: () -> Void

    /// How long "Got it" may wait for the coaching switch on a first run
    /// (DESIGN §1: 1.5 s, then the cached value, then off).
    static let askLandingWait: Duration = .milliseconds(1500)

    @AppStorage(OnboardingFlow.storageKey) private var hasSeenOnboarding: Bool = false

    @State private var step: Step
    /// The flow opened on Your path (interrupted there) while the switch was
    /// already known to be on: it goes straight to Ask instead. Decided once
    /// at open, so a switch that lands later never pulls the screen away.
    @State private var opensOnAsk: Bool
    /// "Got it" is waiting for the switch: further taps do nothing.
    @State private var resolvingLanding = false
    #if os(macOS)
    @NightSettings private var night
    #endif

    init(
        mode: Mode,
        gate: AppGate,
        reminderStore: ReminderStore,
        scheduler: NotificationScheduler,
        streakStore: StreakStore,
        reminderCardStore: ReminderCardStore,
        onStartLesson1: @escaping (CurriculumTrack) -> Void,
        onJustChat: @escaping () -> Void,
        onGateCleared: @escaping () -> Void,
        landsOnAskNow: Bool = false,
        resolveAskLanding: @escaping @MainActor () async -> Bool = { false },
        short: Bool = false,
        mentionsUsage: Bool = false,
        welcomeLead: IdentityCopy.Lead? = nil,
        courses: [CurriculumTrack] = YourPathCopy.order,
        onAgreed: @escaping () -> Void = {},
        onFinished: @escaping () -> Void = {}
    ) {
        self.mode = mode
        self.gate = gate
        self.reminderStore = reminderStore
        self.scheduler = scheduler
        self.streakStore = streakStore
        self.reminderCardStore = reminderCardStore
        self.onStartLesson1 = onStartLesson1
        self.onJustChat = onJustChat
        self.onGateCleared = onGateCleared
        self.resolveAskLanding = resolveAskLanding
        self.short = short
        self.mentionsUsage = mentionsUsage
        self.welcomeLead = welcomeLead
        self.courses = courses
        self.onAgreed = onAgreed
        self.onFinished = onFinished
        let debugStep = Self.debugStartStep(arguments: ProcessInfo.processInfo.arguments)
        let initial = debugStep
            ?? Self.initialStep(
                for: mode,
                band: gate.ageLock.band,
                consentCurrent: gate.consentIsCurrent,
                short: short
            )
        _step = State(initialValue: initial)
        // `-GateStep path` still shows Your path (screenshots).
        _opensOnAsk = State(initialValue: debugStep == nil
            && Self.opensOnAsk(initial: initial, mode: mode, landsOnAsk: landsOnAskNow || short))
    }

    /// Whether the agreement on record is the current one, read from the
    /// same defaults `@AppStorage` reads (argument domain included).
    static func consentIsCurrent(defaults: UserDefaults) -> Bool {
        !ConsentGate.needsGate(storedVersion: defaults.integer(forKey: ConsentGate.storageKey))
    }

    var body: some View {
        ZStack {
            #if os(macOS)
            // The Mac shell draws Night Studio's canvas behind the gate's box
            // (SPEC.md §5.7): a fill here would cut its light off at the box.
            Color.clear
            #else
            BrandColor.background.ignoresSafeArea()
            #endif

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Inside `.id`: a leaving step keeps its size.
                .largerText(steps: Self.textSteps(for: shownStep))
                #if os(macOS)
                // Reduce Motion: a crossfade, no slide.
                .transition(night.reduceMotion ? .opacity : .asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .leading).combined(with: .opacity)
                ))
                #else
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .leading).combined(with: .opacity)
                ))
                #endif
                // Each step is its own view identity: the slide animates, and
                // per-step state (the typed age, the consent toggle) starts
                // fresh every time a step is entered.
                .id(shownStep)
                .debugGateSize()
        }
        #if os(macOS)
        .animation(night.reduceMotion ? Night.Motion.fade : .easeInOut(duration: 0.3), value: shownStep)
        // Night's prominent indigo for the checkbox and the pop-up.
        .tint(Night.prominent)
        #else
        // A step's text scrolls away under this, never behind the clock and
        // the camera (the scroll views draw past the safe area on their own).
        .overlay(alignment: .top) {
            Color.clear
                .frame(height: 0)
                .background(BrandColor.background, ignoresSafeAreaEdges: .top)
                .accessibilityHidden(true)
        }
        .animation(.easeInOut(duration: 0.3), value: shownStep)
        // Night's readable indigo for text buttons and links; the consent
        // switch tints itself with the fill indigo.
        .tint(BrandAppearance.tint)
        #endif
        // The age question and the agreement take a look's colours, never a
        // new button.
        .brandButtonShape(.classic)
        .onAppear { OnboardingTelemetry.gateShown(mode: mode == .full ? "full" : "gateOnly") }
    }

    /// How far a step's text goes up (`largerText`). One step up, the age
    /// question leaves no room for Merc, where First Light lands, and the
    /// under-13 stop pushes "call 911" off a 320-point screen: both keep their
    /// size. The agreement doesn't fit a 375x667 iPhone one step up, so
    /// `WelcomeStep` raises its own words where they fit.
    static func textSteps(for step: Step) -> Int {
        switch step {
        case .age, .welcome, .underThirteen: return 0
        case .path: return 2
        default: return 1
        }
    }

    /// The stop covers whatever step the flow was on.
    private var shownStep: Step { gate.ageLock.isStopped ? .underThirteen : step }

    @ViewBuilder
    private var content: some View {
        switch shownStep {
        case .meet:
            MeetMercStep(onContinue: { step = Self.stepAfterMeet(band: gate.ageLock.band, short: short) })
        case .age:
            AgeStep(onContinue: { band in
                OnboardingTelemetry.ageAnswered()
                gate.ageLock.record(band)
                step = Self.step(afterAge: band, short: short)
            })
        case .underThirteen:
            UnderThirteenView(gate: gate)
        case .disclosure:
            DisclosureStep(
                mentionsUsage: mentionsUsage,
                onAgree: {
                    OnboardingTelemetry.disclosureAccepted()
                    step = .limits
                },
                onNotNow: pause
            )
        case .welcome:
            WelcomeStep(lead: welcomeLead, mentionsUsage: mentionsUsage,
                        isWaiting: resolvingLanding, onAgree: agreeOnWelcome, onNotNow: pause)
        case .paused:
            PausedView(onReview: { step = short ? .welcome : .disclosure })
        case .limits:
            LimitsStep(onAcknowledge: acknowledgeLimits, isWaiting: resolvingLanding)
        case .path where opensOnAsk:
            // Interrupted on Your path, coaching on: straight to Ask (one
            // frame over the gate's background; labelled for VoiceOver).
            Color.clear
                .accessibilityElement()
                .accessibilityLabel("Opening Ask")
                .task { finishOnAsk() }
        case .path:
            YourPathStep(
                reminderStore: reminderStore,
                scheduler: scheduler,
                streakStore: streakStore,
                reminderCardStore: reminderCardStore,
                onStart: { finish(startingLesson: $0) },
                onJustChat: { finish(startingLesson: nil) },
                courses: courses
            )
        }
    }

    // MARK: - Actions

    /// The one place consent is recorded (`AppGate.agree`), with the ID made
    /// just before it. If the ID can't be stored nothing is recorded, and the
    /// host shows its start-up failure screen. A first run then asks the host
    /// whether coaching is on (a bounded wait) to choose Ask or Your path;
    /// gate-only installs fall through at once, as before.
    private func acknowledgeLimits() {
        guard !resolvingLanding, gate.agree() else { return }
        OnboardingTelemetry.limitsAcked()
        onAgreed()
        guard mode == .full else {
            route(Self.exit(afterLimitsIn: mode, landsOnAsk: false))
            return
        }
        resolvingLanding = true
        Task { @MainActor in
            let landsOnAsk = await resolveAskLanding()
            resolvingLanding = false
            route(Self.exit(afterLimitsIn: mode, landsOnAsk: landsOnAsk))
        }
    }

    /// "Agree and continue" on the two-screen flow: the same one place, one
    /// screen earlier. A first run still fetches the coaching switch (a
    /// bounded wait) so Ask opens the way it will stay.
    private func agreeOnWelcome() {
        guard !resolvingLanding, gate.agree() else { return }
        OnboardingTelemetry.disclosureAccepted()
        FirstAnswerLimits.makeDue(in: .standard)
        onAgreed()
        guard mode == .full else { return onGateCleared() }
        resolvingLanding = true
        Task { @MainActor in
            _ = await resolveAskLanding()
            resolvingLanding = false
            // The stop can't be left by finishing.
            if !gate.ageLock.isStopped { finishOnAsk() }
        }
    }

    /// "Not now" also drops consent a previous launch recorded without
    /// finishing the flow, so nothing that waits for consent (the reminders
    /// included) runs behind the paused screen.
    private func pause() {
        OnboardingTelemetry.disclosurePaused()
        gate.notNow()
        step = .paused
    }

    private func route(_ exit: Exit) {
        switch exit {
        case .step(let next): step = next
        case .ask: finishOnAsk()
        case .gateCleared: onGateCleared()
        }
    }

    /// Spec R2: the first run is over and the student lands on Ask, with no
    /// course chosen (Learn AI offers both whenever they want).
    private func finishOnAsk() {
        OnboardingTelemetry.landedOnAsk()
        onFinished()
        onJustChat()
        hasSeenOnboarding = true
    }

    /// Route first, then flip the flag: `AppEntryView` re-renders on the flag
    /// change and must already know which tab / lesson to open.
    private func finish(startingLesson track: CurriculumTrack?) {
        onFinished()
        if let track {
            OnboardingTelemetry.startLesson1(track: track.rawValue)
            onStartLesson1(track)
        } else {
            OnboardingTelemetry.justChat()
            onJustChat()
        }
        hasSeenOnboarding = true
    }

    // MARK: - Routing (pure; covered by OnboardingFlowRoutingTests)

    /// Where the flow opens. Consent is recorded at "Got it", one screen
    /// before the full flow ends, so a full run that finds it current was
    /// interrupted on Your path and resumes there (AUD-35). The under-13
    /// band always wins. `band` nil: this device hasn't been asked.
    static func initialStep(for mode: Mode, band: AgeBand? = nil, consentCurrent: Bool = false,
                            short: Bool = false) -> Step {
        if band == .under13 { return .underThirteen }
        switch mode {
        // With `short`, `.path` only means "done but for the landing": the
        // flow goes straight to Ask (`opensOnAsk`).
        case .full where consentCurrent: return .path
        case .full where !short: return .meet
        case .full, .gateOnly: return stepAfterMeet(band: band, short: short)
        }
    }

    /// The age screen, unless this device already holds a range.
    static func stepAfterMeet(band: AgeBand?, short: Bool = false) -> Step {
        band.map { step(afterAge: $0, short: short) } ?? .age
    }

    static func step(afterAge band: AgeBand, short: Bool = false) -> Step {
        guard band != .under13 else { return .underThirteen }
        return short ? .welcome : .disclosure
    }

    /// `nil` means the flow is done (gate-only installs fall through to Home).
    static func stepAfterLimits(mode: Mode) -> Step? {
        mode == .full ? .path : nil
    }

    /// Where "Got it" leads.
    enum Exit: Equatable {
        /// Another screen of the flow (Your path).
        case step(Step)
        /// Spec R2: the first run ends on Ask, no course chosen.
        case ask
        /// Gate-only: consent is back; the host shows the app.
        case gateCleared
    }

    /// Full mode lands on Ask while coaching is on, else shows Your path as
    /// before; gate-only is done either way (the host picks Ask or Home).
    static func exit(afterLimitsIn mode: Mode, landsOnAsk: Bool) -> Exit {
        guard let next = stepAfterLimits(mode: mode) else { return .gateCleared }
        return landsOnAsk ? .ask : .step(next)
    }

    /// A full run interrupted on Your path (consent already recorded) goes
    /// to Ask when coaching is known to be on. Nothing else skips a screen:
    /// age, disclosure and limits always run, and a block always wins.
    static func opensOnAsk(initial: Step, mode: Mode, landsOnAsk: Bool) -> Bool {
        mode == .full && initial == .path && landsOnAsk
    }

    /// DEBUG `-GateStep <meet|age|underThirteen|disclosure|paused|limits|path|welcome>`
    /// starts the flow on that step so each screen can be screenshotted
    /// without tapping through (pair with `-ResetConsent`).
    static func debugStartStep(arguments: [String]) -> Step? {
        #if DEBUG
        guard let flag = arguments.firstIndex(of: "-GateStep"),
              arguments.indices.contains(flag + 1) else { return nil }
        return Step(rawValue: arguments[flag + 1])
        #else
        return nil
        #endif
    }
}

private extension View {
    /// DEBUG `-GateSize 375x647`: lay the step out in that much room, the way
    /// a 375x667 iPhone gives it, on whatever simulator is running.
    @ViewBuilder
    func debugGateSize() -> some View {
        #if DEBUG
        let size = (UserDefaults.standard.string(forKey: "GateSize") ?? "").split(separator: "x").compactMap { Double($0) }
        if size.count == 2 { frame(width: size[0], height: size[1]) } else { self }
        #else
        self
        #endif
    }
}
