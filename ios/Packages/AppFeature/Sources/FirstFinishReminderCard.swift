import SwiftUI
import DesignSystem
import PersistenceKit

/// The reminder offer on the student's very first lesson-complete sheet
/// (`ReminderCardStore.firstFinishOffer`), in the sheet's accessory slot
/// (`CertificateLessonSlot`). The words are Home's own offer cards'
/// (`HomeNotice`): the Deep dive is asked about the daily streak reminder
/// (under a "Day 1" flame row while the streak really is one day), Basics
/// about the weekly nudges (no streak there). Compact enough for an iPhone
/// SE's sheet. Once answered it folds to one line ("Reminder set") or goes.
struct FirstFinishReminderCard: View {
    /// Where the offer stands. Held by the slot, outside the sheet's
    /// fits-or-scrolls layout, so a re-layout never brings back an answered
    /// offer.
    enum Phase: Equatable {
        case offered
        /// "Remind me" was tapped: iOS may be asking for permission.
        case asking
        /// The reminder is on.
        case set
        /// "Not now", or iOS said no: nothing more to show.
        case closed
    }

    static let dayOneTitle = "Day 1"
    /// `StreakDisplay(count: 1).heroMessage` (EngagementFeature keeps the
    /// type internal), so the Progress hero and this row agree.
    static let dayOneLine = "You're on the board. Come back tomorrow to keep it going."
    static let reminderSetTitle = "Reminder set"

    let offer: HomeNotice
    /// The flame row: the Deep dive's offer while the live streak is 1.
    let showsDayOne: Bool
    let phase: Phase
    let onAccept: () -> Void
    let onDecline: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        switch phase {
        case .offered, .asking: offerCard
        case .set: confirmation
        case .closed: EmptyView()
        }
    }

    private var offerCard: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            if showsDayOne { dayOneRow }
            HStack(alignment: .top, spacing: BrandSpacing.sm) {
                Image(systemName: offer.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(BrandColor.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(offer.title)
                        .font(BrandFont.roundedBodyEmphasized)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = offer.detail {
                        Text(detail)
                            .font(BrandFont.caption)
                            .foregroundStyle(BrandColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            let buttons = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: BrandSpacing.xs))
                : AnyLayout(HStackLayout(spacing: BrandSpacing.sm))
            buttons {
                BrandButton(offer.acceptTitle ?? "", style: .primary, isEnabled: phase == .offered,
                            action: onAccept)
                    .accessibilityIdentifier("lessonComplete.reminderOffer.accept")
                BrandButton(HomeNotice.notNowTitle, style: .ghost, isEnabled: phase == .offered,
                            action: onDecline)
                    .accessibilityIdentifier("lessonComplete.reminderOffer.dismiss")
            }
        }
        .padding(BrandSpacing.md)
        .frame(maxWidth: 420, alignment: .leading)
        .background(background)
        .accessibilityIdentifier("lessonComplete.reminderOffer")
        // A reminder offer is this launch's ask, like Home's card: no review
        // prompt on top of it later in the launch (`ReviewPromptPolicy`).
        .onAppear { ReviewPromptLaunch.noteReminderAsk() }
    }

    private var dayOneRow: some View {
        // At accessibility sizes the line goes under "Day 1": three across
        // would squeeze it to a word per line.
        let row = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: BrandSpacing.xs))
        return row {
            HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.xs) {
                Image(systemName: "flame.fill")
                    .foregroundStyle(BrandColor.streakFlame)
                    .accessibilityHidden(true)
                Text(Self.dayOneTitle)
                    .font(BrandFont.roundedBodyEmphasized)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize()
            }
            Text(Self.dayOneLine)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var confirmation: some View {
        Label(Self.reminderSetTitle, systemImage: "checkmark.circle.fill")
            .font(BrandFont.roundedCaption)
            .foregroundStyle(BrandColor.textSecondary)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("lessonComplete.reminderOffer.set")
    }

    private var background: some View {
        RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
            .fill(BrandColor.background)
            .overlay(
                RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                    .strokeBorder(BrandColor.border, lineWidth: 1)
            )
    }
}

#if DEBUG
#Preview("Deep dive, day 1") {
    FirstFinishReminderCard(offer: .streakReminder, showsDayOne: true, phase: .offered,
                            onAccept: {}, onDecline: {})
        .padding()
}

#Preview("Basics") {
    FirstFinishReminderCard(offer: .weeklyReminders, showsDayOne: false, phase: .offered,
                            onAccept: {}, onDecline: {})
        .padding()
}
#endif
