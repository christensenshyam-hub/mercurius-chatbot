import SwiftUI
import DesignSystem
import CurriculumFeature
import SettingsFeature

/// The first screen a user sees after the app finishes bootstrapping —
/// reimagined as a **Merc welcome moment** (the Duolingo pattern: the mascot
/// IS the front door, not a logo card).
///
/// On appear, a large Merc pops in with a spring, waves hello, and "speaks" a
/// greeting through a typewriter speech bubble that knows where the student
/// is (streak, this week, the next stop). He then keeps living — idle antics
/// every few seconds, a poke reaction on tap — while two chunky CTAs guide
/// the user into the two halves of the app:
///
/// - **The next stop** ("Start Lesson 1", "Continue · Lesson 3: …", "Take the
///   Unit 1 check") — opens it directly, over the learning path.
/// - **Chat with Merc** — opens the free Discussion chat (Chat tab), where
///   the last thread reopens. When that thread is recent and has a full
///   exchange it reads **Pick up your last chat**, with the thread's title
///   under it. On Basics it is **All Basics lessons** instead (the path):
///   the free chat is the student-focused Socratic tutor, which asks
///   questions back, and that is not what Basics teaches a chatbot does
///   (review 2026-10-22).
///
/// A unit check the student left behind when they moved on to the next
/// unit stays offered between the two, as a quieter text button. Once
/// Basics is finished the next-stop button is **Take the Deep dive**.
///
/// Above them, "This week · 1 of 2 lessons" tracks the weekly goal. One small
/// card (`HomeNotice`) may sit above Merc: the weekly nudges after the first
/// finished lesson, the daily streak reminder once a streak reaches 2 days,
/// or one gentle line when a streak has ended.
///
/// Motion is fully gated on Reduce Motion (everything renders settled, full
/// greeting shown instantly). At accessibility type sizes Merc shrinks so the
/// scaled text and CTAs keep the room. VoiceOver reads the complete greeting
/// immediately — never the mid-typewriter fragment.
///
/// The greeting follows `state`: a progress pull or streak seed that lands
/// after Home is up changes the words in place (`GreetingBubble`), so the
/// bubble never says "Your first lesson is ready" over a Continue button.
struct HomeView: View {

    // MARK: - Inputs

    private let state: HomeState
    private let onStartNext: () -> Void
    private let onStartChat: () -> Void
    /// Basics' second button: the list of Basics lessons.
    private let onOpenLessons: () -> Void
    /// The quieter "Take the Unit N check" button (`state.pendingCheck`).
    private let onStartPendingCheck: () -> Void
    /// The one-time offer or note, if any.
    private let notice: HomeNotice?
    private let onAcceptNotice: () -> Void
    private let onDismissNotice: () -> Void
    /// Home opened from the Home button in Ask's (Chat's) or Learn AI's
    /// header: the Done button that returns there. Nil when Home is the way
    /// in (a launch), where there is nothing to go back to.
    private let onDone: (() -> Void)?
    /// Daily Debate's compact card (`DailyDebateHomeCard`), under the brand
    /// row and apart from `notice`; nil while the server says off.
    private let dailyDebateCard: AnyView?

    init(
        state: HomeState,
        onStartNext: @escaping () -> Void,
        onStartChat: @escaping () -> Void,
        onOpenLessons: @escaping () -> Void = {},
        onStartPendingCheck: @escaping () -> Void = {},
        notice: HomeNotice? = nil,
        onAcceptNotice: @escaping () -> Void = {},
        onDismissNotice: @escaping () -> Void = {},
        onDone: (() -> Void)? = nil,
        dailyDebateCard: AnyView? = nil
    ) {
        self.state = state
        self.onStartNext = onStartNext
        self.onStartChat = onStartChat
        self.onOpenLessons = onOpenLessons
        self.onStartPendingCheck = onStartPendingCheck
        self.notice = notice
        self.onAcceptNotice = onAcceptNotice
        self.onDismissNotice = onDismissNotice
        self.onDone = onDone
        self.dailyDebateCard = dailyDebateCard
    }

    /// The way back when Home was opened from inside the app: "Done", in
    /// the bar's trailing spot, as Settings and the Progress hub close.
    static let doneTitle = "Done"
    static let doneHint = "Goes back to where you were"

    // MARK: - State

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(iOS)
    @Environment(\.brandLook) private var look
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.opening) private var opening
    #endif

    /// Entrance pop: Merc scales/slides in on appear (Reduce Motion: settled).
    @State private var entered = false
    /// The wave-hello that follows the entrance, settling to idle (antics then
    /// take over inside MercMascot).
    @State private var mercState: MercState = .idle
    /// Speech bubble visibility + typewriter progress.
    @State private var showBubble = false
    @State private var bubble = GreetingBubble()
    @State private var typeTask: Task<Void, Never>?
    /// The local hour the greeting's hello uses, read on appear, so the
    /// opener doesn't change under the student while Home is up.
    @State private var hour = Calendar.current.component(.hour, from: Date())

    /// What Merc should be saying for the state Home shows now.
    private var currentGreeting: String { state.greeting(hour: hour) }

    /// White pages: never on the Mac, or in the night look.
    private var isWhite: Bool {
        #if os(iOS)
        look == .white
        #else
        false
        #endif
    }

    /// Each part comes up into its place on white, and Merc's old entrance is
    /// all there is at night. VoiceOver would pass over a part that is still
    /// clear.
    private var arrives: Bool {
        #if os(iOS)
        look == .white && !reduceMotion && !voiceOver
        #else
        false
        #endif
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ZStack {
                BrandColor.background
                    .ignoresSafeArea()

                content
            }
            // Daily Debate opens over Home and recolors the window: Home
            // stays Merc's. (Outside the stack, the stack doesn't pass it on.)
            .brandTheme(.merc)
#if os(iOS)
            // The bar shows only to hold Done; Home as the way in stays
            // bar-free.
            .toolbar(onDone == nil ? .hidden : .visible, for: .navigationBar)
#endif
            .toolbar {
                if let onDone {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(Self.doneTitle, action: onDone)
                            .accessibilityHint(Self.doneHint)
                            .accessibilityIdentifier("home.done")
                    }
                }
            }
        }
        .tint(BrandAppearance.tint)
    }

    // MARK: - Layout

    private var content: some View {
        // GeometryReader lets the hero composition fill the WHOLE screen at
        // normal type sizes (Merc centered, CTAs down by the thumb) while
        // accessibility sizes fall back to a natural scroll.
        GeometryReader { geo in
            let compact = Self.isCompactHeight(geo.size.height)
            // An iPad held upright has room for the card and a full-size Merc.
            let crowded = (dailyDebateCard != nil && geo.size.height < 900)
                || (isWhite && notice != nil && geo.size.height < 800)
            // A 6.1-inch phone holds the card or the offer over the buttons,
            // not both.
            let noticeWaits = compact || (isWhite && dailyDebateCard != nil && geo.size.height < 800)
            ScrollView {
                VStack(spacing: 0) {
                    brandRow
                        .padding(.top, isWhite ? BrandSpacing.lg : BrandSpacing.md)
                        .modifier(rise(after: 0))

                    // Daily Debate sits under the brand row; on a short
                    // screen it waits under the CTAs, like the notice.
                    if let dailyDebateCard, !compact {
                        dailyDebateCard
                            .padding(.top, BrandSpacing.md)
                            .modifier(rise(after: 0.07))
                    }

                    if let notice, !noticeWaits {
                        noticeCard(notice)
                            .padding(.top, BrandSpacing.lg)
                            .modifier(rise(after: 0.07))
                            .transition(.opacity)
                    }

                    Spacer(minLength: compact ? BrandSpacing.md : BrandSpacing.xl)

                    speechBubble
                        .padding(.bottom, BrandSpacing.sm)

                    mercHero(size: Self.mercSize(compactHeight: compact,
                                                 accessibility: dynamicTypeSize.isAccessibilitySize,
                                                 crowded: crowded,
                                                 tight: crowded
                                                    && (notice != nil || state.pendingCheckTitle != nil)))

                    Spacer(minLength: compact ? BrandSpacing.lg : BrandSpacing.xxl)

                    ctaSection

                    // On a short screen the one-time offer or note waits
                    // under the CTAs, so it never pushes "Chat with Merc"
                    // below the fold (AUD-50).
                    if let notice, noticeWaits {
                        noticeCard(notice)
                            .padding(.top, BrandSpacing.lg)
                            .modifier(rise(after: 0.26))
                            .transition(.opacity)
                    }

                    if let dailyDebateCard, compact {
                        dailyDebateCard
                            .padding(.top, BrandSpacing.lg)
                            .modifier(rise(after: 0.26))
                    }

                }
                // Fixed, not a Spacer: the spare height goes around Merc, so
                // the CTAs sit down by the thumb (as GatePinnedCTA does).
                .padding(.bottom, BrandSpacing.xl)
                .padding(.horizontal, BrandSpacing.xl)
                .frame(maxWidth: .infinity)
                .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? nil : geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            // At accessibility sizes the CTAs can sit below the fold: flash
            // the indicator so the screen reads as scrollable.
            .scrollIndicatorsFlash(onAppear: dynamicTypeSize.isAccessibilitySize)
        }
        .onAppear(perform: enter)
        .onChange(of: currentGreeting) { _, line in follow(line) }
        .onDisappear { typeTask?.cancel() }
    }

    // MARK: - Pieces

    /// Compact brand identity up top — just the wordmark; Merc below carries
    /// the personality (and the monogram circle read as clutter next to him).
    @ViewBuilder private var brandRow: some View {
        #if os(iOS)
        if look == .white { whiteBrandRow } else { classicBrandRow }
        #else
        classicBrandRow
        #endif
    }

    #if os(iOS)
    /// In line with the cards and buttons under it.
    private var whiteBrandRow: some View {
        Text("Mercurius AI")
            .font(.system(.title3, weight: .semibold))
            .kerning(-0.6)
            .foregroundStyle(BrandColor.text)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: 420, alignment: .leading)
    }
    #endif

    private var classicBrandRow: some View {
        Text("Mercurius AI")
            .font(.system(.headline, design: .rounded).weight(.heavy))
            .foregroundStyle(BrandColor.text)
            // Decoration: the wordmark stops growing at xxxLarge so it never
            // takes the room the next-stop button needs (AUD F20).
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityAddTraits(.isHeader)
    }

    /// Merc's speech bubble with a typewriter reveal and a tail pointing down
    /// at him. The whole greeting is set once, clear where it isn't typed yet,
    /// so its lines break where they will and the bubble never reflows or
    /// shifts Merc/CTAs mid-type.
    private var speechBubble: some View {
        VStack(spacing: -1) {
            (bubbleText(bubble.shown).foregroundStyle(BrandColor.text)
                + bubbleText(bubble.untyped).foregroundStyle(.clear))
                .contentTransition(.opacity)  // a line that changes after it was said
            .padding(.vertical, isWhite ? BrandSpacing.md : BrandSpacing.sm)
            .padding(.horizontal, isWhite ? BrandSpacing.lg : BrandSpacing.md)
            .frame(maxWidth: 320)
            .background { bubbleShape }

            BubbleTail()
                .fill(BrandColor.surfaceElevated)
                .overlay { if !isWhite { BubbleTailEdges().stroke(BrandColor.border, lineWidth: 1) } }
                .frame(width: 18, height: 9)
        }
        // Merc's hello stops at AX2 so "Start Lesson 1" stays on the first
        // screen; VoiceOver still gets the whole line.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .opacity(showBubble ? 1 : 0)
        .scaleEffect(showBubble ? 1 : 0.9, anchor: .bottom)
        // VoiceOver hears the whole line, at once and once.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bubble.line)
        .accessibilityAddTraits(.isStaticText)
    }

    @ViewBuilder private var bubbleShape: some View {
        #if os(iOS)
        if look == .white {
            RoundedRectangle(cornerRadius: BrandRadius.card, style: .continuous).fill(BrandColor.surfaceElevated)
        } else {
            classicBubbleShape
        }
        #else
        classicBubbleShape
        #endif
    }

    private var classicBubbleShape: some View {
        RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
            .fill(BrandColor.surfaceElevated)
            .overlay(
                RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                    .strokeBorder(BrandColor.border, lineWidth: 1)
            )
            .brandShadow(.card)
    }

    private func bubbleText(_ string: String) -> Text {
        Text(string)
            .font(isWhite ? .body : .system(.subheadline, design: .rounded).weight(.semibold))
    }

    /// The star of the screen. Pops in with a spring, waves, then lives —
    /// idle antics + poke reaction come from MercMascot itself.
    private func mercHero(size: CGFloat) -> some View {
        MercMascot(mercState, size: size, emphasis: .softGlow,
                   idleAntics: true, pokeable: true)
            .scaleEffect(entered ? 1 : 0.4, anchor: .bottom)
            .opacity(entered ? 1 : 0)
            .offset(y: entered ? 0 : 36)
            #if os(iOS)
            // His place, not where his way in has him.
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).middle } action: { opening?.home = $0 }
            #endif
            .accessibilityHidden(true)
    }

    /// Below this height (an iPhone SE's screen is 647 pt inside its safe
    /// area) Home is "short": Merc shrinks and the reminder offer moves under
    /// the CTAs, so both CTAs fit above the fold (AUD-50). Every Face ID
    /// iPhone is taller.
    static let compactHeightThreshold: CGFloat = 700

    static func isCompactHeight(_ height: CGFloat) -> Bool {
        height > 0 && height < compactHeightThreshold
    }

    /// Merc's height: 216 pt on a tall screen, 150 at accessibility text
    /// sizes (the text needs the room), 120 on a short screen. `crowded`:
    /// the Daily Debate card sits above him, so he takes 150; `tight`: a
    /// notice or a unit check is there too, so he takes 120. "Chat with
    /// Merc" stays above the fold.
    static func mercSize(compactHeight: Bool, accessibility: Bool, crowded: Bool = false, tight: Bool = false) -> CGFloat {
        if compactHeight || tight { return 120 }
        return accessibility || crowded ? 150 : 216
    }

    /// The week ring over two chunky Duolingo-style CTAs: the next stop first
    /// (the growth loop), chat second.
    private var ctaSection: some View {
        VStack(spacing: isWhite ? 10 : BrandSpacing.md) {
            if state.showsWeek {
                weekRow
                    .modifier(rise(after: 0.2))
                if let line = state.studyDaysLine {
                    Text(line)
                        .brandType(.label, night: BrandFont.roundedCaption)
                        .foregroundStyle(BrandColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                        .modifier(rise(after: 0.2))
                }
            } else if let line = state.basicsProgressLine {
                // Basics: lessons finished, in words — no ring, no goal.
                Text(line)
                    .brandType(.label, night: BrandFont.roundedCaption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .modifier(rise(after: 0.2))
            }

            DuoButton(state.primaryActionTitle, style: .primary, action: onStartNext)
                .accessibilityHint(state.primaryActionHint)
                .accessibilityIdentifier("home.nextStop")
                .modifier(rise(after: 0.2))

            // A unit check left behind when the student moved on: still one
            // tap away, but quieter than the next lesson.
            if let checkTitle = state.pendingCheckTitle {
                BrandButton(checkTitle, style: .ghost, action: onStartPendingCheck)
                    .accessibilityHint(HomeState.pendingCheckHint)
                    .accessibilityIdentifier("home.pendingCheck")
                    .modifier(rise(after: 0.2))
            }

            if state.track == .basics {
                DuoButton(HomeState.basicsSecondaryTitle, style: .secondary, action: onOpenLessons)
                    .accessibilityHint(HomeState.basicsSecondaryHint)
                    .accessibilityIdentifier("home.allLessons")
                    .modifier(rise(after: 0.26))
            } else {
                VStack(spacing: BrandSpacing.xs) {
                    DuoButton(state.chatActionTitle, style: .secondary, action: onStartChat)
                        .accessibilityLabel(state.chatActionAccessibilityLabel)
                        .accessibilityHint(state.chatActionHint)
                        .accessibilityIdentifier("home.chat")
                    // The thread's own title, so "your last chat" has a name.
                    // VoiceOver hears it in the button's label instead.
                    if let caption = state.lastChatCaption {
                        Text(caption)
                            .brandType(.label, night: BrandFont.roundedCaption)
                            .foregroundStyle(BrandColor.textSecondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity)
                            .accessibilityHidden(true)
                    }
                }
                .modifier(rise(after: 0.26))
            }
        }
        // Cap the CTA width on larger devices (iPad) so the buttons
        // don't stretch across the entire screen.
        .frame(maxWidth: 420)
        // Pin to ideal height: inside the screen-filling VStack the spare
        // vertical space must go to the Spacers — without this, DuoButton's
        // flexible 3D shadow plate absorbs it and stretches into a slab.
        .fixedSize(horizontal: false, vertical: true)
    }

    /// "This week · 1 of 2 lessons" with a small progress ring (the
    /// GamifiedTopBar level-ring pattern). At accessibility sizes the ring
    /// stacks above the wrapped label instead of floating beside it.
    private var weekRow: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: BrandSpacing.xs))
            : AnyLayout(HStackLayout(spacing: BrandSpacing.sm))
        return layout {
            ZStack {
                // The empty track: Night's hairline, as on the Mac's Today
                // ring (surfaceElevated all but vanished on the canvas).
                Circle()
                    .stroke(BrandColor.border, lineWidth: 4)
                Circle()
                    .trim(from: 0, to: state.weekProgress)
                    .stroke(BrandGradient.mercHorizontal, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 22, height: 22)

            Text(state.weekLabel)
                .brandType(.label, night: BrandFont.roundedCaption)
                .foregroundStyle(BrandColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        // Secondary chrome: stops growing at AX2 (VoiceOver has the full label).
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.weekAccessibilityLabel)
    }

    /// The one-time offer (weekly nudges, the daily streak reminder) or the
    /// line about an ended streak. Compact, above Merc, so it never pushes
    /// the CTAs out of reach.
    @ViewBuilder
    private func noticeCard(_ notice: HomeNotice) -> some View {
        if notice.acceptTitle == nil {
            streakEndedLine(notice)
        } else {
            offerCard(notice)
        }
    }

    private func offerCard(_ notice: HomeNotice) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(alignment: .top, spacing: BrandSpacing.sm) {
                Image(systemName: notice.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isWhite ? BrandColor.accentText : BrandColor.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.title)
                        .font(BrandFont.roundedBodyEmphasized)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = notice.detail {
                        Text(detail)
                            .font(BrandFont.caption)
                            .foregroundStyle(BrandColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            let buttons = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: BrandSpacing.xs))
                : AnyLayout(HStackLayout(spacing: BrandSpacing.sm))
            buttons {
                BrandButton(notice.acceptTitle ?? "", style: .primary, action: onAcceptNotice)
                    .accessibilityIdentifier("\(notice.identifier).accept")
                BrandButton(HomeNotice.notNowTitle, style: .ghost, action: onDismissNotice)
                    .accessibilityIdentifier("\(notice.identifier).dismiss")
            }
        }
        .padding(isWhite ? BrandSpacing.lg : BrandSpacing.md)
        .frame(maxWidth: 420, alignment: .leading)
        .background(noticeBackground)
    }

    /// One gentle line and a close button: no button to press on, Home's
    /// own buttons are the way to start again.
    private func streakEndedLine(_ notice: HomeNotice) -> some View {
        HStack(alignment: .center, spacing: BrandSpacing.sm) {
            Image(systemName: notice.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(BrandColor.label)
                .accessibilityHidden(true)
            Text(notice.title)
                .font(BrandFont.roundedCaption)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismissNotice) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BrandColor.label)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(HomeNotice.dismissLabel)
            .accessibilityIdentifier("\(notice.identifier).dismiss")
        }
        .padding(.leading, BrandSpacing.md)
        .padding(.vertical, BrandSpacing.xxs)
        .frame(maxWidth: 420, alignment: .leading)
        .background(noticeBackground)
    }

    private var noticeBackground: some View {
        let radius = isWhite ? BrandRadius.card : BrandRadius.lg
        return RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(BrandColor.surface)
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(BrandColor.border, lineWidth: 1)
            )
    }

    // MARK: - Entrance choreography

    private func rise(after delay: TimeInterval) -> Rise {
        Rise(isUp: entered || !arrives, delay: arrives ? delay : nil)
    }

    /// Up 24 points into its place. A clear view takes no taps, so nothing to
    /// press waits longer than about a quarter of a second.
    private struct Rise: ViewModifier {
        let isUp: Bool
        /// Nil: it is simply there.
        let delay: TimeInterval?

        func body(content: Content) -> some View {
            content
                .opacity(isUp ? 1 : 0)
                .offset(y: isUp ? 0 : 24)
                .animation(delay.map { .easeOut(duration: 0.35).delay($0) }, value: isUp)
        }
    }

    private func enter() {
        let hour = Calendar.current.component(.hour, from: Date())
        self.hour = hour
        let line = state.greeting(hour: hour)
        guard !reduceMotion else {
            // Reduce Motion: no pop, no wave, no typewriter — everything
            // renders settled with the full greeting.
            entered = true
            showBubble = true
            bubble.showWhole(line)
            return
        }
        bubble.begin(line)
        withAnimation(.spring(response: 0.55, dampingFraction: 0.68)) {
            entered = true
        }
        mercState = .wave
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
            mercState = .idle
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
                showBubble = true
            }
            startTyping()
        }
    }

    /// Types the bubble's line from its start. It reads the line on every
    /// character, so a line that changes mid-type is typed to its own end.
    private func startTyping() {
        typeTask?.cancel()
        bubble.begin(bubble.line)
        typeTask = Task { @MainActor in
            while !bubble.isFullyTyped {
                try? await Task.sleep(for: .seconds(0.024))
                guard !Task.isCancelled else { return }
                bubble.typeNext()
            }
        }
    }

    /// The state under Home changed what Merc should say (a late progress
    /// pull or streak seed). Swap the words without replaying the entrance:
    /// a line already said in full crossfades to the new one (instantly
    /// under Reduce Motion); one mid-type is typed on into the new line.
    private func follow(_ line: String) {
        var next = bubble
        switch next.follow(line, bubbleShown: showBubble) {
        case .none:
            return
        case .inPlace:
            bubble = next
        case .crossfade:
            if reduceMotion {
                bubble = next
            } else {
                withAnimation(.easeInOut(duration: 0.3)) { bubble = next }
            }
        }
    }

}

/// The little downward triangle hanging off the speech bubble (filled; its
/// top edge tucks 1pt under the bubble to hide the seam).
private struct BubbleTail: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// Just the tail's two slanted edges, for the border stroke — stroking the
/// closed triangle would redraw its top edge straight across the bubble
/// seam and make the tail read as a separate pasted-on shape.
private struct BubbleTailEdges: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return p
    }
}

// MARK: - Preview

#if DEBUG
@MainActor
private func previewState(streak: Int = 0) -> HomeState {
    let suite = "preview.home.\(streak)"
    UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    let progress = CurriculumProgressStore(
        preferences: UserDefaultsPreferenceStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
    )
    return HomeState.build(streak: streak, progress: progress)
}

#Preview("Light") {
    HomeView(state: previewState(), onStartNext: {}, onStartChat: {}, notice: .weeklyReminders)
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    HomeView(state: previewState(streak: 5), onStartNext: {}, onStartChat: {}, notice: .streakReminder)
        .preferredColorScheme(.dark)
}

#Preview("Streak ended") {
    HomeView(state: previewState(), onStartNext: {}, onStartChat: {}, notice: .streakEnded(days: 5))
}

#Preview("Opened from Learn AI") {
    HomeView(state: previewState(), onStartNext: {}, onStartChat: {}, onDone: {})
}

#Preview("Accessibility XXL") {
    HomeView(state: previewState(), onStartNext: {}, onStartChat: {}, notice: .weeklyReminders)
        .environment(\.dynamicTypeSize, .accessibility3)
}
#endif
