import SwiftUI
import DesignSystem
import CurriculumFeature
import EngagementFeature
import PersistenceKit

/// The last screen of the full first-run flow: where to start, one plain
/// reminder switch ("Remind me to practice"; no streak switch), and the way
/// into the free chat.
///
/// Two equal choices (BEGINNER_GUIDE §2.1): "I'm new to AI: start with the
/// Basics" and "Take the Deep dive", each a full-width button that remembers
/// the choice and opens that course's first lesson. Learners pick by
/// experience, never by age, and "You can switch any time" says the choice
/// locks nothing. The two buttons are the step's pinned CTA, so both stay on
/// screen at every text size (AUD-12); what each course is reads above them,
/// and "Just chat instead" closes the scrolling part. (Pinning it under the
/// two choices pushed the Reminders switch under the edge fade on a 6.1"
/// iPhone at the default size.)
struct YourPathStep: View {
    let reminderStore: ReminderStore
    let scheduler: NotificationScheduler
    let streakStore: StreakStore
    let reminderCardStore: ReminderCardStore
    /// Start the chosen course's first lesson.
    let onStart: (CurriculumTrack) -> Void
    let onJustChat: () -> Void
    /// The courses to choose from (`BasicsAccess`).
    var courses: [CurriculumTrack] = YourPathCopy.order

    /// The Reminders card's inset on iOS, so the two cards' text shares one
    /// edge. The Mac keeps its tighter rows.
    private static var rowInset: CGFloat {
        #if os(macOS)
        BrandSpacing.md
        #else
        BrandSpacing.lg
        #endif
    }

    var body: some View {
        GateStepContainer(
            title: "Your path",
            subtitle: YourPathCopy.subtitle
        ) {
            VStack(alignment: .leading, spacing: BrandSpacing.lg) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(courses, id: \.self) { track in
                        courseRow(track)
                        if track != courses.last {
                            Divider().padding(.leading, Self.rowInset)
                        }
                    }
                }
                #if os(macOS)
                .nightLit(radius: Night.Radius.card)
                #else
                .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
                // On white the card is the page's colour. Clear at night.
                .overlay(RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                    .strokeBorder(BrandColor.accentEdge(0, isControl: false), lineWidth: 1))
                #endif

                // One plain switch, no streak: it sits next to the Basics
                // choice, and Basics has no streak (review 2026-10-22). The
                // daily streak reminder is in the Progress hub.
                if !scheduler.isRetired {
                    RemindersSection(
                        store: reminderStore,
                        scheduler: scheduler,
                        streakStore: streakStore,
                        nextLessonId: MercuriusCurriculum.units.first?.lessons.first?.id,
                        plain: true
                    )
                }

                BrandButton("Just chat instead", style: .ghost, action: onJustChat)
                    .accessibilityIdentifier("onboarding.justChat")
            }
            .padding(.top, BrandSpacing.sm)
        } cta: {
            ForEach(courses, id: \.self) { track in
                DuoButton(YourPathCopy.title(track), style: .primary) { onStart(track) }
                    .accessibilityHint(YourPathCopy.hint(track))
                    .accessibilityIdentifier(YourPathCopy.identifier(track))
            }
        }
        .onAppear { OnboardingTelemetry.pathShown() }
        // Only a choice made here answers Home's weekly card: the switch
        // turned on, or on and back off. Just seeing the step doesn't, so a
        // student who skipped past it is offered the nudges again after
        // their first lesson (retention audit finding 3).
        // (YourPathStepHostTests drives the step to hold this.)
        .onChange(of: reminderStore.weeklyEnabled) { _, _ in
            reminderCardStore.markHandled()
        }
    }

    /// What one course is, in a line: its name, then who it's for.
    private func courseRow(_ track: CurriculumTrack) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Text(track.displayName)
                #if os(macOS)
                .nightFont(.headline)
                .foregroundStyle(Night.ink)
                #else
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                #endif
            Text(YourPathCopy.detail(track))
                #if os(macOS)
                .nightFont(.body)
                .foregroundStyle(Night.ink2)
                #else
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.textSecondary)
                #endif
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Self.rowInset)
        .accessibilityElement(children: .combine)
    }
}

/// The words on "Your path" (BEGINNER_GUIDE §2.1).
enum YourPathCopy {
    /// Basics first: a beginner reads down from the top.
    static let order: [CurriculumTrack] = [.basics, .deepDive]

    static let subtitle = "Where would you like to start? You can switch any time."

    static func title(_ track: CurriculumTrack) -> String {
        switch track {
        case .basics: return "I'm new to AI: start with the Basics"
        case .deepDive: return "Take the Deep dive"
        }
    }

    static func detail(_ track: CurriculumTrack) -> String {
        switch track {
        case .basics: return "New to AI chatbots? Learn the basics, one small step at a time."
        case .deepDive:
            #if os(macOS)
            return "Already use AI? Learn how it works, where it goes wrong, and how to think about it."
            #else
            return "Already use AI? Learn how it works and where it goes wrong."
            #endif
        }
    }

    static func hint(_ track: CurriculumTrack) -> String {
        switch track {
        case .basics: return "Opens the first Basics lesson"
        case .deepDive: return "Opens Lesson 1 of the Deep dive"
        }
    }

    /// The Deep dive keeps the identifier the UI tests tap ("Start Lesson 1").
    static func identifier(_ track: CurriculumTrack) -> String {
        switch track {
        case .basics: return "onboarding.startBasics"
        case .deepDive: return "onboarding.startLesson1"
        }
    }
}
