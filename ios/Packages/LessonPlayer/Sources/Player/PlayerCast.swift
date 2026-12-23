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

/// A helper and their name, over the part of the step that is theirs.
struct HelperRow: View {
    let member: CastMember
    let cue: CastCue
    /// Someone else has the page: a still picture.
    var isResting = false
    var play = 0

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .bottom, spacing: BrandSpacing.md) {
            // At the largest sizes the page is for the words.
            if dynamicTypeSize < .accessibility3 {
                CastView(member, cue, play: play, isResting: isResting)
            }
            CastLabel(member)
                .padding(.bottom, BrandSpacing.xs)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.helper.\(member.rawValue)")
    }
}
