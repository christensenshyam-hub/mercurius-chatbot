import SwiftUI
import DesignSystem
#if os(macOS)
import NetworkingKit
#endif

/// Shown when the chat has no messages. Offers a few starter prompts
/// so users don't stare at an empty input field wondering what to ask.
///
/// Suggestions are passed in by the host (typically `ChatView` reading
/// `ModePromptProvider.prompts(for: model.currentMode)`) so the chips
/// re-render whenever the active mode changes. Keeping the data flow
/// inside the parent — rather than letting EmptyChatView observe the
/// model directly — keeps this view dumb and previewable in isolation.
struct EmptyChatView: View {
    let suggestions: [String]
    /// Spec R2: an answer-first chat opens on the "What are you working on?"
    /// copy (§4). Off: today's greeting, unchanged.
    var answersFirst: Bool = false
    /// The iPhone chat's Merc. He is drawn by the stage around this view
    /// (`mercStage`); nil (previews, the Mac) leaves a still one.
    var merc: MercMotion? = nil
    /// `IdentityCopy`'s words for this chat. Nil: the greeting below.
    var lead: IdentityCopy.Lead? = nil
    /// The greeting and next step, under the intro (iPhone's Ask).
    var nextStep: AskNextStep? = nil
    /// The one-time "Try a prompt above, or type your own below." hint. It
    /// sits at the end of this scroll content, under the prompts it points
    /// at, rather than pinned above the composer where it took ~50 pt from
    /// an iPhone SE's prompts (AUD-50).
    var showsHint: Bool = false
    var onDismissHint: () -> Void = {}
    /// Whether anything of this page has gone under the top of it (iPhone).
    var onScrolled: (Bool) -> Void = { _ in }
    let onSuggestion: (String) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.brandLook) private var look

    #if os(macOS)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var introState: MercState = .idle
    /// Live Merc state so the intro mascot reacts (e.g. leans in while you type).
    var mercMood: MercMood = .neutral
    var mercActivity: MercActivity = .idle
    /// Night Studio: the chat's mode, whose purpose the intro says.
    var nightModeValue: ChatMode = .socratic
    /// Who the Mac shows here: Luna in a Discussion, Mars in a Debate.
    private var nightHost: CastMember { nightModeValue.host }

    /// This empty chat for `mode` (the Mac's Night intro says its purpose).
    func nightMode(_ mode: ChatMode, merc: MercMascotState) -> EmptyChatView {
        var view = self
        view.nightModeValue = mode
        view.mercMood = merc.mood
        view.mercActivity = merc.activity
        return view
    }
    #endif

    static let subtitle = "Your AI literacy tutor — here to help you think, not think for you."

    /// Spec R2 §4 first-run copy for an answer-first chat.
    static let answerFirstTitle = "What are you working on?"
    static let answerFirstSubtitle =
        "Type a question or snap a photo. I'll give you the answer, then ask one quick question about how it works."

    /// The stacked intro's subtitle, broken after the dash so the punchline
    /// stays whole ("…not think / for you." left an orphan on a 393 pt phone).
    static let stackedSubtitle = subtitle.replacingOccurrences(of: "— ", with: "—\n")

    /// Below this height (an iPhone SE's empty chat is ~380 pt) Merc sits
    /// beside his greeting at a smaller size, so the starter prompts — the
    /// next step — show without scrolling (AUD-50). Accessibility sizes keep
    /// the stacked layout and scroll.
    static let compactIntroThreshold: CGFloat = 440

    static func usesCompactIntro(height: CGFloat, dynamicTypeSize: DynamicTypeSize) -> Bool {
        !dynamicTypeSize.isAccessibilitySize && height > 0 && height < compactIntroThreshold
    }

    #if os(macOS)
    /// Night Studio (SPEC.md §5.4): Merc in his lamp, "Hi, I'm Merc", the
    /// mode's purpose, its four prompts as lit rows (a click sends, as
    /// before), and the one-time hint.
    var body: some View {
        ScrollView {
            VStack(spacing: Night.Space.section) {
                VStack(spacing: 10) {
                    switch nightHost {
                    case .luna:
                        CastView(.luna, .act, visible: 72)
                            .standsAtLunaLake(width: 240, isWholePage: false)
                            .padding(.top, 32)
                            .padding(.bottom, LunaLake.shore(240) - 10)
                    case .mars:
                        NightCastLamp(.mars, .act, size: 72)
                    default:
                        NightMercLamp(introState, size: 72, mood: mercMood, activity: mercActivity, antics: true)
                    }
                    Text(lead?.title ?? "Hi, I'm \(nightHost.name)")
                        .nightFont(.title)
                        .foregroundStyle(Night.ink)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text(lead?.detail ?? NightModeCopy.purpose(nightModeValue))
                        .nightFont(.callout)
                        .foregroundStyle(Night.ink2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 10) {
                    ForEach(suggestions, id: \.self) { prompt in
                        NightSuggestionRow(prompt: prompt, host: nightHost) { onSuggestion(prompt) }
                    }
                    if showsHint {
                        ChatInputHint(onDismiss: onDismissHint)
                            .clipShape(RoundedRectangle(cornerRadius: Night.Radius.row, style: .continuous))
                            .padding(.top, 4)
                            .transition(.opacity)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 32)
            .macReadableColumn()
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear {
            guard !reduceMotion, !Night.debugReduceMotion else { return }
            introState = .wave
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) { introState = .idle }
        }
    }
    #else
    var body: some View {
        // Wrapped in a ScrollView so that at accessibility Dynamic Type sizes
        // the intro + starter prompts remain reachable even when they exceed
        // the screen height.
        GeometryReader { geo in
            let compact = Self.usesCompactIntro(height: geo.size.height, dynamicTypeSize: dynamicTypeSize)
            ScrollView {
                VStack(spacing: compact ? BrandSpacing.lg : BrandSpacing.xl) {
                    Spacer(minLength: compact ? BrandSpacing.sm : BrandSpacing.lg)

                    if compact {
                        compactIntro
                    } else {
                        intro(width: geo.size.width)
                    }

                    if let nextStep { AskNextStepView(step: nextStep) }

                    VStack(spacing: BrandSpacing.sm) {
                        ForEach(suggestions, id: \.self) { prompt in
                            SuggestionButton(prompt: prompt) {
                                onSuggestion(prompt)
                            }
                        }
                        if showsHint {
                            ChatInputHint(onDismiss: onDismissHint)
                                .clipShape(RoundedRectangle(cornerRadius: look == .white ? BrandRadius.answer : BrandRadius.md,
                                                            style: .continuous))
                                .padding(.top, BrandSpacing.xs)
                                .transition(.opacity)
                        }
                    }

                    Spacer(minLength: compact ? BrandSpacing.md : BrandSpacing.xl)
                }
                .padding(.horizontal, BrandSpacing.lg)
                // The Mac's reading column, centred in a wide window.
                .macReadableColumn()
                .whitePageColumn()
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < -1 } action: { onScrolled($0) }
            }
            // The prompts fade out into the composer, as the thread does,
            // rather than the last card being sliced at a hard edge.
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 14)
                }
            }
        }
    }

    #endif

    /// Branded intro coach — Merc, the tutor, greeting the learner.
    private func intro(width: CGFloat) -> some View {
        // The largest text needs the room, as a short screen does.
        // Her lake is a night scene: not on a white page.
        let lake = performer == .luna && look != .white && !dynamicTypeSize.isAccessibilitySize ? width : nil
        return VStack(spacing: BrandSpacing.md) {
            mascot(size: MercSpec.artHeight(.landing), lake: lake)
                .padding(.top, lake == nil ? 0 : BrandSpacing.lg)
                .padding(.bottom, lake.map { LunaLake.shore(min($0, LunaLake.maxWidth)) - BrandSpacing.md } ?? 0)

            VStack(spacing: 4) {
                if saysWho { CastLabel(performer) }
                greeting(isCompact: false)
                    .multilineTextAlignment(.center)
                Text(theirs?.purpose ?? lead?.detail ?? (answersFirst ? Self.answerFirstSubtitle : Self.stackedSubtitle))
                    .font(purposeFont)
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, look == .white ? BrandSpacing.xxs : 0)
                    .padding(.horizontal, look == .white ? BrandSpacing.sm : 0)
            }
        }
    }

    /// The short-screen intro: a smaller Merc beside the greeting.
    private var compactIntro: some View {
        HStack(alignment: .center, spacing: BrandSpacing.md) {
            mascot(size: 84)

            VStack(alignment: .leading, spacing: 4) {
                if saysWho { CastLabel(performer) }
                greeting(isCompact: true)
                Text(theirs?.purpose ?? lead?.detail ?? (answersFirst ? Self.answerFirstSubtitle : Self.subtitle))
                    .font(purposeFont)
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A helper doesn't say hello as Merc: their chat opens with the words
    /// that explain it.
    private var theirs: ModeDescription? {
        switch performer {
        case .mars: return .description(for: .debate)
        case .luna: return .description(for: .discussion)
        default: return nil
        }
    }

    /// The name over the title, unless the title has it ("Hi, I'm Luna").
    private var saysWho: Bool { performer != .merc && performer != .luna }

    /// Whose chat it is, before anything is said (`ChatViewModel.castTask`).
    private var performer: CastMember { merc?.cast.member ?? .merc }

    @ViewBuilder
    private func mascot(size: CGFloat, lake: CGFloat? = nil) -> some View {
        if let merc {
            let place = Color.clear
                .frame(width: size * 160 / 180, height: size)
                .mercSpot(.home, fit: .fill, hasFloor: lake == nil)
            Group {
                if let lake { place.standsAtLunaLake(width: lake, isWholePage: lake <= LunaLake.maxWidth) } else { place.background { MercGlow(height: size) } }
            }
                .contentShape(Rectangle())
                .onLongPressGesture { merc.send(.longPressed) }
                .accessibilityHidden(true)
        } else {
            MercMascot(.idle, size: size, emphasis: .softGlow, idleLife: false)
                .accessibilityHidden(true)
        }
    }

    private var purposeFont: Font { look == .white ? .subheadline : BrandFont.caption }

    private func greeting(isCompact: Bool) -> some View {
        Text(performer == .luna ? "Hi, I'm Luna"
            : theirs?.title ?? lead?.title ?? (answersFirst ? Self.answerFirstTitle : "Hi, I'm Merc"))
            .brandType(isCompact ? .question : .lessonTitle, night: .system(.title2, design: .playful).weight(.heavy))
            .foregroundStyle(BrandColor.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SuggestionButton: View {
    let prompt: String
    let action: () -> Void

    @Environment(\.brandLook) private var look

    var body: some View {
        Button(action: action) {
            if look == .white { whiteLabel } else { nightLabel }
        }
        .pressStyle(on: look)
        .accessibilityLabel(prompt)
    }

    private var whiteLabel: some View {
        Text(prompt)
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.text)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 13)
            .padding(.horizontal, BrandSpacing.lg)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .controlSurface()
            .contentShape(RoundedRectangle(cornerRadius: BrandRadius.answer))
    }

    private var nightLabel: some View {
        HStack(spacing: BrandSpacing.sm) {
            Rectangle()
                .fill(BrandColor.spark)
                .frame(width: 3)
            Text(prompt)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, BrandSpacing.md)
                .padding(.trailing, BrandSpacing.md)
        }
        .frame(minHeight: 44)
        .background(BrandColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: BrandRadius.md))
        .macHoverHighlight(cornerRadius: BrandRadius.md)
    }
}

#if os(macOS)
/// One starter prompt on the Mac: a lit row with Night's hover and a
/// trailing arrow. A click sends it, as the iPhone's chip does.
private struct NightSuggestionRow: View {
    let prompt: String
    let host: CastMember
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(prompt)
                    .nightFont(.body)
                    .foregroundStyle(Night.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Night.ink3)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            .nightLit(radius: Night.Radius.row)
            .contentShape(RoundedRectangle(cornerRadius: Night.Radius.row, style: .continuous))
        }
        .buttonStyle(NightCardButtonStyle(cornerRadius: Night.Radius.row))
        .nightFocusRing(RoundedRectangle(cornerRadius: Night.Radius.row, style: .continuous))
        .help("Send this to \(host.name)")
        .accessibilityLabel(prompt)
    }
}
#endif
