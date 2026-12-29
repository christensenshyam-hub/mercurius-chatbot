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
enum LessonColumn {
    static let width: CGFloat = 640
    static let margin = BrandSpacing.lg
    static let spacing = BrandSpacing.lg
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
    @Environment(\.playerHandoff) private var handoff

    var body: some View {
        Group {
            // Sol comes when he is asked for, and the page scrolls to him.
            if isShort, member != .sol { slim } else { standing }
        }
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
    static func firstSeat(on page: CGRect) -> CGRect {
        let column = min(page.width - LessonColumn.margin * 2, LessonColumn.width), height = MercSpec.size(.asking).target
        return CGRect(x: page.midX - column / 2, y: page.minY + LessonColumn.margin + LessonColumn.spacing,
                      width: CastView.width(visible: height, .mina), height: height)
    }

    private var cameInFull: Bool { handoff?.cameInFull == member }

    private var standing: some View {
        HStack(alignment: .bottom, spacing: BrandSpacing.md) {
            // At the largest sizes the page is for the words.
            if dynamicTypeSize < .accessibility3 {
                let isAway = handoff?.isAway(member) == true
                CastView(member, cameInFull && cue == .act ? .ready : cue, play: play, isResting: isResting || isAway)
                    .opacity(isAway ? 0 : 1)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { handoff?.seats[member] = $0 }
            }
            CastLabel(member)
                .padding(.bottom, BrandSpacing.xs)
        }
    }
}
