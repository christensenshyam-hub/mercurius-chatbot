import SwiftUI
import DesignSystem
import SettingsFeature

// The individual screens of `OnboardingFlow`. Every accessibility identifier
// here is an `onboarding.*` anchor the XCUITests drive — keep them stable.

// MARK: - Shared chrome

/// Title + subtitle up top, a scrolling content slot, and the CTAs pinned
/// below so Dynamic Type can never push them off-screen. At accessibility
/// text sizes the title and subtitle scroll with the content (AUD-12): pinned
/// above it, they could fill the screen and leave the content an 11 pt strip.
struct GateStepContainer<Content: View, CTA: View>: View {
    let title: String
    let subtitle: String?
    /// The heading scrolls with the content at every size, not only at
    /// accessibility sizes. For a screen whose pinned controls are tall
    /// (the disclosure's consent switch), so its rows get the room.
    let headingAlwaysScrolls: Bool
    /// The scroll content's required control (`.id`), and a counter the step
    /// bumps to bring it into view: a tap on a pinned button that is still
    /// disabled because that control is off-screen (accessibility sizes).
    let revealID: String?
    let revealRequest: Int
    /// Centre short content (the age field) between the heading and the
    /// pinned buttons while it fits; it scrolls from the top once it doesn't.
    /// Off while the heading scrolls (accessibility sizes), and on the Mac.
    let centersContent: Bool
    let content: () -> Content
    let cta: () -> CTA

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        title: String,
        subtitle: String? = nil,
        headingAlwaysScrolls: Bool = false,
        revealID: String? = nil,
        revealRequest: Int = 0,
        centersContent: Bool = false,
        @ViewBuilder content: @escaping () -> Content,
        @ViewBuilder cta: @escaping () -> CTA
    ) {
        self.title = title
        self.subtitle = subtitle
        self.headingAlwaysScrolls = headingAlwaysScrolls
        self.revealID = revealID
        self.revealRequest = revealRequest
        self.centersContent = centersContent
        self.content = content
        self.cta = cta
    }

    /// About a line and a half of body text, at every text size: a fade
    /// shorter than one line (it was 20 pt against a ~26 pt line) can't
    /// hide a whole line, so the tops of the next line's letters showed as
    /// stray specks above the consent switch.
    @ScaledMetric(relativeTo: .body) private var edgeFadeHeight: CGFloat = 40

    /// Whether the heading scrolls with the content rather than sitting
    /// above it. It starts in the same place either way; it only differs
    /// once the student scrolls.
    static func headingScrolls(at size: DynamicTypeSize, always: Bool = false) -> Bool {
        always || size.isAccessibilitySize
    }

    var body: some View {
        #if os(macOS)
        // A Mac window is taller than a step: the step keeps its own height,
        // centred, with its buttons right under it — and scrolls only in a
        // window too short for it.
        ViewThatFits(in: .vertical) {
            VStack(spacing: BrandSpacing.xl) {
                heading
                content()
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, BrandSpacing.xl)
                GatePinnedCTA(content: cta)
            }
            scrollingBody
        }
        #else
        scrollingBody
        #endif
    }

    private var scrollingBody: some View {
        let headingScrolls = Self.headingScrolls(at: dynamicTypeSize, always: headingAlwaysScrolls)
        #if os(macOS)
        let centers = false
        #else
        let centers = centersContent && !headingScrolls
        #endif
        return VStack(spacing: BrandSpacing.xl) {
            if !headingScrolls {
                heading.measuresGateStep()
            }

            ScrollViewReader { proxy in
                GeometryReader { geo in
                    ScrollView {
                        VStack(spacing: BrandSpacing.xl) {
                            if headingScrolls {
                                heading.measuresGateStep()
                            }
                            content()
                                .measuresGateStep()
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, BrandSpacing.xl)
                                .whitePageColumn()
                        }
                        // The fade inset takes edgeFadeHeight off the visible height.
                        .frame(maxWidth: .infinity,
                               minHeight: centers ? max(0, geo.size.height - edgeFadeHeight) : nil)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    // A line running on under the pinned controls fades out
                    // rather than being sliced mid-line (the SE's retention row
                    // under the pinned consent switch): it reads as "more below".
                    // A safe-area inset, not an overlay: the content still scrolls
                    // on beneath it, its end clears the fade, and a reveal's
                    // `scrollTo(…, anchor: .bottom)` stops above the fade — an
                    // overlay covered the switch or the age field it had just
                    // scrolled to (the fade is ~125 pt at AX5).
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        GateEdgeFade(height: edgeFadeHeight)
                    }
                    // On a short screen the rows run on under the pinned controls
                    // (the consent switch, AUD-50): flash the indicator so it's clear
                    // there's more to read.
                    .scrollIndicatorsFlash(onAppear: true)
                    .onChange(of: revealRequest) { _, _ in
                        guard let revealID else { return }
                        // Bottom, not centre: the control then sits right above
                        // the button it enables, and a consent row taller than
                        // the screen (AX5) shows its foot, where the switch is.
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                            proxy.scrollTo(revealID, anchor: .bottom)
                        }
                    }
                }
            }

            GatePinnedCTA(content: cta).measuresGateStep()
        }
    }

    private var heading: some View {
        VStack(spacing: BrandSpacing.sm) {
            Text(title)
                #if os(macOS)
                .nightFont(.display)
                #else
                .font(BrandFont.title)
                #endif
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            if let subtitle {
                Text(subtitle)
                    #if os(macOS)
                    .nightFont(.body)
                    #else
                    .font(BrandFont.body)
                    #endif
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, BrandSpacing.xl)
        .padding(.top, BrandSpacing.xxl)
    }
}

/// Under a gate screen's scrolling rows, above its pinned buttons: opaque
/// well before the edge, so a sliced line is fully covered while the line
/// above still fades out.
struct GateEdgeFade: View {
    let height: CGFloat

    var body: some View {
        LinearGradient(stops: [.init(color: BrandColor.background.opacity(0), location: 0),
                               .init(color: BrandColor.background.opacity(0.9), location: 0.5),
                               .init(color: BrandColor.background, location: 0.75)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The CTAs under a gate screen, pinned below its scrolling content.
struct GatePinnedCTA<Content: View>: View {
    let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        VStack(spacing: BrandSpacing.md) {
            content()
        }
        #if os(macOS)
        // The step's own column (its buttons stay their own size, centred),
        // so a pinned row lines up with the content above it.
        .frame(maxWidth: .infinity)
        #else
        .frame(maxWidth: 420)
        #endif
        // Pin to ideal height: spare vertical space must go to the scroll
        // area, not into DuoButton's flexible 3D plate (see HomeView).
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, BrandSpacing.xl)
        .padding(.bottom, BrandSpacing.xl)
    }
}

/// Why a pinned button is still dimmed, when the control that enables it
/// may be scrolled out of sight (accessibility sizes, AUD-12/AUD-50). Only
/// VoiceOver heard the button's hint before; a student tapping the dimmed
/// button saw nothing happen. The line says what to do, and tapping it (or
/// the dimmed button, see `revealsOnTap`) scrolls to the control and
/// outlines it.
struct GateRequiredControlHint: View {
    let text: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(text, systemImage: "arrow.up.circle")
                .font(BrandFont.caption.weight(.semibold))
                .foregroundStyle(BrandColor.accentText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Pinned chrome on a screen already short of room: it stops growing
        // at AX2 (long-press shows it large).
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityShowsLargeContentViewer()
        .accessibilityHint("Scrolls to it")
    }
}

/// How long a revealed control stays outlined.
enum GateReveal {
    static let highlightSeconds: Double = 1.6
}

extension View {
    /// While `active`, a tap anywhere on this (disabled) button runs `reveal`
    /// instead of doing nothing. The gesture sits on the button itself: a
    /// clear view over it, even one hidden from VoiceOver, left nothing to
    /// find at the button's place on the screen. VoiceOver reads the button's
    /// own hint.
    func revealsOnTap(_ active: Bool, reveal: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .gesture(TapGesture().onEnded(reveal), including: active ? .all : .subviews)
    }
}

/// A scroll view whose content sits centred while it fits, and scrolls from
/// the top once it doesn't — so Merc and the copy hold their resting layout
/// at standard sizes, yet the largest text sizes can still reach every line
/// (AUD-12).
private struct CenteredScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                content
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// A centred hero with its buttons pinned below (Meet Merc, the resting
/// screens). On a Mac the two stay together at their own height, centred in
/// the window, and scroll only when the window is too short for them; on a
/// phone the hero centres in the space above the pinned buttons.
private struct GateHeroLayout<Hero: View, CTA: View>: View {
    @ViewBuilder let hero: () -> Hero
    @ViewBuilder let cta: () -> CTA

    var body: some View {
        #if os(macOS)
        ViewThatFits(in: .vertical) {
            VStack(spacing: 0) {
                hero()
                GatePinnedCTA(content: cta)
            }
            pinned
        }
        #else
        pinned
        #endif
    }

    private var pinned: some View {
        VStack(spacing: 0) {
            CenteredScroll { hero() }
            GatePinnedCTA(content: cta)
        }
    }
}

/// A dead-end or resting screen: Merc, a title, one line of explanation, an
/// optional note under it and an optional single action.
private struct GateRestScreen<Note: View, CTA: View>: View {
    let mercState: MercState
    let title: String
    let titleIdentifier: String
    let message: String
    /// The help card, in Merc's place at the top.
    let showsSupport: Bool
    let note: () -> Note
    let cta: () -> CTA
    #if os(macOS)
    @NightSettings private var night
    #endif

    init(
        mercState: MercState,
        title: String,
        titleIdentifier: String,
        message: String,
        showsSupport: Bool = false,
        @ViewBuilder note: @escaping () -> Note,
        @ViewBuilder cta: @escaping () -> CTA
    ) {
        self.mercState = mercState
        self.title = title
        self.titleIdentifier = titleIdentifier
        self.message = message
        self.showsSupport = showsSupport
        self.note = note
        self.cta = cta
    }

    var body: some View {
        GateHeroLayout {
            VStack(spacing: BrandSpacing.xl) {
                // On the Mac a plain Merc, smaller, with no lamp: these are
                // resting screens and stay calm (SPEC.md §5.7).
                if showsSupport {
                    CrisisResourcesCard()
                        .frame(maxWidth: 420)
                        .padding(.horizontal, BrandSpacing.xl)
                } else {
                    #if os(macOS)
                    MercMascot(mercState, size: 112, idleLife: !night.reduceMotion)
                        .accessibilityHidden(true)
                    #else
                    MercMascot(mercState, size: MercSpec.artHeight(.onboarding))
                        .accessibilityHidden(true)
                    #endif
                }

                VStack(spacing: BrandSpacing.md) {
                    Text(title)
                        #if os(macOS)
                        .nightFont(.display)
                        #else
                        .font(BrandFont.title)
                        #endif
                        .foregroundStyle(BrandColor.text)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(titleIdentifier)

                    Text(message)
                        #if os(macOS)
                        .nightFont(.body)
                        #else
                        .font(BrandFont.body)
                        #endif
                        .foregroundStyle(BrandColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, BrandSpacing.xl)

                note()
                    .padding(.horizontal, BrandSpacing.xl)
            }
            .padding(.vertical, BrandSpacing.xl)
        } cta: {
            cta()
        }
    }
}

// MARK: - Meet Merc (full mode only)

/// The same hero choreography as `HomeView`: Merc pops in with a spring,
/// waves, then settles into idle antics. Reduce Motion renders it settled.
struct MeetMercStep: View {
    let onContinue: () -> Void

    /// Spec R2 Pass 4: homework help and the AI literacy mission in one
    /// line. True whether this device's chat answers first or guides first:
    /// the coaching switch is only fetched after consent, so Meet Merc can't
    /// know which (OnboardingCopyTests pins it).
    static let subtitle =
        "Your study tutor with an AI literacy mission. Bring homework or questions about AI: Merc helps you understand the why, and when not to trust\u{00A0}AI."

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(macOS)
    @State private var entered = false
    @State private var mercState: MercState = .idle
    #else
    @State private var merc = MercMotion(isOffstage: true)
    #endif

    var body: some View {
        // Scrolls once the copy outgrows the screen, with Continue pinned
        // below it: at AX4-AX5 the fixed stack pushed Continue off-screen and
        // a new student could go no further (AUD-12).
        GateHeroLayout {
            VStack(spacing: BrandSpacing.xl) {
                #if os(macOS)
                // Night Studio: Merc in his lamp, at the Mac's size (§5.7).
                NightMercLamp(mercState, size: 120, antics: true)
                    .scaleEffect(entered ? 1 : 0.4, anchor: .bottom)
                    .opacity(entered ? 1 : 0)
                    .offset(y: entered ? 0 : 36)
                    .accessibilityHidden(true)
                #else
                // At the largest text the words need the room more.
                MercHero(merc, .greeting, visible: dynamicTypeSize.isAccessibilitySize ? MercSpec.size(.onboarding).range.lowerBound : nil,
                         hasGlow: true)
                #endif

                VStack(spacing: BrandSpacing.md) {
                    Text("Meet Merc")
                        #if os(macOS)
                        .nightFont(.display)
                        #else
                        .font(BrandFont.title)
                        #endif
                        .foregroundStyle(BrandColor.text)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)

                    Text(Self.subtitle)
                        #if os(macOS)
                        .nightFont(.body)
                        #else
                        .font(BrandFont.body)
                        #endif
                        .foregroundStyle(BrandColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, BrandSpacing.xl)
            }
            .padding(.vertical, BrandSpacing.xl)
        } cta: {
            DuoButton("Continue", style: .primary, action: onContinue)
                .macDefaultAction()
                .accessibilityIdentifier("onboarding.continue")
        }
        #if os(macOS)
        .onAppear(perform: enter)
        #endif
    }

    #if os(macOS)
    private func enter() {
        let reduceMotion = self.reduceMotion || Night.debugReduceMotion
        guard !reduceMotion else {
            entered = true
            return
        }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.68)) {
            entered = true
        }
        mercState = .wave
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
            mercState = .idle
        }
    }
    #endif
}

/// What a step's heading, content and buttons need together. The scroll view
/// between them takes what is left, so its own height says nothing.
struct GateStepHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

private extension View {
    func measuresGateStep() -> some View {
        background(GeometryReader { Color.clear.preference(key: GateStepHeightKey.self, value: $0.size.height) })
    }
}

// MARK: - Age

/// A plain number field, and nothing on the screen (label, hint, error or
/// button state) that says which answers go on. What is typed lives only in
/// this view's `@State`; Continue turns it into an `AgeBand` and clears it,
/// and only the band leaves the view.
struct AgeStep: View {
    let onContinue: (AgeBand) -> Void

    @State private var typed = ""
    @State private var showsError = false
    @State private var revealRequest = 0
    @State private var highlightsField = false
    /// Set once an age is taken, so a double tap or Return plus a click
    /// can't answer twice.
    @State private var answered = false
    /// The screen inside its safe area, without a keyboard, and what the
    /// words, the field and the button take of it.
    @State private var screen = CGSize.zero
    @State private var bottomInset: CGFloat = 0
    @State private var needs: CGFloat = 0
    @FocusState private var focused: Bool
    @Environment(\.isUnderFirstLight) private var isUnderFirstLight
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    /// At accessibility sizes the heading can push the field out of sight
    /// (an SE at AX5 opens with a dimmed Continue and nothing else), so until
    /// something is typed a visible line says what Continue is waiting for.
    static func showsHint(isEmpty: Bool, at size: DynamicTypeSize) -> Bool {
        isEmpty && size.isAccessibilitySize
    }

    /// The keyboard comes up by itself, except where it would cover the
    /// question or talk over VoiceOver reading it.
    static func focusesOnAppear(at size: DynamicTypeSize, voiceOver: Bool) -> Bool {
        !size.isAccessibilitySize && !voiceOver
    }

    /// Room for any age in any script; a longer paste is cut to this.
    static let maxTypedLength = 8

    var body: some View {
        let isEmpty = AgeEntry.isEmpty(typed)
        let showsHint = Self.showsHint(isEmpty: isEmpty, at: dynamicTypeSize)
        VStack(spacing: 0) {
        #if os(iOS)
        if let size = mercSize {
            AgeHeaderMerc(visible: size).padding(.top, BrandSpacing.sm)
        }
        #endif
        GateStepContainer(
            title: GateDraftCopy.ageTitle,
            subtitle: GateDraftCopy.ageSubtitle,
            revealID: Self.fieldID,
            revealRequest: revealRequest,
            centersContent: true
        ) {
            field
                .id(Self.fieldID)
        } cta: {
            DuoButton("Continue", style: .primary, isEnabled: !isEmpty, action: submit)
                .macDefaultAction()
                .revealsOnTap(showsHint, reveal: revealField)
                .accessibilityIdentifier("onboarding.ageContinue")
                .accessibilityHint(isEmpty ? GateDraftCopy.ageHint : "")

            if showsHint {
                GateRequiredControlHint(text: GateDraftCopy.ageHint, action: revealField)
                    .accessibilityIdentifier("onboarding.ageHint")
            }
        }
        }
        .onPreferenceChange(GateStepHeightKey.self) { height in
            MainActor.assumeIsolated { needs = height }
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onChange(of: proxy.size, initial: true) { _, size in screen = size }
                    .onChange(of: proxy.safeAreaInsets.bottom, initial: true) { _, inset in bottomInset = inset }
            }
            .ignoresSafeArea(.keyboard)
        }
        .task(id: isUnderFirstLight) {
            guard !isUnderFirstLight, Self.focusesOnAppear(at: dynamicTypeSize, voiceOver: voiceOver) else { return }
            // After the step's slide-in: focusing during it drops the slide.
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { focused = true }
        }
        // The keyboard takes the lower half of the screen once it is up, and
        // at the largest text sizes that hid the field being typed in: bring
        // it (and its error line) back above the button.
        .task(id: RevealTrigger(focused: focused, showsError: showsError)) {
            guard focused else { return }
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { revealRequest += 1 }
        }
    }

    #if os(iOS)
    private var mercSize: CGFloat? {
        // At the accessibility sizes the words need the room, and a line under
        // the button comes and goes with the first digit.
        guard needs > 0, screen.height > 0, !dynamicTypeSize.isAccessibilitySize else { return nil }
        return AgeHeaderMerc.size(height: screen.height, needs: needs + BrandSpacing.xl * 2 + edgeFadeHeight,
                                  keyboard: AgeHeaderMerc.keyboard(bottomInset: bottomInset))
    }
    /// `GateStepContainer`'s fade, above the button.
    @ScaledMetric(relativeTo: .body) private var edgeFadeHeight: CGFloat = 40
    #endif

    private struct RevealTrigger: Equatable {
        let focused: Bool
        let showsError: Bool
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Text(GateDraftCopy.ageFieldLabel)
                #if os(macOS)
                .nightFont(.headline)
                #else
                .font(BrandFont.bodyEmphasized)
                #endif
                .foregroundStyle(BrandColor.text)
                .accessibilityHidden(true)

            TextField("", text: $typed)
                .textFieldStyle(.plain)
                #if os(macOS)
                .nightFont(.title2)
                #else
                .font(BrandFont.title)
                .keyboardType(.numberPad)
                #endif
                .foregroundStyle(BrandColor.text)
                .autocorrectionDisabled()
                .focused($focused)
                .onSubmit(submit)
                // Tab on a keyboard mustn't reach it behind First Light.
                .disabled(isUnderFirstLight)
                .onChange(of: typed) { _, new in
                    if new.count > Self.maxTypedLength { typed = String(new.prefix(Self.maxTypedLength)) }
                    if !new.isEmpty { showsError = false }
                }
                .padding(.horizontal, BrandSpacing.md)
                .padding(.vertical, BrandSpacing.sm)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(BrandColor.surface,
                            in: RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous)
                        .strokeBorder(focused || highlightsField ? BrandColor.accent : BrandColor.controlEdge,
                                      lineWidth: highlightsField ? 3 : (focused ? 2 : 1))
                        .allowsHitTesting(false)
                )
                // The whole box takes a tap, not only the line of text.
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
                .accessibilityLabel(GateDraftCopy.ageFieldLabel)
                .accessibilityIdentifier("onboarding.ageField")

            if showsError {
                Label(GateDraftCopy.ageError, systemImage: "exclamationmark.circle")
                    #if os(macOS)
                    .nightFont(.body)
                    #else
                    .font(BrandFont.body)
                    #endif
                    .foregroundStyle(BrandColor.errorText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(GateDraftCopy.ageError)
                    .accessibilityIdentifier("onboarding.ageError")
                    // It comes and goes; Merc over the question keeps his size.
                    .background(GeometryReader {
                        Color.clear.preference(key: GateStepHeightKey.self, value: -($0.size.height + BrandSpacing.sm))
                    })
            }
        }
        .frame(maxWidth: 320)
    }

    private static let fieldID = "onboarding.ageFieldRow"

    private func submit() {
        guard !answered, !isUnderFirstLight, !AgeEntry.isEmpty(typed) else { return }
        guard let band = AgeEntry.band(from: typed) else {
            showsError = true
            focused = true
            AccessibilityNotification.Announcement(GateDraftCopy.ageError).post()
            return
        }
        answered = true
        typed = ""
        focused = false
        onContinue(band)
    }

    private func revealField() {
        revealRequest += 1
        focused = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { highlightsField = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + GateReveal.highlightSeconds) {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { highlightsField = false }
        }
    }
}

/// Terminal: no control leaves it. `AgeLock` keeps the stop across launches
/// (`isStopStored`), except under `UnderThirteenPolicy.endChatOnly`. The one
/// button, on a device that still holds an ID, copies that ID for a parent.
struct UnderThirteenView: View {
    let gate: AppGate

    var body: some View {
        GateRestScreen(
            mercState: .idle,
            title: GateDraftCopy.stopTitle,
            titleIdentifier: "onboarding.underThirteen",
            message: gate.ageLock.isStopStored ? GateDraftCopy.stopMessage : GateDraftCopy.stopMessageThisLaunch,
            // Help is always in reach here: the whole card first right after
            // a crisis, otherwise one line.
            showsSupport: gate.ageLock.showsSupport
        ) {
            if !gate.ageLock.showsSupport { CrisisHelpLine() }
            if let id = gate.idKeptBehindStop { StopParentNote(id: id) }
        } cta: {
            EmptyView()
        }
    }
}

/// How a parent gets the server's copy deleted while the stop keeps Settings
/// closed: the end of the ID, a Copy button for all of it, and where to
/// email it. It sends nothing. Shown on the stop screen and in the Mac's
/// Settings window, only when this device holds an ID.
struct StopParentNote: View {
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Text(GateDraftCopy.stopParentTitle)
                #if os(macOS)
                .nightFont(.headline)
                #else
                .font(BrandFont.bodyEmphasized)
                #endif
                .foregroundStyle(BrandColor.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("onboarding.parentNote")

            Text(GateDraftCopy.stopParentMessage)
                #if os(macOS)
                .nightFont(.body)
                #else
                .font(BrandFont.body)
                #endif
                .foregroundStyle(BrandColor.textSecondary)

            SessionIDCopyCard(id: id, identifierPrefix: "onboarding.parentNote")
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 420, alignment: .leading)
    }
}

// MARK: - Disclosure

struct DisclosureStep: View {
    /// Usage counts will be sent (`UsageEventReporter`): one more row.
    var mentionsUsage = false
    let onAgree: () -> Void
    let onNotNow: () -> Void

    @State private var agreed = false
    @State private var revealRequest = 0
    @State private var highlightsSwitch = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let switchHint = "Turn on the switch above to continue"

    /// Where the switch scrolls with the rows (accessibility sizes) it is
    /// usually out of sight when the screen opens, so until it's on a
    /// visible line under "Agree" says what Agree is waiting for.
    static func showsSwitchHint(agreed: Bool, at size: DynamicTypeSize) -> Bool {
        !agreed && !pinsConsentToggle(at: size)
    }

    private static let switchID = "onboarding.consentRow"

    /// What the disclosure says, row by row, in order. Plain data so the
    /// copy is pinned by a test; changing it is a consent-copy change (see
    /// `ConsentGate.currentVersion`).
    static let rows: [(symbol: String, text: String)] = [
        ("paperplane",
         "Your messages — and any photos you attach — are sent through our server to Anthropic's Claude to generate replies."),
        ("clock.arrow.circlepath", GateDraftCopy.disclosureRetention),
        ("person.crop.circle.badge.questionmark",
         "There's no account. Mercurius uses an anonymous ID stored on this device to keep your chats together."),
    ]

    /// The agreement itself. Unchanged by AUD-27.
    static let toggleText =
        "I understand my messages and photos are sent to Anthropic's Claude to generate replies"

    /// Whether the consent switch sits pinned right above "Agree and
    /// continue" (AUD-50), rather than at the foot of the scrolling rows.
    /// On an iPhone SE the rows pushed it below the fold, cut in half, with
    /// "Agree" disabled for no visible reason. At accessibility sizes its
    /// label alone can fill the screen, so there it scrolls with the rows
    /// and the pinned area stays small.
    static func pinsConsentToggle(at size: DynamicTypeSize) -> Bool {
        !size.isAccessibilitySize
    }

    var body: some View {
        let pinsToggle = Self.pinsConsentToggle(at: dynamicTypeSize)
        let showsHint = Self.showsSwitchHint(agreed: agreed, at: dynamicTypeSize)
        GateStepContainer(
            title: "Before you start",
            subtitle: "Here's exactly what happens with what you type.",
            // With the switch pinned, the heading scrolls away so the rows
            // get its room: on an SE at xxxLarge the rows had a ~75 pt window.
            headingAlwaysScrolls: pinsToggle,
            revealID: Self.switchID,
            revealRequest: revealRequest
        ) {
            VStack(alignment: .leading, spacing: BrandSpacing.lg) {
                VStack(alignment: .leading, spacing: BrandSpacing.lg) {
                    ForEach(Self.rows, id: \.symbol) { row in
                        GateIconRow(symbol: row.symbol, text: row.text)
                    }
                    if mentionsUsage {
                        GateIconRow(symbol: "chart.bar", text: GateDraftCopy.usageCounts)
                    }
                }
                #if !os(macOS)
                // The same card as the Limits list, except at accessibility
                // sizes, where the 32 pt it costs would break long words
                // mid-word on an SE.
                .padding(dynamicTypeSize.isAccessibilitySize ? 0 : BrandSpacing.lg)
                .background(dynamicTypeSize.isAccessibilitySize ? Color.clear : BrandColor.surface,
                            in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
                // On white the card is the page's colour. Clear at night.
                .overlay(RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                    .strokeBorder(dynamicTypeSize.isAccessibilitySize ? Color.clear
                                  : BrandColor.accentEdge(0, isControl: false), lineWidth: 1))
                #endif

                if let url = URL(string: "https://trymercurius.com/privacy") {
                    Link("Read the privacy policy", destination: url)
                        #if os(macOS)
                        .nightFont(.headline)
                        .foregroundStyle(BrandColor.accentText)
                        .macPointingHand()
                        #else
                        .font(BrandFont.bodyEmphasized)
                        .foregroundStyle(BrandColor.accentText)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        #endif
                }

                if !pinsToggle {
                    consentToggle
                        .id(Self.switchID)
                }
            }
            .padding(.top, BrandSpacing.sm)
        } cta: {
            if pinsToggle {
                consentToggle
            }

            DuoButton("Agree and continue", style: .primary, isEnabled: agreed, action: onAgree)
                .macDefaultAction()
                .revealsOnTap(showsHint, reveal: revealSwitch)
                .accessibilityIdentifier("onboarding.agree")
                #if os(macOS)
                .accessibilityHint(agreed ? "Continues to what Merc can't do"
                                          : "Tick the box above to continue")
                #else
                .accessibilityHint(agreed ? "Continues to what Merc can't do"
                                          : "Turn on the switch above to continue")
                #endif

            if showsHint {
                GateRequiredControlHint(text: Self.switchHint, action: revealSwitch)
                    .accessibilityIdentifier("onboarding.consentHint")
            }

            #if os(macOS)
            NightTextButton("Not now", color: Night.ink2, action: onNotNow)
                .accessibilityIdentifier("onboarding.notNow")
            #else
            Button(action: onNotNow) {
                Text("Not now")
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("onboarding.notNow")
            #endif
        }
    }

    #if os(macOS)
    /// The agreement row on a Mac: a native checkbox that leads, with the
    /// sentence as its label, so the whole sentence is the click target and
    /// VoiceOver meets one checkbox named by it. The same words, binding and
    /// identifier as the iPhone's switch; full width, in line with the
    /// disclosure rows above it.
    private var consentToggle: some View {
        Toggle(isOn: $agreed) {
            Text(Self.toggleText)
                .nightFont(.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.checkbox)
        // The native checkbox, in Night's prominent indigo.
        .tint(Night.prominent)
        .accessibilityIdentifier("onboarding.consentToggle")
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BrandSpacing.md)
        // A lit row (SPEC.md §5.7).
        .nightLit(radius: Night.Radius.row)
        .overlay(
            RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous)
                .strokeBorder(agreed || highlightsSwitch ? BrandColor.accent : BrandColor.border,
                              lineWidth: highlightsSwitch ? 3 : (agreed ? 1.5 : 1))
        )
    }
    #else
    /// The agreement row. The sentence is part of the tap target, as a
    /// checkbox label is: a SwiftUI `Toggle` only flips on its switch, and a
    /// student who taps the sentence they just read got nothing. VoiceOver
    /// meets one switch, labelled with the sentence (the visible copy is
    /// hidden from it so it isn't read twice).
    private var consentToggle: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: BrandSpacing.sm))
            : AnyLayout(HStackLayout(alignment: .center, spacing: BrandSpacing.md))
        return layout {
            Text(Self.toggleText)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { agreed.toggle() }
                .accessibilityHidden(true)

            Toggle(Self.toggleText, isOn: $agreed)
                .labelsHidden()
                .tint(BrandColor.accent)
                .brandSwitch()
                .accessibilityIdentifier("onboarding.consentToggle")
        }
        .padding(BrandSpacing.md)
        .background(BrandColor.surface)
        // The onboarding cards' radius (Your path, the gate's lists).
        .clipShape(RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                .strokeBorder(agreed || highlightsSwitch ? BrandColor.accent : BrandColor.controlEdge,
                              lineWidth: highlightsSwitch ? 3 : (agreed ? 1.5 : 1))
        )
    }
    #endif

    private func revealSwitch() {
        revealRequest += 1
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { highlightsSwitch = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + GateReveal.highlightSeconds) {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { highlightsSwitch = false }
        }
    }
}

struct PausedView: View {
    let onReview: () -> Void

    var body: some View {
        GateRestScreen(
            mercState: .sleep,
            title: GateDraftCopy.pausedTitle,
            titleIdentifier: "onboarding.paused",
            message: GateDraftCopy.pausedMessage
        ) {
            EmptyView()
        } cta: {
            DuoButton("Review the agreement", style: .primary, action: onReview)
                .macDefaultAction()
                .accessibilityIdentifier("onboarding.review")
        }
    }
}

// MARK: - Limits

struct LimitsStep: View {
    let onAcknowledge: () -> Void
    /// Spec R2: "Got it" was tapped and the flow is checking (≤ 1.5 s)
    /// whether to land on Ask; the button rests until it knows.
    var isWaiting: Bool = false

    /// Shared with the card under the first answer and Settings.
    static let rows = MercLimits.rows

    static let subtitle = "Four things to keep in mind every time you chat."

    var body: some View {
        GateStepContainer(
            title: MercLimits.title,
            subtitle: Self.subtitle
        ) {
            VStack(alignment: .leading, spacing: BrandSpacing.lg) {
                ForEach(Self.rows, id: \.symbol) { row in
                    GateIconRow(symbol: row.symbol, text: row.text)
                }
            }
            .padding(BrandSpacing.lg)
            #if os(macOS)
            .nightLit(radius: Night.Radius.card)
            #else
            .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
            // On white the card is the page's colour. Clear at night.
            .overlay(RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                .strokeBorder(BrandColor.accentEdge(0, isControl: false), lineWidth: 1))
            #endif
            .padding(.top, BrandSpacing.sm)
        } cta: {
            DuoButton("Got it", style: .primary, action: onAcknowledge)
                .macDefaultAction()
                .disabled(isWaiting)
                // The first run's short wait for the coaching switch (≤ 1.5 s):
                // VoiceOver hears why the button rests, not just "dimmed".
                .accessibilityValue(isWaiting ? Text("Opening") : Text(""))
                .accessibilityIdentifier("onboarding.limitsAck")
        }
    }
}

/// One icon-and-sentence row of the gate's lists (Before you start, What
/// Merc can't do).
private struct GateIconRow: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: BrandSpacing.md) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                #if os(macOS)
                .foregroundStyle(Night.accentText)
                #else
                .foregroundStyle(BrandColor.accent)
                #endif
                .frame(width: 28)
                .accessibilityHidden(true)

            Text(text)
                #if os(macOS)
                .nightFont(.body)
                #else
                .font(BrandFont.body)
                #endif
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
