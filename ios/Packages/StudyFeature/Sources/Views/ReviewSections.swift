import SwiftUI
import DesignSystem
import PersistenceKit
#if os(iOS)
import UIKit
#endif

/// Study's "Ready for review" and "Test dates" (R2 fixes, section 9 item 1),
/// with the reminder switch under them.
struct ReviewSections: View {
    let launcher: StudyLauncher
    let reviews: ReviewPlanModel

    @State private var editing: TestDraft?

    var body: some View {
        let queue = reviews.queue
        if !reviews.bank.data.skills.isEmpty {
            section(LoopCopy.readyTitle) {
                if queue.ready.isEmpty {
                    note(StudyDays.nextLine(queue, calendar: .current))
                } else {
                    note(LoopCopy.readyNote)
                    ForEach(queue.ready, id: \.skillId) { entry in
                        rowButton(title: entry.name,
                                  detail: reviews.bank.data.skill(id: entry.skillId)?.displaySubject) {
                            launcher.review(skillId: entry.skillId)
                        }
                        .disabled(!launcher.isAvailable())
                        .accessibilityHint("Starts one new question on this topic")
                        .accessibilityIdentifier("study.review")
                    }
                }
            }
        }
        section(LoopCopy.testDatesTitle) {
            let tests = reviews.upcomingTests
            if tests.isEmpty { note(LoopCopy.testDatesNote) }
            ForEach(tests, id: \.subject) { test in
                VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                    rowButton(title: test.subject, detail: LoopCopy.testOn(Self.text(for: test.testDay))) {
                        editing = TestDraft(subject: test.subject, date: Self.date(of: test.testDay), isNew: false)
                    }
                    .accessibilityHint(LoopCopy.changeTestDate)
                    if let line = reviews.outlook(subject: test.subject, on: Self.date(of: test.testDay)) { note(line) }
                }
            }
            BrandButton(LoopCopy.addTestDate, style: .secondary) {
                editing = TestDraft(subject: firstOpenSubject, date: Self.date(of: reviews.today.adding(7)), isNew: true)
            }
            .accessibilityIdentifier("study.addTestDate")
            if reviews.showsReminderSwitch {
                ReviewReminderControls(reviews: reviews)
            }
        }
        .sheet(item: $editing) { draft in
            TestDateSheet(reviews: reviews, draft: draft) { editing = nil }
                .largerText()
        }
    }

    private func note(_ text: String) -> some View { ReviewNote(text: text) }

    /// A saved subject without a date yet, else the first on the list.
    private var firstOpenSubject: String {
        let saved = StudyView.subjects(in: reviews.bank.data).map(\.0)
        return saved.first { reviews.test(for: $0) == nil } ?? saved.first ?? StudySubject.math.rawValue
    }

    static func date(of day: StudyDay) -> Date { day.start(in: .current).addingTimeInterval(12 * 3600) }

    static func text(for day: StudyDay) -> String {
        date(of: day).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

struct TestDraft: Identifiable {
    let id = UUID()
    var subject: String
    var date: Date
    let isNew: Bool
}

private struct ReviewNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A name and its control on one line, or stacked at accessibility sizes,
/// where a date's button squeezes its own label to a letter a line.
private struct FieldRow<Control: View>: View {
    let label: String
    @ViewBuilder let control: Control

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: BrandSpacing.sm))
            : AnyLayout(HStackLayout(spacing: BrandSpacing.md))
        layout {
            // The control says the same name to VoiceOver.
            Text(label)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            control.labelsHidden()
        }
    }
}

/// Set, change or remove one subject's date. Right after a first date it asks
/// about reminders. The switch in Study and Privacy choices can lead to iOS's
/// question too, but not before a date is set (`turnOnReminders`).
struct TestDateSheet: View {
    let reviews: ReviewPlanModel
    @State var draft: TestDraft
    let onClose: () -> Void

    @State private var offersReminder = false
    @State private var failed = false
    @Environment(\.brandLook) private var look

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BrandSpacing.lg) {
                    if offersReminder { reminderOffer } else { form }
                }
                .padding(look == .white ? 20 : BrandSpacing.lg)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(BrandColor.background)
            .navigationTitle(draft.isNew ? LoopCopy.addTestDate : LoopCopy.changeTestDate)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !offersReminder { Button("Cancel", action: onClose) }
                }
            }
        }
        .tint(BrandColor.accentText)
        .brandPrompts {
            $0.alert(LoopCopy.dateNotSaved, isPresented: $failed) { Button("OK", role: .cancel) {} }
        }
    }

    @ViewBuilder
    private var form: some View {
        if draft.isNew {
            FieldRow(label: LoopCopy.subjectLabel) {
                Picker(LoopCopy.subjectLabel, selection: $draft.subject) {
                    ForEach(subjects, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("testDate.subject")
            }
        } else {
            Text(draft.subject)
                .font(BrandFont.subheading)
                .foregroundStyle(BrandColor.text)
        }
        rule
        FieldRow(label: LoopCopy.dateLabel) {
            DatePicker(LoopCopy.dateLabel, selection: $draft.date, in: range, displayedComponents: .date)
                .accessibilityIdentifier("testDate.date")
        }
        rule
        if let line = reviews.outlook(subject: draft.subject, on: draft.date) { ReviewNote(text: line) }
        BrandButton(LoopCopy.saveDate, style: .primary) {
            guard reviews.setTest(subject: draft.subject, on: draft.date) else {
                failed = true
                return
            }
            if reviews.asksAboutReminders { offersReminder = true } else { onClose() }
        }
        .accessibilityIdentifier("testDate.save")
        if !draft.isNew {
            BrandButton(LoopCopy.removeDate, style: .secondary) {
                if reviews.removeTest(subject: draft.subject) { onClose() } else { failed = true }
            }
            .accessibilityIdentifier("testDate.remove")
        }
    }

    /// Between the rows on white, where nothing else parts them.
    @ViewBuilder
    private var rule: some View {
        #if os(iOS)
        if look == .white { WhiteRule() }
        #endif
    }

    @ViewBuilder
    private var reminderOffer: some View {
        Text(LoopCopy.reminderOffer)
            .font(BrandFont.subheading)
            .foregroundStyle(BrandColor.text)
            .accessibilityAddTraits(.isHeader)
        ReviewNote(text: LoopCopy.reminderRules)
        rule
        ReminderTimeRow(reviews: reviews)
        rule
        ReviewNote(text: LoopCopy.turnOffLater)
        BrandButton(LoopCopy.remindMe, style: .primary, isEnabled: !reviews.isAsking) {
            Task {
                await reviews.turnOnReminders()
                onClose()
            }
        }
        .accessibilityIdentifier("testDate.remindMe")
        BrandButton(LoopCopy.noReminder, style: .secondary, isEnabled: !reviews.isAsking) {
            reviews.declineReminders()
            onClose()
        }
        .accessibilityIdentifier("testDate.noReminder")
    }

    private var subjects: [String] {
        let saved = StudyView.subjects(in: reviews.bank.data).map(\.0)
        return saved + StudySubject.allCases.map(\.rawValue).filter { !saved.contains($0) }
    }

    private var range: ClosedRange<Date> {
        let today = reviews.today
        return ReviewSections.date(of: today).addingTimeInterval(-12 * 3600)...ReviewSections.date(of: today.adding(ReviewPlanModel.farthestTest))
    }
}

/// The reminder's switch, its time and its rules, wherever reminders are
/// mentioned in Study.
struct ReviewReminderControls: View {
    let reviews: ReviewPlanModel

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.brandLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Toggle(LoopCopy.reminderToggle, isOn: Binding(
                get: { reviews.isAsking || (reviews.remindersOn && reviews.permission != .denied) },
                set: { on in
                    if on { Task { await reviews.turnOnReminders() } } else { reviews.turnOffReminders() }
                }))
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .tint(BrandColor.accent)
                .brandSwitch()
                .accessibilityIdentifier("study.reminders")
            if reviews.remindersOn, reviews.permission != .denied { ReminderTimeRow(reviews: reviews) }
            ReviewNote(text: LoopCopy.reminderRules)
            if reviews.permission == .denied {
                ReviewNote(text: LoopCopy.notificationsOff)
                #if os(iOS)
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    if look == .white {
                        WhiteSmallButton(title: LoopCopy.openSettings) { openURL(url) }
                    } else {
                        Button(LoopCopy.openSettings) { openURL(url) }
                            .font(BrandFont.caption.weight(.semibold))
                            .foregroundStyle(BrandColor.accentText)
                            .frame(minHeight: 44)
                    }
                }
                #endif
            }
        }
        .padding(look == .white ? BrandSpacing.lg : BrandSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(ReminderSurface())
        .task { await reviews.refreshPermission() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await reviews.refreshPermission() } }
        }
    }
}

private struct ReminderSurface: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content.hairlineCard()
        } else {
            content.background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.md))
        }
    }
}

/// The time, and where it goes when the chosen one is in a quiet window.
struct ReminderTimeRow: View {
    let reviews: ReviewPlanModel

    var body: some View {
        FieldRow(label: LoopCopy.reminderTime) {
            DatePicker(LoopCopy.reminderTime, selection: Binding(
                get: { Self.date(reviews.reminderTime) },
                set: { date in
                    let clock = Calendar.current.dateComponents([.hour, .minute], from: date)
                    reviews.setReminderTime(ReminderTime(hour: clock.hour ?? 16, minute: clock.minute ?? 0))
                }), displayedComponents: .hourAndMinute)
                .accessibilityIdentifier("study.reminderTime")
        }
        if let moved = Self.movedLine(school: reviews.schoolDayTime, weekend: reviews.weekendTime) {
            ReviewNote(text: moved)
        }
    }

    static func movedLine(school: ReminderTime?, weekend: ReminderTime?) -> String? {
        switch (school, weekend) {
        case (nil, nil): return nil
        case (let school?, nil): return LoopCopy.schoolDays(text(school))
        case (nil, let weekend?): return LoopCopy.weekends(text(weekend))
        case (let school?, let weekend?):
            return school == weekend ? LoopCopy.everyDay(text(school))
                : LoopCopy.schoolDays(text(school)) + " " + LoopCopy.weekends(text(weekend))
        }
    }

    static func date(_ time: ReminderTime) -> Date {
        Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date()
    }

    static func text(_ time: ReminderTime) -> String { date(time).formatted(date: .omitted, time: .shortened) }
}
