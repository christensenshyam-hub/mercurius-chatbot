import SwiftUI
import DesignSystem
import NetworkingKit

/// What the chat needs from the on-device study bank (Spec R2 Pass 3, spec
/// §6). ChatFeature never imports the Study feature: AppFeature hands the
/// chat model an object that implements this (`StudyBankModel`).
///
/// Everything here is opt-in and quiet. The chat works the same with no
/// study bank at all (nil), and "Merc asks" never depends on it.
@MainActor
public protocol StudyTopicSaving: AnyObject {
    /// The student chose "Save topics": the skill of a card they answer is
    /// saved with no extra tap.
    var savesTopics: Bool { get }
    /// The one-time "Save topics for practice?" invitation may be shown
    /// (never answered, never dismissed).
    var offersInvitation: Bool { get }
    func acceptSaving()
    /// "Not now": never asked again.
    func declineSaving()
    /// The skill of a card the student answered (the server marked it
    /// `bankEligible`). Never because a question was asked, a card arrived
    /// or another topic was saved. Saved only while saving is on; one
    /// encounter per answer, whatever follows it.
    func recordEncounter(skill: CoachSkill, conversationId: UUID?, messageId: UUID)
    /// The skill is in the saved bank, or the one that answer was saved
    /// under (the student may have changed its labels).
    func isSaved(skill: CoachSkill, messageId: UUID) -> Bool
    /// The individual Save action ("Save for review"): saves this one skill
    /// whatever the automatic choice, and puts it first in review. Its
    /// score is untouched. False: the device couldn't save it.
    @discardableResult
    func saveForReview(skill: CoachSkill, conversationId: UUID?, messageId: UUID) -> Bool
    /// A chat was deleted: its answers' links go (and what only they
    /// supported). `messageIds` are the thread's local message ids, so a link
    /// saved without the conversation id (a practice sheet) goes too.
    func forgetSources(conversationId: UUID, messageIds: Set<UUID>)
    /// "Merc was wrong" on this answer: everything derived from it counts
    /// for nothing (attempted practice items included) and its link goes.
    func invalidateDerived(messageId: UUID)
    /// Where a practice sheet's graded attempts go.
    func practiceResults(for launch: PracticeLaunch) -> any PracticeResultRecording
}

/// "Save topics for practice?" (spec §6): says what is stored, where, and how
/// to turn it off; "Save topics" or "Not now". Never a modal, never over an
/// answer or its card. Shared by the chat (below a finished exchange) and
/// Study (on its first visit).
public struct SaveTopicsInvitationCard: View {
    let onSave: () -> Void
    let onNotNow: () -> Void

    @Environment(\.brandLook) private var look
    private var isWhite: Bool { look == .white }

    public init(onSave: @escaping () -> Void, onNotNow: @escaping () -> Void) {
        self.onSave = onSave
        self.onNotNow = onNotNow
    }

    // Copy (pinned by tests).
    public static let title = "Save topics for practice?"
    public static let body = "Merc can keep a short label for a topic (like Chemistry · Limiting reactants) when you answer his question or save it, and your practice results, so Study can quiz you later. They are saved on this device, not your chats or photos. When you practice, the topic is sent to write the questions, with earlier practice questions so they don't repeat. If you start from a chat, your question is sent too (for a photo, Merc's answer to it as well). You can turn this off or clear them any time in Study."
    public static let saveLabel = "Save topics"
    public static let notNowLabel = "Not now"

    public var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Label(Self.title, systemImage: "bookmark")
                .font(isWhite ? BrandFont.body.weight(.medium) : BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .accessibilityAddTraits(.isHeader)
            Text(Self.body)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: BrandSpacing.sm) { buttons }
                VStack(alignment: .leading, spacing: BrandSpacing.xs) { buttons }
            }
            // 12 over the buttons on white.
            .padding(.top, isWhite ? BrandSpacing.xs : 0)
        }
        .padding(isWhite ? BrandSpacing.lg : BrandSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(SaveTopicsSurface())
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var buttons: some View {
        Button(action: onSave) {
            Text(Self.saveLabel)
                .font(BrandFont.caption.weight(.semibold))
                .padding(.vertical, 8)
                .padding(.horizontal, isWhite ? BrandSpacing.lg : BrandSpacing.md)
                .foregroundStyle(BrandColor.onAccent)
                .modifier(SaveTopicsButtonFill())
                .contentShape(Rectangle())
        }
        .pressStyle(on: look)
        .accessibilityHint("Saves short topic labels and practice results on this device")
        Button(action: onNotNow) {
            Text(Self.notNowLabel)
                .font(BrandFont.caption.weight(.semibold))
                .foregroundStyle(BrandColor.accentText)
                .padding(.horizontal, BrandSpacing.sm)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .pressStyle(on: look)
        .accessibilityHint("Nothing is saved. You won't be asked again.")
    }
}

private struct SaveTopicsSurface: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content.hairlineCard()
        } else {
            content
                .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.md))
                .overlay(RoundedRectangle(cornerRadius: BrandRadius.md).stroke(BrandColor.border, lineWidth: 1))
        }
    }
}

/// White's fill is the whole 44 points; before, a smaller capsule in them.
private struct SaveTopicsButtonFill: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content.frame(minHeight: 44).background(BrandColor.accent, in: RoundedRectangle(cornerRadius: 22, style: .circular))
        } else {
            content.background(BrandColor.accent, in: Capsule()).frame(minHeight: 44)
        }
    }
}
