import DesignSystem
import SwiftUI

/// Whose step it is. Mina has the ones where the job is to check a claim or
/// what is offered for it; the other steps have nobody, as before.
enum PlayerCast {
    /// Steps that are about evidence and carry none on the page. Named here,
    /// not worked out from their words.
    static let evidenceSteps: [String: Set<String>] = [
        "u1_l3": ["claim-state", "testable-claim", "best-check", "transfer"],
    ]

    /// The step Mina walks in with, once a lesson. The first step is hers too,
    /// but there nobody has been on the page before her.
    static let entrances = ["u1_l3": "testable-claim"]

    static func owner(lessonId: String, step: LessonStep) -> CastMember {
        guard let activity = step.activity else { return .merc }
        let isEvidence = activity.evidence != nil || evidenceSteps[lessonId]?.contains(step.id) == true
        return .performing(isEvidence ? .evidence : .general)
    }
}

extension EnvironmentValues {
    @Entry var isShortLessonPage = false
}

/// A step's column on the lesson page.
struct LessonColumn: Equatable {
    static let width: CGFloat = 640

    let margin: CGFloat
    /// Between the parts of a step, and over the first.
    let spacing: CGFloat
    let top: CGFloat
    /// How tall Mina stands.
    let helper: CGFloat

    static let classic = LessonColumn(margin: BrandSpacing.lg, spacing: BrandSpacing.lg, top: BrandSpacing.lg, helper: MercSpec.size(.asking).target)
    static let white = LessonColumn(margin: BrandSpacing.xl, spacing: 22, top: 0, helper: 84)

    static func of(_ look: BrandLook) -> LessonColumn { look == .white ? white : classic }

    /// The page the scenes play over: they are the white iPhone's alone.
    static var underScenes: LessonColumn {
        #if os(iOS)
        white
        #else
        classic
        #endif
    }
}

/// A helper and their name, over the part of the step that is theirs.
struct HelperRow: View {
    let member: CastMember
    let cue: CastCue
    /// Someone else has the page: a still picture.
    var isResting = false
    var play = 0

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isShortLessonPage) private var isShort
    @Environment(\.brandLook) private var look

    var body: some View {
        Group {
            // Sol comes when he is asked for, and the page scrolls to him.
            if isShort, member != .sol { slim } else { standing }
        }
        // The figure's own canvas is wider than what is drawn, and VoiceOver's
        // box ran off the page.
        .contentShape(.accessibility, Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.helper.\(member.rawValue)")
    }

    /// One line, still, with the room around it taken in.
    private var slim: some View {
        HStack(spacing: BrandSpacing.sm) {
            if dynamicTypeSize < .accessibility3 { CastBadge(member) }
            CastLabel(member)
        }
        .padding(.vertical, -BrandSpacing.md)
    }

    /// Where they stand when their row is the first thing of a step, on a page
    /// that hasn't been scrolled.
    static func firstSeat(on page: CGRect, in column: LessonColumn = .underScenes) -> CGRect {
        let width = min(page.width - column.margin * 2, LessonColumn.width)
        return CGRect(x: page.midX - width / 2, y: page.minY + column.top + column.spacing,
                      width: CastView.width(visible: column.helper, .mina), height: column.helper)
    }

    private var standing: some View {
        HStack(alignment: look == .white ? .center : .bottom, spacing: look == .white ? 14 : BrandSpacing.md) {
            // At the largest sizes the page is for the words.
            if dynamicTypeSize < .accessibility3 {
                HelperFigure(member: member, cue: cue, isResting: isResting, play: play, visible: LessonColumn.of(look).helper)
            }
            CastLabel(member)
                .padding(.bottom, look == .white ? 0 : BrandSpacing.xs)
        }
    }
}

/// The helper themselves. The scene that brings them in ends on this very
/// place, and draws them until then.
struct HelperFigure: View {
    let member: CastMember
    let cue: CastCue
    var isResting = false
    var play = 0
    let visible: CGFloat

    @Environment(\.playerHandoff) private var handoff

    private var cameInFull: Bool { handoff?.cameInFull == member }

    var body: some View {
        let isAway = handoff?.isAway(member) == true
        CastView(member, cameInFull && cue == .act ? .ready : cue, visible: visible, play: play, isResting: isResting || isAway)
            .opacity(isAway ? 0 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { handoff?.seats[member] = $0 }
    }
}
