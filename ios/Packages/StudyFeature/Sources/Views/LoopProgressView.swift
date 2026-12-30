import SwiftUI
import DesignSystem
import PersistenceKit

/// The one Progress screen (R2 fixes, section 8 items 3 to 5), in place of
/// `StudyProgressView` and the engagement hub: study days this week with the
/// goal, what is ready next, each skill once with its label, counts and
/// dates, and what the student did on their own. `extras` holds the rest of
/// the hub (certificates, reminders), which other modules own.
///
/// It never shows a percentage, a streak, an earlier week or a reset.
public struct LoopProgressView<Extras: View>: View {
    @Bindable var launcher: StudyLauncher
    let loop: StudyLoopStore
    let showsEffort: Bool
    @ViewBuilder let extras: () -> Extras
    /// The laurel and the week's wreath: earned since the student last looked.
    @State private var merc = MercMotion()
    /// The days that are new since then, on white: their discs come up.
    @State private var newDays: [StudyDay] = []
    @State private var dayRun = StudyRun()
    @State private var isOnScreen = false
    @Environment(\.brandLook) private var look

    private var isWhite: Bool { look == .white }
    /// Practice stands over the page, from this tab or from Study.
    private var isCovered: Bool { launcher.activeSession != nil || launcher.singleSkill != nil }

    public init(launcher: StudyLauncher, loop: StudyLoopStore, showsEffort: Bool,
                @ViewBuilder extras: @escaping () -> Extras) {
        self.launcher = launcher
        self.loop = loop
        self.showsEffort = showsEffort
        self.extras = extras
    }

    private var bank: StudyBankModel { launcher.bank }
    private var available: Bool { launcher.isAvailable() }

    public var body: some View {
        let state = LoopProgress(saved: bank.data, transient: bank.transient, tests: launcher.reviews?.tests ?? [],
                                 now: launcher.now(), calendar: .current)
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: isWhite ? 28 : BrandSpacing.xl) {
                    StudyDaysCard(loop: loop, merc: merc, newDays: newDays, run: dayRun)
                    nextCard(state)
                    if !state.groups.isEmpty {
                        section(StudyCopy.bySubjectTitle) {
                            ForEach(state.groups) { group($0) }
                        }
                    }
                    if !state.unsaved.isEmpty {
                        section(bank.savesTopics ? StudyCopy.keptForNowTitle : StudyCopy.transientTitle) {
                            note(bank.savesTopics ? StudyCopy.keptForNowNote : StudyCopy.notSavingNote)
                            ForEach(state.unsaved) { group($0) }
                        }
                    }
                    if !state.groups.isEmpty || !state.unsaved.isEmpty { note(StudyCopy.progressExplainer) }
                    if showsEffort { EffortAchievementsView(earned: loop.earned, skills: state.skills) }
                    extras()
                }
                .padding(.horizontal, BrandSpacing.lg)
                .padding(.vertical, BrandSpacing.md)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
                .underWhitePageBar(heading: StudyCopy.progressTitle)
            }
            .mercWindow()
            .background(BrandColor.background)
            .navigationTitle(StudyCopy.progressTitle)
            .whitePageBar()
            // Merc's, whatever the chat behind wears (see CurriculumView).
            .brandTheme(.merc)
        }
        .mercStage(merc)
        .mercSkipsOnTouch(merc)
        .mercGreetsReturn(merc)
        .onAppear {
            isOnScreen = true
            showNews(state)
        }
        .onDisappear {
            isOnScreen = false
            dayRun.finish()
        }
        .onChange(of: ProgressSeen(state, days: loop.week.days)) { _, _ in showNews(state) }
        .onChange(of: isCovered) { _, _ in if isWhite { showNews(state) } }
    }

    /// One moment at a time: each skill that became "Kept it", and the study
    /// day, since the last look. Nothing marks a day without one.
    private func showNews(_ state: LoopProgress) {
        // The page hears of an answer while another tab or the practice is in
        // front. On white it waits until the student is looking.
        if isWhite, !isOnScreen || isCovered { return }
        let now = ProgressSeen(state, days: loop.week.days)
        let before = launcher.progressSeen ?? now
        launcher.progressSeen = now.remembering(before)
        let fresh = now.days.subtracting(before.days).sorted()
        if !fresh.isEmpty {
            merc.send(.studyDayEarned(count: now.days.count))
            newDays = fresh
            dayRun.reset()
            dayRun.begin(for: StudyDayPop.end(count: fresh.count))
        }
        if let skill = now.kept.subtracting(before.kept).map(\.uuidString).min() { merc.send(.keptIt(skill: skill)) }
    }

    /// What is ready next, and one button for it.
    private func nextCard(_ state: LoopProgress) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Text(StudyDays.nextLine(state.queue, calendar: .current))
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if let first = state.queue.ready.first, let skill = state.data.skill(id: first.skillId) {
                BrandButton(StudyCopy.practiceSkill(skill.shownName), style: .primary, isEnabled: available) {
                    launcher.startReady(skill)
                }
            } else if launcher.canQuickReview {
                BrandButton(StudyCopy.reviewAction, style: .primary, isEnabled: available) {
                    launcher.startQuickReview()
                }
            }
        }
        .loopCard()
    }

    private func group(_ group: LoopProgress.Group) -> some View {
        VStack(alignment: .leading, spacing: isWhite ? 0 : BrandSpacing.xs) {
            Text(group.subject)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .accessibilityAddTraits(.isHeader)
            ForEach(group.rows) { row in
                Button { launcher.practice(skill: row.skill) } label: { SkillStandingRow(standing: row.standing, merc: merc) }
                    .rowPress(isWhite)
                    .disabled(!available)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Starts a new question on this skill")
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// What the screen lists, worked out from the bank.
/// The first review (or first problem on a saved topic) that is ready now,
/// for the empty Ask chat.
public struct ReadyReview {
    /// "Ready now: a short review of Limits."
    public let line: String
    public let title: String
    public let start: @MainActor () -> Void
}

extension StudyLauncher {
    /// The same one Progress names. Nil when nothing is ready, or practice
    /// isn't available.
    public var readyReview: ReadyReview? {
        guard isAvailable(), !bank.data.skills.isEmpty else { return nil }
        let state = LoopProgress(saved: bank.data, transient: bank.transient, tests: reviews?.tests ?? [],
                                 now: now(), calendar: .current)
        guard let first = state.queue.ready.first, let skill = state.data.skill(id: first.skillId) else { return nil }
        return ReadyReview(line: StudyDays.nextLine(state.queue, calendar: .current),
                           title: StudyCopy.practiceSkill(skill.shownName),
                           start: { [weak self] in self?.startReady(skill) })
    }

    func startReady(_ skill: StudySkill) {
        if reviews == nil { practice(skill: skill) } else { review(skillId: skill.id) }
    }
}

struct LoopProgress: Equatable {
    struct Row: Equatable, Identifiable {
        let skill: StudySkill
        let standing: SkillStanding
        var id: UUID { skill.id }
    }

    struct Group: Equatable, Identifiable {
        let subject: String
        let rows: [Row]
        var id: String { subject }
    }

    /// The saved topics, each once, with this run's answers on them.
    let data: StudyBankData
    let groups: [Group]
    /// This run's only: answered, and on no saved topic.
    let unsaved: [Group]
    /// Every topic on the screen, for the names beside the achievements.
    let skills: [StudySkill]
    let queue: ReviewQueue

    init(saved: StudyBankData, transient: StudyBankData, tests: [SubjectTest], now: Date, calendar: Calendar) {
        let shown = saved.shown(with: transient)
        data = shown.saved
        skills = shown.saved.skills + shown.unsaved.skills
        queue = ReviewQueue(data: data, tests: tests, now: now, calendar: calendar)
        groups = Self.groups(data, tests: tests, now: now, calendar: calendar)
        unsaved = Self.groups(shown.unsaved, tests: tests, now: now, calendar: calendar)
    }

    private static func groups(_ data: StudyBankData, tests: [SubjectTest], now: Date, calendar: Calendar) -> [Group] {
        let standings = Dictionary(uniqueKeysWithValues: SkillStanding.all(in: data, tests: tests, now: now, calendar: calendar)
            .map { ($0.skillId, $0) })
        return ProgressSummary(data: data).groups.map { group in
            Group(subject: group.subject, rows: group.skills.compactMap { progress in
                standings[progress.skill.id].map { Row(skill: progress.skill, standing: $0) }
            })
        }
    }
}

/// What the Progress screen showed when the student last looked at it, for
/// what is new. In memory only: a launch starts from what is there then.
struct ProgressSeen: Equatable {
    var kept: Set<UUID> = []
    /// Every skill listed, kept or not.
    var skills: Set<UUID> = []
    /// The days themselves: a new week's first is new, though it counts fewer.
    var days: Set<StudyDay> = []

    init(_ state: LoopProgress, days: [StudyDay]) {
        let rows = (state.groups + state.unsaved).flatMap(\.rows)
        self.init(kept: Set(rows.filter { $0.standing.label == .keptIt }.map(\.id)), skills: Set(rows.map(\.id)), days: Set(days))
    }

    init(kept: Set<UUID>, skills: Set<UUID>, days: Set<StudyDay>) {
        self.kept = kept
        self.skills = skills
        self.days = days
    }

    /// What has been seen so far. Clearing saved topics and undoing it brings
    /// back what was there: that is not news. A skill still listed that is no
    /// longer kept can be kept again, and that is.
    func remembering(_ before: ProgressSeen) -> ProgressSeen {
        var all = self
        all.kept.formUnion(before.kept.subtracting(skills))
        all.days.formUnion(before.days)
        return all
    }
}

/// A skill's name, its label and the counts and dates behind it.
struct SkillStandingRow: View {
    let standing: SkillStanding
    var merc: MercMotion? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    var body: some View {
        #if os(iOS)
        if look == .white { whiteBody } else { classicBody }
        #else
        classicBody
        #endif
    }

    #if os(iOS)
    /// A row on the page itself, with a line under it.
    private var whiteBody: some View {
        HStack(spacing: BrandSpacing.sm) {
            words.frame(maxWidth: .infinity, alignment: .leading)
            WhiteChevron()
        }
        .padding(.vertical, BrandSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .overlay(alignment: .bottom) { WhiteRule() }
        .contentShape(Rectangle())
    }
    #endif

    private var classicBody: some View {
        words
            .padding(BrandSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.md))
            .contentShape(Rectangle())
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            if typeSize.isAccessibilitySize {
                name
                label
            } else {
                HStack(alignment: .firstTextBaseline) {
                    name
                    Spacer(minLength: BrandSpacing.sm)
                    label
                }
            }
            if standing.answered > 0 {
                Text(standing.summary(calendar: .current))
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var name: some View {
        if let merc, standing.label == .keptIt {
            LaurelBadge(merc, skill: standing.skillId.uuidString, isKept: true) { plainName }
        } else {
            plainName
        }
    }

    private var plainName: some View {
        Text(NotationText.display(standing.name))
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.text)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(NotationText.spoken(standing.name))
    }

    private var label: some View {
        #if os(iOS)
        Group { if look == .white { StandingPill(label: standing.label) } else { classicLabel } }
            .layoutPriority(1)
        #else
        classicLabel.layoutPriority(1)
        #endif
    }

    private var classicLabel: some View {
        Text(standing.label.title)
            .font(BrandFont.caption.weight(.semibold))
            .foregroundStyle(standing.isCheckDue ? BrandColor.accentText : BrandColor.textSecondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, typeSize.isAccessibilitySize ? 10 : 6)
            .padding(.vertical, 2)
            // Not a capsule: at the largest text the label takes two lines,
            // and a capsule's ends would cut through them.
            .overlay(RoundedRectangle(cornerRadius: BrandRadius.md).stroke(BrandColor.border, lineWidth: 1))
    }
}

/// "2 study days this week. Your goal is 3." and the goal.
struct StudyDaysCard: View {
    let loop: StudyLoopStore
    let merc: MercMotion
    var newDays: [StudyDay] = []
    var run: StudyRun? = nil
    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    var body: some View {
        #if os(iOS)
        if look == .white { whiteBody } else { classicBody }
        #else
        classicBody
        #endif
    }

    #if os(iOS)
    /// The week as seven days, then the goal on the page under it.
    private var whiteBody: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.lg) {
            VStack(alignment: .leading, spacing: BrandSpacing.md) {
                HStack(spacing: BrandSpacing.sm) {
                    LoopSectionTitle(LoopCopy.studyDaysTitle)
                    Spacer(minLength: 0)
                    Color.clear.frame(width: 40, height: MercSpec.size(.writing).target).mercSpot(.home)
                }
                WeekDiscs(week: loop.week, newDays: newDays, run: run)
                VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                    weekLine(.subheadline)
                    studyDaysNote
                }
            }
            .padding(.vertical, 20)
            .padding(.horizontal, BrandSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .quietCard(radius: 26)
            .mercKeepsClear()
            VStack(spacing: 0) {
                WhiteRule()
                goal.padding(.vertical, BrandSpacing.md)
                WhiteRule()
            }
        }
    }
    #endif

    private func weekLine(_ font: Font) -> some View {
        Text(loop.week.line)
            .font(font)
            .foregroundStyle(BrandColor.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("studydays.line")
    }

    private var studyDaysNote: some View {
        Text(LoopCopy.studyDaysNote)
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var classicBody: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            HStack(alignment: .top, spacing: BrandSpacing.sm) {
                VStack(alignment: .leading, spacing: BrandSpacing.sm) {
                    LoopSectionTitle(LoopCopy.studyDaysTitle)
                    weekLine(BrandFont.body)
                }
                Spacer(minLength: 0)
                // The week's wreath grows a leaf for each study day, with him
                // inside it. The line beside it says the same.
                WeekWreath(merc, days: loop.week.count, size: 96, label: loop.week.line)
                    .accessibilityHidden(true)
                    .overlay { Color.clear.frame(width: 40, height: MercSpec.size(.writing).target).mercSpot(.home) }
            }
            studyDaysNote
            goal
        }
        .loopCard()
    }

    private var goal: some View {
        Stepper(value: Binding(get: { loop.goal }, set: { loop.setGoal($0) }), in: StudyDays.goalRange) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LoopCopy.goalTitle)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                Text(LoopCopy.goalOption(loop.goal))
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
            }
        }
        .accessibilityValue(LoopCopy.goalOption(loop.goal))
        .accessibilityIdentifier("studydays.goal")
    }
}

#if os(iOS)
/// This week on white: a letter for each day over a disc, checked when it was
/// a study day. The line under it says how many, so VoiceOver skips these.
struct WeekDiscs: View {
    let week: StudyDays
    /// Those that come up one after another; the rest are simply there.
    var newDays: [StudyDay] = []
    var run: StudyRun? = nil
    var calendar: Calendar = .current
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        HStack(spacing: 0) {
            ForEach(week.week, id: \.self) { day in
                VStack(spacing: BrandSpacing.sm) {
                    Text(calendar.veryShortStandaloneWeekdaySymbols[day.weekday - 1])
                        .font(BrandFont.caption.weight(.medium))
                        .foregroundStyle(BrandColor.textSecondary)
                    disc(isStudied: week.days.contains(day), new: newDays.firstIndex(of: day))
                }
                .frame(maxWidth: .infinity)
            }
        }
        // Seven columns can't take the largest letters.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func disc(isStudied: Bool, new: Int?) -> some View {
        if isStudied, let new, let run, !reduceMotion, !voiceOver {
            TimelineView(.animation(paused: !run.isPlaying)) { frame in
                let scale = StudyDayPop.scale(new, at: run.time(at: frame.date))
                DayDisc(isStudied: scale != nil, scale: scale ?? 1)
            }
        } else {
            DayDisc(isStudied: isStudied, scale: 1)
        }
    }
}

private struct DayDisc: View {
    let isStudied: Bool
    let scale: Double

    var body: some View {
        Circle()
            .fill(BrandColor.surface)
            .overlay(Circle().strokeBorder(BrandColor.border, lineWidth: 1))
            .overlay {
                if isStudied {
                    Circle()
                        .fill(BrandColor.accent)
                        .overlay {
                            Image(systemName: "checkmark")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(BrandColor.onAccent)
                        }
                        .scaleEffect(scale)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 36)
            .padding(.horizontal, 2)
    }
}

/// A result's label on white. The words say it; the fill only sorts them.
struct StandingPill: View {
    let label: ProgressLabel

    private var colors: (fill: Color, words: Color) {
        switch label {
        case .checkDue: (BrandColor.accentSoft, BrandColor.accentText)
        case .keptIt: (BrandColor.successSoft, BrandColor.successText)
        default: (BrandColor.surfaceElevated, BrandColor.textSecondary)
        }
    }

    var body: some View {
        QuietPill(text: label.title, fill: colors.fill, words: colors.words)
    }
}

struct QuietPill: View {
    let text: String
    var fill: Color = BrandColor.surfaceElevated
    var words: Color = BrandColor.textSecondary

    var body: some View {
        Text(text)
            .font(BrandFont.caption.weight(.semibold))
            .foregroundStyle(words)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, BrandSpacing.md)
            .padding(.vertical, 5)
            // Not a capsule: at the largest text the label takes two lines.
            .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
#endif

/// The effort achievements the student has, newest first: what happened and
/// when. No locked ones and no count, so there is nothing to collect.
struct EffortAchievementsView: View {
    let earned: [EffortAchievement]
    let skills: [StudySkill]
    @Environment(\.brandLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: look == .white ? 0 : BrandSpacing.sm) {
            LoopSectionTitle(LoopCopy.earnedTitle)
            if earned.isEmpty {
                Text(LoopCopy.earnedEmpty)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, look == .white ? BrandSpacing.sm : 0)
            }
            ForEach(Array(earned.enumerated()), id: \.offset) { _, achievement in
                VStack(alignment: .leading, spacing: 2) {
                    Text(achievement.title)
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.text)
                    Text(Self.detail(achievement, skills: skills))
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                #if os(iOS)
                .padding(.vertical, look == .white ? BrandSpacing.md : 0)
                .overlay(alignment: .bottom) { if look == .white { WhiteRule() } }
                #endif
                .accessibilityElement(children: .combine)
            }
        }
    }

    static func detail(_ achievement: EffortAchievement, skills: [StudySkill], calendar: Calendar = .current,
                       locale: Locale = .current) -> String {
        LoopCopy.earned(achievement.detail, skill: achievement.skill(in: skills)?.shownName,
                        date: StudyCopy.shortDate(achievement.at, calendar: calendar, locale: locale))
    }
}

private struct LoopSectionTitle: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(BrandFont.subheading)
            .foregroundStyle(BrandColor.text)
            .accessibilityAddTraits(.isHeader)
    }
}

private extension View {
    func loopCard() -> some View {
        padding(BrandSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(PlainStudyCard())
            // Words on every side of him: his laurel draws itself round the
            // skill and he stays where he is (`MercRoute`).
            .mercKeepsClear()
    }
}

/// A card of words on Study and Progress: a hairline round it on white.
struct PlainStudyCard: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content.hairlineCard()
        } else {
            content
                .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg))
                .overlay(RoundedRectangle(cornerRadius: BrandRadius.lg).stroke(BrandColor.border, lineWidth: 1))
        }
    }
}
