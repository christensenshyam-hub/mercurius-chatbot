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

    static func owner(lessonId: String, step: LessonStep) -> CastMember {
        guard let activity = step.activity else { return .merc }
        let isEvidence = activity.evidence != nil || evidenceSteps[lessonId]?.contains(step.id) == true
        return .performing(isEvidence ? .evidence : .general)
    }
}

extension EnvironmentValues {
    @Entry var isShortLessonPage = false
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

    private var standing: some View {
        HStack(alignment: .bottom, spacing: BrandSpacing.md) {
            // At the largest sizes the page is for the words.
            if dynamicTypeSize < .accessibility3 {
                CastView(member, cue, play: play, isResting: isResting)
            }
            CastLabel(member)
                .padding(.bottom, BrandSpacing.xs)
        }
    }
}
