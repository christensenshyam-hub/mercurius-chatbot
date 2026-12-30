import SwiftUI
import DesignSystem

/// The "lesson passed" celebration — a clouded backdrop, an animated check, and
/// a clear path forward. This is what the student sees the moment a lesson is
/// completed, in place of the raw `[…]` marker that used to leak into the
/// transcript. Presented as a full-screen layer inside `CurriculumLessonView`.
public struct LessonCompleteOverlay: View {
    /// Where the primary button leads. ChatFeature can't see the curriculum, so
    /// the host hands over plain values.
    public enum NextStop: Equatable, Sendable {
        case lesson(number: Int, title: String)
        /// The unit's check, offered once its last lesson is done. `unitNumber`
        /// is spelled as the curriculum spells it ("01").
        case unitTest(unitNumber: String, unitTitle: String)
    }

    /// The lesson just completed (shown as a subtitle).
    let lessonTitle: String
    /// Nil = nothing to go on to from here; "Back to lessons" becomes primary.
    let nextStop: NextStop?
    /// The lesson header's unit label ("UNIT 01") and lesson number, for the
    /// share card.
    let unitLabel: String?
    let lessonNumber: Int?
    let reduceMotion: Bool
    let exits: LessonCompleteExits
    /// A Basics lesson's completion (BEGINNER_GUIDE §2.6): "Try this today",
    /// the next lesson, and "That's enough for today". No share card and no
    /// week ring. nil is the Deep dive's celebration, unchanged.
    let basics: BasicsWrapUp?
    /// How much of the unit is done, for the white page's ring. nil: no ring.
    let unitShare: UnitShare?
    /// The lesson's optional game, on the white page.
    let practiceGame: PracticeGameOffer?
    /// Help lines came up in this lesson: a quiet page, with no ring, no
    /// confetti and no game.
    let isCalm: Bool
    @State private var copiedMessage = false
    #if os(iOS)
    @Environment(\.brandLook) private var look
    /// When the page came up: the ring and the confetti run from here.
    @State private var start = Date.now
    /// Where the confetti starts, in the window.
    @State private var burst: CGPoint?
    #endif
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// What this completion unlocked, under the headline (the host's slot).
    @Environment(\.lessonCompleteAccessory) private var accessory

    #if os(macOS)
    /// The Mac's card rises a little as it fades in, rather than sliding up
    /// from the bottom of the screen like the iPhone's sheet.
    @State private var sheetOffset: CGFloat = 40
    @State private var cardShown = false
    #else
    @State private var sheetOffset: CGFloat = 800
    #endif
    @State private var merc = MercMotion(isOffstage: true)
    @State private var share: ShareState = .rendering
    @State private var dismissalReported = false
    @ScaledMetric(relativeTo: .title) private var headlineSize: CGFloat = 27
    // The Mac's body size (`MacTypeRamp`): the Mac has no Dynamic Type.
    #if os(macOS)
    @ScaledMetric(relativeTo: .subheadline) private var subtitleSize: CGFloat = MacTypeRamp.body
    #else
    @ScaledMetric(relativeTo: .subheadline) private var subtitleSize: CGFloat = 13.5
    #endif
    /// The lesson flow's eyebrow size (the header's "UNIT 01 · LESSON 1 OF 4").
    @ScaledMetric(relativeTo: .caption2) private var eyebrowSize: CGFloat = 11

    private enum ShareState {
        case rendering
        case ready(LessonShareImage, preview: Image)
        case unavailable
    }

    /// `nextLessonNumber`/`nextLessonTitle` are the pre-`NextStop` spelling and
    /// map to `.lesson`; an explicit `nextStop` wins.
    init(
        lessonTitle: String,
        nextLessonNumber: Int? = nil,
        nextLessonTitle: String? = nil,
        nextStop: NextStop? = nil,
        unitLabel: String? = nil,
        lessonNumber: Int? = nil,
        reduceMotion: Bool,
        onNext: @escaping () -> Void,
        onBackToLessons: @escaping () -> Void,
        onDismiss: @escaping () -> Void,
        onCelebrationDismissed: (() -> Void)? = nil,
        basicsWrapUp: BasicsWrapUp? = nil,
        share: UnitShare? = nil,
        practiceGame: PracticeGameOffer? = nil,
        isCalm: Bool = false
    ) {
        self.lessonTitle = lessonTitle
        self.nextStop = nextStop ?? Self.nextStop(lessonNumber: nextLessonNumber, lessonTitle: nextLessonTitle)
        self.unitLabel = unitLabel
        self.lessonNumber = lessonNumber
        self.reduceMotion = reduceMotion
        self.basics = basicsWrapUp
        self.unitShare = share
        self.practiceGame = practiceGame
        self.isCalm = isCalm
        self.exits = LessonCompleteExits(
            onNext: onNext,
            onBackToLessons: onBackToLessons,
            onDismiss: onDismiss,
            onCelebrationDismissed: onCelebrationDismissed
        )
    }

    static func nextStop(lessonNumber: Int?, lessonTitle: String?) -> NextStop? {
        guard let lessonNumber, let lessonTitle else { return nil }
        return .lesson(number: lessonNumber, title: lessonTitle)
    }

    public var body: some View {
        #if os(macOS)
        // Night Studio's card (SPEC.md §5.6): the credential, the lesson's
        // key ideas, the week and the next stop, with "Done for now".
        NightLessonComplete(lessonTitle: lessonTitle, nextStop: nextStop, unitLabel: unitLabel,
                            lessonNumber: lessonNumber, reduceMotion: reduceMotion, exits: exits,
                            basics: basics)
        #else
        phoneBody
        #endif
    }

    private var phoneBody: some View {
        Group {
            #if os(iOS)
            if look == .white { whitePage } else { phoneSheet }
            #else
            phoneSheet
            #endif
        }
        .onAppear(perform: animateIn)
        .task { if basics == nil { await renderShareCard() } }
    }

    private var phoneSheet: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                // Dimmed scrim. Tapping it keeps the celebration out of the way
                // so the student can re-read the final feedback. Not while the
                // sheet holds what this completion unlocked (AI Basics'
                // certificate): the celebration doesn't come back, so a stray
                // tap would take the card for good. Its buttons still close it.
                Color.black.opacity(0.38)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { if accessory == nil { exit(.dismiss) } }
                    .accessibilityLabel("Dismiss")
                    .accessibilityHint("Keep reading the lesson")
                    .accessibilityHidden(accessory != nil)

                sheet
                    // Cap the sheet so a long title at large Dynamic Type scrolls
                    // instead of pushing the primary button off-screen. Bottom-
                    // aligned: a sheet shorter than the cap (both cards now
                    // size to fit) sits on the bottom edge, not in the middle.
                    .frame(maxHeight: geo.size.height * 0.86, alignment: .bottom)
                    .offset(y: sheetOffset)
            }
        }
    }

    /// The white page's parts that a lesson may leave out. Basics is always
    /// calm, and a lesson done before has nothing new to throw confetti for.
    struct Parts: Equatable {
        let hasRing: Bool
        let hasConfetti: Bool
        let hasCount: Bool
        let hasGame: Bool
    }

    var parts: Parts {
        let celebrates = basics == nil && !isCalm
        return Parts(hasRing: celebrates && unitShare != nil, hasConfetti: celebrates && unitShare?.hasGrown == true,
                     hasCount: basics == nil && unitShare != nil, hasGame: celebrates && practiceGame != nil)
    }

    /// A tap outside the sheet, or the white page's own button: the way back
    /// to the last reply. Not while the page holds what this completion
    /// unlocked: it doesn't come back.
    static func offersDismiss(holdsAccessory: Bool) -> Bool { !holdsAccessory }

    #if os(iOS)
    // MARK: - White

    /// A whole page, not a sheet: the ring, the words, what comes next, and
    /// the buttons pinned under them.
    private var whitePage: some View {
        GeometryReader { room in
            ViewThatFits(in: .vertical) {
                ForEach(whiteRings(in: room.size.width), id: \.self) { diameter in
                    whiteWords(ring: diameter)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ScrollView {
                    whiteWords(ring: whiteRings(in: room.size.width).last ?? 0)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicatorsFlash(onAppear: true)
                // Words that run on under the buttons fade out, so they read
                // as "there's more".
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [BrandColor.background.opacity(0), BrandColor.background],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 24)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                // Large words reach the close button's corner; the ring
                // doesn't, and needs the room.
                .padding(.top, offersDismiss && dynamicTypeSize.isAccessibilitySize ? Self.closeRoom : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { whiteFoot }
        .overlay(alignment: .topTrailing) { if offersDismiss { closeButton } }
        .background { BrandColor.background.ignoresSafeArea() }
        .overlay {
            if parts.hasConfetti, let burst {
                GeometryReader { page in
                    let frame = page.frame(in: .global)
                    LessonConfetti(start: start, origin: UnitPoint(x: (burst.x - frame.minX) / frame.width,
                                                                   y: (burst.y - frame.minY) / frame.height))
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
    }

    private var offersDismiss: Bool { Self.offersDismiss(holdsAccessory: accessory != nil) }

    private static let closeRoom: CGFloat = 56
    private static let columnWidth: CGFloat = 480

    /// The rings to try, largest first; 0 is Merc without one.
    private func whiteRings(in width: CGFloat) -> [CGFloat] {
        guard parts.hasRing, !dynamicTypeSize.isAccessibilitySize else { return [0] }
        let fitting = [296, 240, 184].filter { $0 <= width - 2 * BrandSpacing.xl }
        return fitting.isEmpty ? [184] : fitting
    }

    private func whiteWords(ring diameter: CGFloat) -> some View {
        VStack(spacing: 0) {
            whiteMerc(ring: diameter)
                .padding(.bottom, 20)
            VStack(spacing: BrandSpacing.sm) {
                Text(basics == nil ? "Nailed it!" : BasicsCopy.headline)
                    .brandType(.screenTitle)
                    .foregroundStyle(BrandColor.text)
                Text(basics == nil ? "Lesson complete · \(lessonTitle)" : lessonTitle)
                    .brandType(.answer)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(basics == nil ? accessibilitySummary : basicsAccessibilitySummary)

            if parts.hasCount, let unitShare {
                Text([unitLabel, unitShare.line].compactMap { $0 }.joined(separator: " · "))
                    .brandType(.label)
                    .foregroundStyle(BrandColor.label)
                    .multilineTextAlignment(.center)
                    .padding(.top, BrandSpacing.xs)
                    .accessibilityLabel(unitShare.spoken)
            }
            if let accessory { accessory.padding(.top, BrandSpacing.xl) }
            if let basics {
                if !basics.tryThisToday.isEmpty { tryThisTodayCard(basics).padding(.top, BrandSpacing.xl) }
            } else if let upNextLabel {
                VStack(spacing: BrandSpacing.xxs) {
                    Text("UP NEXT")
                        .brandType(.label)
                        .foregroundStyle(BrandColor.label)
                    Text(upNextLabel)
                        .brandType(.button)
                        .foregroundStyle(BrandColor.text)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // The button says it, with where it goes.
                .accessibilityHidden(true)
                .padding(.top, BrandSpacing.xl)
            }
            if parts.hasGame, let practiceGame {
                PracticeGameButton(practiceGame).padding(.top, BrandSpacing.lg)
            }
            if pinsOneButton { whiteButtons(.rest).padding(.top, BrandSpacing.xl) }
        }
        .padding(.horizontal, BrandSpacing.xl)
        .padding(.vertical, BrandSpacing.sm)
        .frame(maxWidth: Self.columnWidth)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func whiteMerc(ring diameter: CGFloat) -> some View {
        if diameter > 0, let unitShare {
            LessonRing(unitShare, merc: merc, diameter: diameter, start: start)
                .onGeometryChange(for: CGPoint.self) { ring in
                    let frame = ring.frame(in: .global)
                    return CGPoint(x: frame.midX, y: frame.midY + LessonRing.confettiDrop(diameter: diameter))
                } action: { point in
                    // Once it flies, it doesn't follow the page.
                    if burst == nil || Date.now.timeIntervalSince(start) < 0.7 { burst = point }
                }
        } else if showsMerc {
            MercHero(merc, .milestone, hasGlow: true, after: reduceMotion ? 0 : 0.2)
        }
    }

    /// The rest of the ways on follow the words at the accessibility sizes,
    /// where all of them pinned left no page.
    private var pinsOneButton: Bool { dynamicTypeSize.isAccessibilitySize }

    @ViewBuilder private func whiteButtons(_ part: ButtonPart) -> some View {
        if basics == nil { buttons(part) } else { basicsChoices(part) }
    }

    /// The way on, always in view.
    private var whiteFoot: some View {
        whiteButtons(pinsOneButton ? .main : .all)
        .padding(.horizontal, BrandSpacing.xl)
        .padding(.top, BrandSpacing.sm)
        .padding(.bottom, BrandSpacing.md)
        .frame(maxWidth: Self.columnWidth)
        .frame(maxWidth: .infinity)
        .background { BrandColor.background.ignoresSafeArea(edges: .bottom) }
    }

    private var closeButton: some View {
        Button { exit(.dismiss) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(BrandColor.textSecondary)
                .frame(width: 44, height: 44)
                // The page scrolls under it where it is long.
                .background(BrandColor.background, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(BrandPressStyle())
        .padding(.trailing, BrandSpacing.md)
        .padding(.top, BrandSpacing.md)
        .accessibilityLabel("Dismiss")
        .accessibilityHint("Keep reading the lesson")
        .accessibilityShowsLargeContentViewer {
            Label("Dismiss", systemImage: "xmark")
        }
        // The title is read first.
        .accessibilitySortPriority(-1)
    }
    #endif

    /// Merc bursts out over the sheet's top edge, except on a Basics sheet
    /// at accessibility sizes: there the sheet is tall and Merc would sit on
    /// the text (review 2026-10-22). The Deep dive's sheet is unchanged.
    private var showsMerc: Bool {
        basics == nil || !dynamicTypeSize.isAccessibilitySize
    }

    /// A bottom sheet with Merc (celebrating) bursting out over its top edge.
    private var sheet: some View {
        contentCard
            .overlay(alignment: .top) {
                if showsMerc {
                    MercHero(merc, .milestone, after: reduceMotion ? 0 : 0.2)
                        .offset(y: -69)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var contentCard: some View {
        if let basics {
            basicsCard(basics)
                .background(cardBackground)
        } else {
            // Sized to fit, like Basics' card: a ScrollView is greedy and
            // filled the 0.86 cap, leaving a third of the sheet empty. It
            // scrolls only when the content outgrows the cap (long titles,
            // large text).
            ViewThatFits(in: .vertical) {
                // At its own height: offered the whole cap, the stack would
                // hand the spare room to its flexible parts.
                deepDiveContent
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView { deepDiveContent }
                    .scrollBounceBehavior(.basedOnSize)
            }
            .background(cardBackground)
        }
    }

    private var deepDiveContent: some View {
            VStack(spacing: BrandSpacing.lg) {
                Color.clear.frame(height: 56)   // room for the bursting Merc

                VStack(spacing: BrandSpacing.xs) {
                    Text("Nailed it!")
                        .font(.system(size: headlineSize, weight: .black, design: .playful))
                        .foregroundStyle(BrandColor.successText)
                        .multilineTextAlignment(.center)
                    Text("Lesson complete · \(lessonTitle)")
                        .font(.system(size: subtitleSize, weight: .bold, design: .playful))
                        .foregroundStyle(BrandColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilitySummary)

                if let accessory { accessory }
                if let upNextLabel { upNext(upNextLabel) }
                buttons(.all)
            }
            .padding(.horizontal, BrandSpacing.xl)
            .padding(.top, BrandSpacing.lg)
            .padding(.bottom, BrandSpacing.xxl)
            .frame(maxWidth: .infinity)
    }

    // MARK: - Basics

    /// Basics' completion: a calm headline, "Try this today" (with Copy when
    /// it quotes a message), then the next lesson and a way to stop.
    ///
    /// When it all fits, one column, as before. When it doesn't (the larger
    /// text sizes older adults use), the two choices and "Your place is
    /// saved." are pinned to the bottom of the sheet, the way "Your path"
    /// pins its buttons, and only the headline and "Try this today" scroll
    /// above them, so "Next" and "That's enough for today" are never below
    /// the fold (review 2026-10-22).
    private func basicsCard(_ wrapUp: BasicsWrapUp) -> some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: BrandSpacing.lg) {
                basicsSummary(wrapUp)
                basicsChoices(.all)
            }
            .padding(.horizontal, BrandSpacing.xl)
            .padding(.top, BrandSpacing.lg)
            .padding(.bottom, BrandSpacing.xxl)
            .frame(maxWidth: .infinity)

            VStack(spacing: 0) {
                ScrollView {
                    basicsSummary(wrapUp)
                        .padding(.horizontal, BrandSpacing.xl)
                        .padding(.top, BrandSpacing.lg)
                        .padding(.bottom, BrandSpacing.md)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicatorsFlash(onAppear: true)
                // A line running under the pinned choices fades out rather
                // than being cut mid-line, so it reads as "there's more" (as
                // on the Mac's card).
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [BrandColor.surface.opacity(0), BrandColor.surface],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 24)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                Divider()
                basicsChoices(.all)
                    .padding(.horizontal, BrandSpacing.xl)
                    .padding(.top, BrandSpacing.md)
                    .padding(.bottom, BrandSpacing.xxl)
                    .frame(maxWidth: .infinity)
                    // Never squeezed: the scrolling part gives up the room,
                    // so the next lesson's whole title shows.
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The headline, what the completion unlocked (the course's last lesson:
    /// "You finished AI Basics") and "Try this today".
    private func basicsSummary(_ wrapUp: BasicsWrapUp) -> some View {
        VStack(spacing: BrandSpacing.lg) {
            // Room for Merc, when he shows.
            if showsMerc { Color.clear.frame(height: 56) }

            VStack(spacing: BrandSpacing.xs) {
                Text(BasicsCopy.headline)
                    .font(.system(size: headlineSize, weight: .black, design: .playful))
                    .foregroundStyle(BrandColor.successText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(lessonTitle)
                    .font(.system(size: subtitleSize, weight: .bold, design: .playful))
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(basicsAccessibilitySummary)

            if let accessory { accessory }
            if !wrapUp.tryThisToday.isEmpty {
                tryThisTodayCard(wrapUp)
            }
        }
    }

    /// The next lesson and a way to stop, then "Your place is saved."
    private func basicsChoices(_ part: ButtonPart) -> some View {
        VStack(spacing: BrandSpacing.sm) {
            if case .lesson(_, let title) = nextStop {
                if part != .rest {
                    BrandButton(BasicsCopy.next(title), style: .primary) { exit(.next) }
                        .accessibilityIdentifier("basics.complete.next")
                }
                if part != .main {
                    BrandButton(BasicsCopy.enough, style: .ghost) { exit(.backToLessons) }
                        .accessibilityIdentifier("basics.complete.enough")
                }
            } else if part != .rest {
                BrandButton(BasicsCopy.backToLessons, style: .primary) { exit(.backToLessons) }
            }
            if part != .main {
                Text(BasicsCopy.placeSaved)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, BrandSpacing.xs)
    }

    private func tryThisTodayCard(_ wrapUp: BasicsWrapUp) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Text(BasicsCopy.tryThisToday.uppercased())
                .font(isWhite ? BrandFont.caption.weight(.semibold) : BrandFont.caption)
                .tracking(isWhite ? 0 : 1.2)
                .foregroundStyle(BrandColor.accentText)
                .accessibilityAddTraits(.isHeader)
            Text(wrapUp.tryThisToday)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if let message = wrapUp.message {
                Button {
                    LessonPasteboard.copy(message)
                    copiedMessage = true
                } label: {
                    Label(copiedMessage ? BasicsCopy.copied : BasicsCopy.copy,
                          systemImage: copiedMessage ? "checkmark" : "doc.on.doc")
                        .font(BrandFont.bodyEmphasized)
                        .foregroundStyle(BrandColor.accentText)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .pressStyle(on: isWhite ? .white : .night)
                .accessibilityIdentifier("basics.complete.copy")
            }
        }
        .padding(.horizontal, isWhite ? 20 : BrandSpacing.md)
        .padding(.vertical, isWhite ? 18 : BrandSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(TryThisTodaySurface(isWhite: isWhite))
    }

    private var isWhite: Bool {
        #if os(iOS)
        look == .white
        #else
        false
        #endif
    }

    private var basicsAccessibilitySummary: String {
        if case .lesson(_, let title) = nextStop {
            return "Lesson complete: \(lessonTitle). Up next: \(title)."
        }
        return "Lesson complete: \(lessonTitle)."
    }

    @ViewBuilder private var cardBackground: some View {
        #if os(macOS)
        RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(BrandColor.surface)
            .shadow(color: .black.opacity(0.3), radius: 28, y: 10)
        #else
        UnevenRoundedRectangle(
            topLeadingRadius: 34, bottomLeadingRadius: 0,
            bottomTrailingRadius: 0, topTrailingRadius: 34, style: .continuous
        )
        .fill(BrandColor.surface)
        .ignoresSafeArea(edges: .bottom)
        // No shadow: the night look casts none (SPEC.md §2.6).
        #endif
    }

    private func upNext(_ label: String) -> some View {
        VStack(spacing: 2) {
            // Set like the lesson flow's other eyebrows (heavy rounded; the
            // KEY IDEA / EXAMPLE cards' tracking).
            Text("UP NEXT")
                .font(.system(size: eyebrowSize, weight: .heavy, design: .playful))
                .tracking(1.2)
                .foregroundStyle(BrandColor.accentText)
            Text(label)
                .font(BrandFont.roundedBodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, BrandSpacing.xs)
    }

    var upNextLabel: String? {
        switch nextStop {
        case .lesson(let number, let title):
            return "Lesson \(number) · \(title)"
        case .unitTest(let unitNumber, let unitTitle):
            return "Unit \(Self.displayUnitNumber(unitNumber)) check · \(unitTitle)"
        case nil:
            return nil
        }
    }

    /// Nil when there is no next stop.
    var primaryActionTitle: String? {
        switch nextStop {
        case .lesson:
            return "Next lesson"
        case .unitTest(let unitNumber, _):
            return "Take the Unit \(Self.displayUnitNumber(unitNumber)) check"
        case nil:
            return nil
        }
    }

    /// "01" reads as "Unit 1" in a sentence.
    private static func displayUnitNumber(_ unitNumber: String) -> String {
        Int(unitNumber).map(String.init) ?? unitNumber
    }

    /// Which of the page's buttons: the main one can stand apart from the rest.
    private enum ButtonPart { case all, main, rest }

    private func buttons(_ part: ButtonPart) -> some View {
        VStack(spacing: BrandSpacing.sm) {
            if let primaryActionTitle {
                if part != .rest {
                    // The reward surface's gradient button, like the intro's Continue.
                    DuoButton(primaryActionTitle, style: .primary) { exit(.next) }
                        // Its base plate is a shape that fills any spare height.
                        .fixedSize(horizontal: false, vertical: true)
                        #if os(macOS)
                        .keyboardShortcut(.defaultAction)
                        #endif
                }
                if part != .main {
                    shareButton
                    BrandButton("Back to lessons", style: .ghost) { exit(.backToLessons) }
                }
            } else {
                if part != .rest {
                    DuoButton("Back to lessons", style: .primary) { exit(.backToLessons) }
                        .fixedSize(horizontal: false, vertical: true)
                        #if os(macOS)
                        .keyboardShortcut(.defaultAction)
                        #endif
                }
                if part != .main { shareButton }
            }
        }
        .padding(.top, BrandSpacing.xs)
    }

    @ViewBuilder
    private var shareButton: some View {
        switch share {
        case .ready(let item, let preview):
            ShareLink(
                item: item,
                preview: SharePreview("Lesson complete · \(lessonTitle)", image: preview)
            ) {
                shareLabel
            }
            .buttonStyle(GhostLinkStyle())
            .accessibilityHint("Shares a picture of this finished lesson")
        case .rendering:
            // Holds the button's place so the sheet doesn't jump when the
            // image is ready. On white nothing shows there until then: a grey
            // "Share" would turn violet in the middle of the celebration.
            shareLabel
                .foregroundStyle(BrandColor.accentText)
                .opacity(isWhite ? 0 : 0.5)
                .accessibilityHidden(true)
        case .unavailable:
            EmptyView()
        }
    }

    private var shareLabel: some View {
        Label("Share", systemImage: "square.and.arrow.up")
            .brandType(.button, night: BrandFont.bodyEmphasized)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, BrandSpacing.lg)
    }

    private var accessibilitySummary: String {
        switch nextStop {
        case .lesson(let number, let title):
            return "Lesson complete: \(lessonTitle). Up next, lesson \(number): \(title)."
        case .unitTest(let unitNumber, let unitTitle):
            return "Lesson complete: \(lessonTitle). You finished this unit's lessons. "
                + "Up next, the Unit \(Self.displayUnitNumber(unitNumber)) check: \(unitTitle)."
        case nil:
            return "Lesson complete: \(lessonTitle). You finished this unit's lessons."
        }
    }

    private func exit(_ path: LessonCompleteExits.Path) {
        // The scrim stays tappable while the overlay fades out, so a second
        // tap can arrive; the host hears about the dismissal once.
        exits.take(path, reportDismissal: !dismissalReported)
        dismissalReported = true
    }

    private func animateIn() {
        #if os(iOS)
        // The answer that completed the lesson leaves the keyboard up, and
        // the white page needs the room.
        if look == .white {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        #endif
        #if os(macOS)
        guard !reduceMotion else { sheetOffset = 0; cardShown = true; return }
        withAnimation(.easeOut(duration: 0.25)) { cardShown = true }
        #else
        guard !reduceMotion else { sheetOffset = 0; return }
        #endif
        withAnimation(.timingCurve(0.2, 0.9, 0.3, 1.1, duration: 0.45)) { sheetOffset = 0 }
    }

    private func renderShareCard() async {
        // Rendering is synchronous main-actor work; let the sheet land first
        // so it can't hitch the entrance.
        if !reduceMotion { try? await Task.sleep(for: .milliseconds(650)) }
        guard !Task.isCancelled else { return }
        let card = LessonShareCard(lessonTitle: lessonTitle, unitLabel: unitLabel, lessonNumber: lessonNumber)
        if let rendered = card.renderShareable() {
            withAnimation(isWhite ? .easeOut(duration: 0.2) : nil) {
                share = .ready(rendered.item, preview: rendered.preview)
            }
        } else {
            share = .unavailable
        }
    }
}

/// The overlay's three ways out. Each runs its own action and then tells the
/// host the celebration is gone (the review prompt waits on that), so no path
/// can skip the report.
struct LessonCompleteExits {
    enum Path: CaseIterable {
        case next, backToLessons, dismiss
    }

    let onNext: () -> Void
    let onBackToLessons: () -> Void
    let onDismiss: () -> Void
    let onCelebrationDismissed: (() -> Void)?

    func take(_ path: Path, reportDismissal: Bool = true) {
        switch path {
        case .next: onNext()
        case .backToLessons: onBackToLessons()
        case .dismiss: onDismiss()
        }
        if reportDismissal { onCelebrationDismissed?() }
    }
}

private struct LessonCompleteAccessoryKey: EnvironmentKey {
    static var defaultValue: AnyView? { nil }
}

public extension EnvironmentValues {
    /// Shown on a lesson's complete screen, under its headline (both
    /// platforms): the host's slot for what this completion unlocked
    /// (AppFeature puts the "You finished AI Basics" card here when the
    /// course's last lesson earned its certificate). ChatFeature can't see
    /// the certificates, so the host fills it, as a unit check's
    /// `unitMasteryAccessory` is filled.
    var lessonCompleteAccessory: AnyView? {
        get { self[LessonCompleteAccessoryKey.self] }
        set { self[LessonCompleteAccessoryKey.self] = newValue }
    }
}

private struct TryThisTodaySurface: ViewModifier {
    let isWhite: Bool

    func body(content: Content) -> some View {
        if isWhite {
            content.quietCard()
        } else {
            content
                .background(BrandColor.background, in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                        .strokeBorder(BrandColor.border, lineWidth: 1)
                )
        }
    }
}

/// `BrandButton`'s ghost look for a control `BrandButton` can't wrap (a
/// `ShareLink`).
private struct GhostLinkStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.brandLook) private var look

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if look == .white {
            BrandButtonLook(.ghost).makeBody(configuration: configuration)
        } else {
            classicBody(configuration)
        }
    }

    private func classicBody(_ configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(BrandColor.accentText)
            .background(configuration.isPressed ? BrandColor.accentWash(0.15) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .interactiveSpring(response: 0.25, dampingFraction: 0.8),
                       value: configuration.isPressed)
    }
}

#if DEBUG
#Preview("With next lesson") {
    LessonCompleteOverlay(
        lessonTitle: "The alignment problem",
        nextStop: .lesson(number: 2, title: "Reward hacking & specification gaming"),
        unitLabel: "UNIT 05",
        lessonNumber: 1,
        reduceMotion: false,
        onNext: {}, onBackToLessons: {}, onDismiss: {}
    )
}

#Preview("Unit check next") {
    LessonCompleteOverlay(
        lessonTitle: "Review: ethics & alignment",
        nextStop: .unitTest(unitNumber: "05", unitTitle: "Ethics & Alignment"),
        unitLabel: "UNIT 05",
        lessonNumber: 4,
        reduceMotion: false,
        onNext: {}, onBackToLessons: {}, onDismiss: {}
    )
}

#Preview("Nothing next") {
    LessonCompleteOverlay(
        lessonTitle: "Review: ethics & alignment",
        reduceMotion: false,
        onNext: {}, onBackToLessons: {}, onDismiss: {}
    )
}
#endif
