import SwiftUI
import DesignSystem

/// A brief, inline progress reaction shown inside the coach card. Non-modal by
/// construction — it just swaps the card's line + plays a subtle Merc motion,
/// then the host clears it.
struct CoachReaction: Equatable {
    let copy: String
    let mood: MercMood
    let activity: MercActivity
}

/// A dedicated **coach** presence at the top of a lesson: Merc, large and fully
/// visible, alongside a short contextual line. This replaces the old
/// peek-behind-the-composer placement so Merc reads as a coach guiding the
/// lesson, not a sticker stuck to the input bar.
///
/// Steady by default — its only ambient motion is a one-time welcome wave that
/// settles to idle. When the host passes a `reaction` (a lesson-progress
/// moment), Merc briefly reacts in place (mood/activity motion + swapped copy)
/// without blocking the lesson below. Everything honors Reduce Motion.
struct MercCoachCard: View {
    let line: String
    var reaction: CoachReaction? = nil
    /// The lesson's live activity (thinking while the reply streams, etc.).
    /// Used when no reaction is showing — it both animates the coach in sync
    /// with the conversation and pauses the idle antics while Merc "works".
    var liveActivity: MercActivity = .idle
    /// Merc, or Mina where the lesson is hers (`LessonCast`).
    var performer = CastMember.merc
    /// The lesson has just opened: its first reply is there and nothing has
    /// been said to it.
    var opens = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif
    @State private var mercState: MercState = .idle
    // The Mac has no Dynamic Type; its eyebrow stays legible at 11 pt.
    #if os(macOS)
    @ScaledMetric(relativeTo: .caption2) private var eyebrowSize: CGFloat = 11
    #else
    @ScaledMetric(relativeTo: .caption2) private var eyebrowSize: CGFloat = 10
    #endif
    @ScaledMetric(relativeTo: .body) private var lineSize: CGFloat = 15

    #if os(macOS)
    /// Night Studio (SPEC.md §5.3): Merc anchored at the head of the lesson,
    /// in his lamp on the page (no card), with his line in reading type. A
    /// progress reaction swaps the line and the eyebrow, as before.
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            NightMercLamp(expression, size: 64, mood: reaction?.mood ?? .neutral,
                          activity: reaction?.activity ?? liveActivity, antics: true)
            VStack(alignment: .leading, spacing: 6) {
                NightEyebrow(reaction == nil ? "Your coach" : "Progress",
                             color: reaction?.mood == .celebrating ? Night.successText : Night.accentText)
                Text(displayLine)
                    .nightFont(.body)
                    .foregroundStyle(Night.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Your coach, Mercurius. \(displayLine)")
        .onAppear {
            guard reaction == nil, !reduceMotion, !Night.debugReduceMotion else { return }
            mercState = .wave
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
                mercState = .idle
            }
        }
    }
    #else
    var body: some View {
        Group {
            if look == .white { whiteCard } else { classicCard }
        }
        // Copy snaps (no muddy text overlap); the liveliness comes from Merc's
        // own pop motion, which already honors Reduce Motion.
        .accessibilityElement(children: .combine)
        .accessibilityLabel(performer == .merc ? "Your coach, Mercurius. \(displayLine)" : "\(performer.name). \(displayLine)")
        .onAppear {
            // Welcome wave only when no reaction is driving the card.
            guard reaction == nil, !reduceMotion else { return }
            mercState = .wave
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
                mercState = .idle
            }
        }
    }

    private static let whiteHeight: CGFloat = 84

    /// No panel: the coach stands on the page beside his line, in his own
    /// colours (Mina's in her lessons, on this card only).
    private var whiteCard: some View {
        HStack(alignment: .bottom, spacing: 14) {
            if performer == .merc {
                MercMascot(expression, size: MercSpec.artHeight(visible: Self.whiteHeight), emphasis: .softGlow,
                           mood: reaction?.mood ?? .neutral, activity: reaction?.activity ?? liveActivity,
                           idleAntics: true, pokeable: true)
                    .accessibilityHidden(true)
            } else {
                CastView(performer, cue, visible: Self.whiteHeight)
            }
            VStack(alignment: .leading, spacing: BrandSpacing.xxs) {
                Text(eyebrow)
                    .brandType(.hostName)
                    .foregroundStyle(eyebrowColor)
                Text(displayLine)
                    .brandType(.reading)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // A short line stands at his shoulder, not at his feet.
            .frame(maxWidth: .infinity, minHeight: Self.whiteHeight, alignment: .leading)
        }
        .padding(.horizontal, BrandSpacing.xl)
        .padding(.top, BrandSpacing.md)
        .padding(.bottom, BrandSpacing.xs)
        .brandHelper(performer == .merc ? nil : performer)
    }

    private var classicCard: some View {
        HStack(alignment: .center, spacing: BrandSpacing.md) {
            // Large + softGlow so the coach reads cleanly on the dark surface.
            // Idle antics + poke keep the coach alive between lesson turns
            // (both pause automatically whenever a reaction drives the card).
            if performer == .merc {
                MercMascot(
                    expression,
                    size: 108,
                    emphasis: .softGlow,
                    mood: reaction?.mood ?? .neutral,
                    activity: reaction?.activity ?? liveActivity,
                    idleAntics: true,
                    pokeable: true
                )
                .accessibilityHidden(true)
            } else {
                CastView(performer, cue)
                    .padding(.vertical, BrandSpacing.sm)
                    .padding(.trailing, BrandSpacing.xs)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(eyebrow)
                    .font(.system(size: eyebrowSize, weight: .heavy, design: .playful))
                    .tracking(1.2)
                    .foregroundStyle(eyebrowColor)
                Text(displayLine)
                    .font(.system(size: lineSize, weight: .bold, design: .playful))
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, BrandSpacing.sm)
        .padding(.horizontal, BrandSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                .fill(BrandColor.surfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                        .strokeBorder(reaction == nil ? BrandColor.border : strokeColor.opacity(0.5),
                                      lineWidth: 1)
                )
                .brandShadow(.card)
        )
        .padding(.horizontal, BrandSpacing.lg)
        .padding(.top, BrandSpacing.sm)
        .padding(.bottom, BrandSpacing.xs)
    }

    #endif

    // MARK: - Reaction-aware presentation

    /// During a reaction Merc shows a matching expression; otherwise the welcome /
    /// idle state. (Reaction always wins, so the welcome wave is only visible when
    /// no reaction is active.)
    private var expression: MercState {
        guard let reaction else { return mercState }
        switch reaction.mood {
        case .celebrating:            return .celebrate
        case .happy, .encouraging:    return .happy
        default:                      return mercState
        }
    }

    private var eyebrow: String {
        guard reaction == nil else { return "PROGRESS" }
        return performer == .merc ? "YOUR COACH" : performer.name.uppercased()
    }

    /// Her own gesture as the lesson opens; after that, what the chat does.
    private var cue: CastCue {
        if reaction != nil { return .pleased }
        switch liveActivity {
        case .aiThinking: return .working
        case .aiSpeaking: return .speaking
        default: return opens ? .act : .ready
        }
    }

    /// The eyebrow is text, so it takes the text tokens (AUD-21); the card's
    /// outline keeps the fill hues.
    private var eyebrowColor: Color {
        guard let reaction else { return BrandColor.accentText }
        return reaction.mood == .celebrating ? BrandColor.successText : BrandColor.accentText
    }

    private var strokeColor: Color {
        guard let reaction else { return BrandColor.accent }
        return reaction.mood == .celebrating ? BrandColor.success : BrandColor.accent
    }

    private var displayLine: String { reaction?.copy ?? line }
}
