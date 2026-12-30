import SwiftUI
import DesignSystem
import PersistenceKit

/// The Progress tab (spec §4, §8): independent results by subject and
/// skill (the last five eligible attempts, raw counts, the time window),
/// what is worth revisiting and why, and a next action. No mastery
/// percentage, no prediction. AI literacy progress (streak, lessons,
/// certificates) stays separate, one tap away.
public struct StudyProgressView: View {
    @Bindable var launcher: StudyLauncher
    let onOpenAILiteracy: (() -> Void)?
    /// `R2Flag.effortRewards` without `R2Flag.studyDays`: the achievements
    /// on this screen. With both, `LoopProgressView` is the screen.
    let showsEffort: Bool
    /// The streak chip, from the host (this package doesn't know streaks).
    let barItem: AnyView?
    @Environment(\.brandLook) private var look
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isWhite: Bool { look == .white }

    public init(launcher: StudyLauncher, onOpenAILiteracy: (() -> Void)?, showsEffort: Bool = false,
                barItem: AnyView? = nil) {
        self.launcher = launcher
        self.onOpenAILiteracy = onOpenAILiteracy
        self.showsEffort = showsEffort
        self.barItem = barItem
    }

    private var bank: StudyBankModel { launcher.bank }
    private var available: Bool { launcher.isAvailable() }

    public var body: some View {
        let summary = ProgressSummary(data: bank.data)
        let transient = ProgressSummary(data: bank.transient)
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: isWhite ? 28 : BrandSpacing.xl) {
                    nextAction(summary)
                    if !summary.worthRevisiting.isEmpty {
                        section(StudyCopy.worthRevisitingTitle) {
                            ForEach(summary.worthRevisiting.prefix(3)) { progress in
                                revisitRow(progress)
                            }
                        }
                    }
                    if !summary.groups.isEmpty {
                        section(StudyCopy.bySubjectTitle) {
                            ForEach(summary.groups) { group in
                                subjectGroup(group)
                            }
                        }
                    }
                    if transient.totalIndependent > 0 || !bank.transient.attempts.isEmpty {
                        section(StudyCopy.transientTitle) {
                            Text(StudyCopy.notSavingNote)
                                .font(BrandFont.caption)
                                .foregroundStyle(BrandColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(transient.groups) { group in subjectGroup(group) }
                        }
                    }
                    if showsEffort, let loop = bank.loop {
                        EffortAchievementsView(earned: loop.earned, skills: bank.data.skills)
                    }
                    Text(StudyCopy.progressExplainer)
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let onOpenAILiteracy {
                        aiLiteracy(onOpenAILiteracy)
                    }
                }
                .padding(.horizontal, BrandSpacing.lg)
                .padding(.vertical, BrandSpacing.md)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
                .underWhitePageBar(heading: StudyCopy.progressTitle)
            }
            .background(BrandColor.background)
            .navigationTitle(StudyCopy.progressTitle)
            .whitePageBar()
            .toolbar {
                if let barItem {
                    ToolbarItem(placement: .primaryAction) { barItem }
                }
            }
            // Merc's, whatever the chat behind wears (see CurriculumView).
            .brandTheme(.merc)
        }
    }

    @ViewBuilder
    private func aiLiteracy(_ open: @escaping () -> Void) -> some View {
        #if os(iOS)
        if isWhite {
            Button(action: open) {
                WhiteRowLabel(title: StudyCopy.aiLiteracyLink, detail: StudyCopy.aiLiteracyDetail, helper: .sol)
            }
            .buttonStyle(BrandPressStyle())
        } else {
            rowButton(title: StudyCopy.aiLiteracyLink, detail: StudyCopy.aiLiteracyDetail, action: open)
        }
        #else
        rowButton(title: StudyCopy.aiLiteracyLink, detail: StudyCopy.aiLiteracyDetail, action: open)
        #endif
    }

    /// One next action from real evidence: the top skill to revisit, else a
    /// review of saved skills, else "Choose a topic" in Study.
    @ViewBuilder
    private func nextAction(_ summary: ProgressSummary) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            if let top = summary.worthRevisiting.first {
                if let reason = top.reviewReason {
                    Text("\(top.skill.shownName): \(reason)")
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                BrandButton(StudyCopy.practiceSkill(top.skill.shownName), style: .primary, isEnabled: available) {
                    launcher.practice(skill: top.skill)
                }
            } else if launcher.canQuickReview {
                if summary.totalIndependent == 0 {
                    Text(StudyCopy.progressEmpty)
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                BrandButton(StudyCopy.reviewAction, style: .primary, isEnabled: available) {
                    launcher.startQuickReview()
                }
            } else {
                Text(StudyCopy.noAttempts)
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.text)
                Text(StudyCopy.progressEmpty)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(BrandSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PlainStudyCard())
    }

    private func revisitRow(_ progress: SkillProgress) -> some View {
        rowButton(title: progress.skill.shownName, detail: progress.reviewReason) {
            launcher.practice(skill: progress.skill)
        }
        .disabled(!available)
        .accessibilityHint("Starts a new question on this skill")
    }

    private func subjectGroup(_ group: ProgressSummary.SubjectGroup) -> some View {
        VStack(alignment: .leading, spacing: isWhite ? 0 : BrandSpacing.xs) {
            Text(group.subject)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .accessibilityAddTraits(.isHeader)
            ForEach(group.skills) { progress in
                skillRow(progress)
            }
        }
    }

    private func skillRow(_ progress: SkillProgress) -> some View {
        Button {
            launcher.practice(skill: progress.skill)
        } label: {
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Text(progress.skill.shownName)
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.text)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if progress.isLimitedEvidence, !stacksEvidence {
                        limitedEvidence
                    }
                }
                if progress.isLimitedEvidence, stacksEvidence { limitedEvidence }
                if !progress.hasNoAttempts {
                    AttemptStrip(attempts: progress.recent)
                }
                Text(progress.countsLabel())
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .modifier(SkillRowSurface())
        }
        .rowPress(isWhite)
        .disabled(!available)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Starts a new question on this skill")
    }

    /// Beside the pill, the largest text leaves the skill's name no room.
    private var stacksEvidence: Bool { isWhite && typeSize.isAccessibilitySize }

    @ViewBuilder
    private var limitedEvidence: some View {
        #if os(iOS)
        if isWhite { QuietPill(text: StudyCopy.limitedEvidence) } else { classicLimitedEvidence }
        #else
        classicLimitedEvidence
        #endif
    }

    private var classicLimitedEvidence: some View {
        Text(StudyCopy.limitedEvidence)
            .font(BrandFont.caption.weight(.semibold))
            .foregroundStyle(BrandColor.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(Capsule().stroke(BrandColor.border, lineWidth: 1))
    }
}

/// A skill's row: on the page with a line under it on white, else a card.
private struct SkillRowSurface: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        #if os(iOS)
        if look == .white {
            HStack(spacing: BrandSpacing.sm) {
                content.frame(maxWidth: .infinity, alignment: .leading)
                WhiteChevron()
            }
            .padding(.vertical, BrandSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .overlay(alignment: .bottom) { WhiteRule() }
            .contentShape(Rectangle())
        } else {
            classic(content)
        }
        #else
        classic(content)
        #endif
    }

    private func classic(_ content: Content) -> some View {
        content
            .padding(BrandSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.md))
            .contentShape(Rectangle())
    }
}

/// The last attempts, newest first, as glyphs AND words for VoiceOver
/// (never color alone).
struct AttemptStrip: View {
    let attempts: [StudyAttempt]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(attempts) { attempt in
                Image(systemName: attempt.correct ? "checkmark.circle.fill" : "xmark.circle")
                    .foregroundStyle(attempt.correct ? BrandColor.successText : BrandColor.textSecondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(attempts))
    }

    static func spoken(_ attempts: [StudyAttempt]) -> String {
        "Newest first: " + attempts.map { $0.correct ? "right" : "missed" }.joined(separator: ", ")
    }
}
