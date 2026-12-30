import SwiftUI
import DesignSystem

/// The reminder ask on a finished debate's result: once, after the first
/// finished debate (`DailyDebateReminderOffer`), with a time the student
/// picks. Modelled on PR #117's `FirstFinishReminderCard` (the lesson-complete
/// offer, not merged yet): the same offered → asking → set / closed phases
/// and the same compact card, kept in this module because features can't
/// import each other. When #117 lands the two can share one card.
struct DailyDebateReminderCard: View {
    enum Phase: Equatable {
        /// Not decided yet (the system's "no" is checked first).
        case checking
        case offered
        /// "Remind me" was tapped: iOS may be asking for permission.
        case asking
        /// The reminder is on.
        case set(DailyDebateReminderTime)
        /// iOS said no: one line on where to turn notifications on.
        case refused
        /// "Not now", or nothing to ask: nothing shows.
        case closed
    }

    /// The words, kept together for review.
    enum Copy {
        static let title = "Want a reminder for tomorrow's debate?"
        static let detail = "One a day at the time you pick. None on days you've already played."
        static let timeLabel = "Remind me at"
        static let accept = "Remind me"
        static let notNow = "Not now"
        static func set(_ time: String) -> String {
            "Reminder set for \(time). You can change it or turn it off in Progress."
        }
        #if os(macOS)
        static let refused = "Notifications are off for Mercurius, so there's no reminder for now. You can turn them on in System Settings."
        #else
        static let refused = "Notifications are off for Mercurius, so there's no reminder for now. You can turn them on in the Settings app."
        #endif
    }

    let phase: Phase
    @Binding var time: Date
    let onAccept: () -> Void
    let onDecline: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FaceOffSettings private var settings

    var body: some View {
        switch phase {
        case .offered, .asking: offerCard
        case .set(let time): note(Copy.set(Self.format(time)), systemImage: "checkmark.circle.fill",
                                  id: "dailyDebate.reminderOffer.set")
        case .refused: note(Copy.refused, systemImage: "bell.slash", id: "dailyDebate.reminderOffer.refused")
        case .checking, .closed: EmptyView()
        }
    }

    private var offerCard: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(alignment: .top, spacing: BrandSpacing.sm) {
                Image(systemName: "bell.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(settings.colors.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Copy.title)
                        .debateText(17, .semibold)
                        .foregroundStyle(settings.colors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Copy.detail)
                        .debateText()
                        .foregroundStyle(settings.colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            DatePicker(Copy.timeLabel, selection: $time, displayedComponents: .hourAndMinute)
                .debateText()
                .foregroundStyle(settings.colors.ink)
                .disabled(phase != .offered)
                .accessibilityIdentifier("dailyDebate.reminderOffer.time")
            let buttons = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: BrandSpacing.xs))
                : AnyLayout(HStackLayout(spacing: BrandSpacing.sm))
            buttons {
                Button(Copy.accept, action: onAccept)
                    .buttonStyle(FaceOffButtonStyle(.primary))
                    .faceOffFocusRing(Capsule())
                    .disabled(phase != .offered)
                    .accessibilityIdentifier("dailyDebate.reminderOffer.accept")
                Button(Copy.notNow, action: onDecline)
                    .buttonStyle(FaceOffButtonStyle(.outline))
                    .faceOffFocusRing(Capsule())
                    .disabled(phase != .offered)
                    .accessibilityIdentifier("dailyDebate.reminderOffer.dismiss")
            }
        }
        .padding(settings.isWhite ? BrandSpacing.lg : BrandSpacing.md)
        .frame(maxWidth: 420, alignment: .leading)
        .byLook(settings.isWhite) {
            $0.hairlineCard()
        } classic: {
            $0.background(
                RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                    .fill(FaceOff.night)
                    .overlay(
                        RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                            .strokeBorder(FaceOff.line(settings.increasedContrast), lineWidth: 1)
                    )
            )
        }
        .accessibilityIdentifier("dailyDebate.reminderOffer")
    }

    private func note(_ text: String, systemImage: String, id: String) -> some View {
        Label(text, systemImage: systemImage)
            .debateText()
            .foregroundStyle(settings.colors.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 420)
            .accessibilityIdentifier(id)
    }

    /// What VoiceOver says when an answer replaces the focused button (the
    /// note that takes the card's place). Nil where nothing new is shown.
    static func announcement(for phase: Phase) -> String? {
        switch phase {
        case .set(let time): Copy.set(format(time))
        case .refused: Copy.refused
        case .checking, .offered, .asking, .closed: nil
        }
    }

    /// "5:00 PM" in the device's own style.
    static func format(_ time: DailyDebateReminderTime, calendar: Calendar = .current) -> String {
        let date = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    static func time(from date: Date, calendar: Calendar = .current) -> DailyDebateReminderTime {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return DailyDebateReminderTime(hour: comps.hour ?? 17, minute: comps.minute ?? 0)
    }

    static func date(for time: DailyDebateReminderTime, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date()
    }
}

#if DEBUG
#Preview("Offered") {
    DailyDebateReminderCard(phase: .offered, time: .constant(Date()), onAccept: {}, onDecline: {})
        .padding()
}

#Preview("Set") {
    DailyDebateReminderCard(phase: .set(.init(hour: 17, minute: 0)), time: .constant(Date()),
                            onAccept: {}, onDecline: {})
        .padding()
}
#endif
