import DesignSystem
import Foundation
import SwiftUI

/// "Your turn: one like it" (`yourTurnDefault`, R2 fixes section 8): the main
/// thing to do once a "Merc asks" card is over. The model says for which
/// card; the view only draws it, so it can be moved on its own.
extension ChatViewModel {
    /// Turn it on for this model (the host, from `R2Flags`). Off, the card
    /// keeps its own "Try one on your own" chip.
    public func configureYourTurn(isOn: Bool) { yourTurnOn = isOn }

    /// The card `messageId` belongs to just moved.
    func offerYourTurn(for messageId: UUID, before: CoachCardState?, after: CoachCardState?) {
        guard yourTurnOn, coachEnabled, before?.isClosed != true, let after, after.isClosed, !after.isInvalidated,
              after.practiceSkill != nil else { return }
        yourTurnMessageId = messageId
    }

    /// "Not now": it goes, and the card keeps a quiet "Try one on your own".
    public func declineYourTurn() { yourTurnMessageId = nil }

    /// One fresh problem on the card's skill, by the same path as the card's
    /// chip. Nil when the card no longer offers one.
    public func startYourTurn() -> PracticeLaunch? {
        guard let id = yourTurnMessageId else { return nil }
        yourTurnMessageId = nil
        return practiceLaunch(for: id)
    }
}

/// What the message list needs to draw it, inside the card it is for.
struct YourTurnOffer {
    /// `yourTurnDefault`: a closed card's own practice button is quiet, so
    /// the one main button is this one.
    var isOn = false
    /// `ChatViewModel.yourTurnMessageId`.
    var messageId: UUID?
    var onStart: () -> Void = {}
    var onNotNow: () -> Void = {}
}

struct YourTurnView: View {
    static let title = "Your turn: one like it"
    static let declineTitle = "Not now"

    let onStart: () -> Void
    let onNotNow: () -> Void

    @Environment(\.brandLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BrandButton(Self.title, action: onStart)
                .accessibilityHint("Starts one new problem on the same skill")
                .accessibilityIdentifier("yourturn.start")
            Button(action: onNotNow) {
                Text(Self.declineTitle)
                    .font(look == .white ? BrandFont.caption.weight(.semibold) : BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .pressStyle(on: look)
            .accessibilityIdentifier("yourturn.notnow")
        }
    }
}
