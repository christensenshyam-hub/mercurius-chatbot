import SwiftUI
import ChatFeature
import DesignSystem
import NetworkingKit
import PersistenceKit

/// The Study tab (spec §4, §7): "Practice this week's questions", saved
/// subjects, recent skills, unfinished practice, "Choose a topic" and a few
/// starter topics. Useful with no history at all: a topic typed the night
/// before a test starts five fresh questions at once.
public struct StudyView: View {
    @Bindable var launcher: StudyLauncher

    @State private var topicText = ""
    @State private var showBuildTest = false
    @State private var buildSubject: String?
    @State private var pendingDiscard: StudySession?
    @State private var changeFailed = false
    @Environment(\.brandLook) private var look

    public init(launcher: StudyLauncher) {
        self.launcher = launcher
    }

    private var bank: StudyBankModel { launcher.bank }
    private var available: Bool { launcher.isAvailable() }

    /// Where an unfinished session picks up: practice opens the first
    /// question not yet checked (`StudySessionModel.restore`); a test, where
    /// the student was.
    static func resumeIndex(_ session: StudySession) -> Int {
        guard session.feedback else { return session.position }
        return session.itemOrder.firstIndex { session.outcomes[$0] == nil } ?? session.itemOrder.count
    }

    /// `stillWriting`: the set was closed while its questions were coming, so
    /// it may have more than are here.
    static func resumeLine(_ session: StudySession, stillWriting: Bool) -> String {
        if session.itemOrder.isEmpty { return StudyCopy.notStarted }
        let next = resumeIndex(session)
        if session.state == .submitted || (next >= session.itemOrder.count && !stillWriting) { return StudyCopy.seeResults }
        return StudyCopy.resumeLine(position: next,
                                    total: stillWriting ? session.requestedCount : session.itemOrder.count)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BrandSpacing.xl) {
                    if !available {
                        banner(StudyCopy.unavailable, systemImage: "exclamationmark.circle")
                    }
                    if bank.hasUnsavedChanges { unsavedNote }
                    if bank.offersInvitation {
                        SaveTopicsInvitationCard(onSave: { bank.acceptSaving() },
                                                 onNotNow: { bank.declineSaving() })
                    } else if bank.saveChoice == .off {
                        notSavingNote
                    }
                    reviewCard
                    if let reviews = launcher.reviews {
                        ReviewSections(launcher: launcher, reviews: reviews)
                    }
                    unfinished
                    chooseTopic
                    savedSubjects
                    recentSkills
                    starters
                    if !bank.data.skills.isEmpty || bank.saveChoice != .unset {
                        NavigationLink {
                            SavedTopicsView(bank: bank)
                        } label: {
                            Label(StudyCopy.manageLabel, systemImage: "slider.horizontal.3")
                                .font(BrandFont.body)
                                .foregroundStyle(BrandColor.accentText)
                                .frame(minHeight: 44)
                        }
                    }
                }
                .padding(.horizontal, BrandSpacing.lg)
                .padding(.vertical, BrandSpacing.md)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(BrandColor.background)
            .navigationTitle(StudyCopy.studyTitle)
            // Merc's, whatever the chat behind wears (see CurriculumView).
            .brandTheme(.merc)
        }
        .sheet(isPresented: $showBuildTest) {
            BuildTestView(bank: bank, initialSubject: buildSubject, available: available) { subject, topic, count, feedback in
                showBuildTest = false
                afterSheetCloses { launcher.startTest(subject: subject, topic: topic, count: count, feedback: feedback) }
            } onTopic: { skill, count, feedback in
                showBuildTest = false
                afterSheetCloses { launcher.startTopic(skill, origin: .topic, count: count, feedback: feedback) }
            } onCancel: {
                showBuildTest = false
            }
            .largerText()
        }
        .brandPrompts {
            $0.confirmationDialog(StudyCopy.discardTitle, isPresented: Binding(
                get: { pendingDiscard != nil }, set: { if !$0 { pendingDiscard = nil } }), titleVisibility: .visible) {
                Button("Discard", role: .destructive) {
                    if let session = pendingDiscard { changeFailed = !bank.removeSession(id: session.id) }
                    pendingDiscard = nil
                }
                Button("Keep", role: .cancel) { pendingDiscard = nil }
            } message: {
                Text(StudyCopy.discardMessage)
            }
        }
        .brandPrompts {
            $0.alert(StudyCopy.changeNotSaved, isPresented: $changeFailed) { Button("OK", role: .cancel) {} }
        }
    }

    // MARK: - Sections

    private var unsavedNote: some View {
        VStack(alignment: .leading, spacing: 0) {
            banner(StudyCopy.unsavedChanges, systemImage: "exclamationmark.circle")
            Button(StudyCopy.retrySavingLabel) { bank.retrySaving() }
                .font(BrandFont.caption.weight(.semibold))
                .foregroundStyle(BrandColor.accentText)
                .frame(minHeight: 44)
        }
    }

    private var notSavingNote: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Text(StudyCopy.notSavingNote)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(StudyCopy.turnOnSaving) { bank.setSaving(true) }
                .font(BrandFont.caption.weight(.semibold))
                .foregroundStyle(BrandColor.accentText)
                .frame(minHeight: 44)
        }
    }

    /// The home card: real values only (spec §8).
    @ViewBuilder
    private var reviewCard: some View {
        if launcher.canQuickReview {
            card {
                Text(WeeklyRecap.line(data: bank.data, now: Date(), reviewSize: StudyLauncher.reviewSize)
                     ?? StudyCopy.savedReviewLine(count: bank.data.skills.count, reviewSize: StudyLauncher.reviewSize))
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                BrandButton(StudyCopy.quickReviewLabel, style: .primary, isEnabled: available) {
                    launcher.startQuickReview()
                }
                BrandButton(StudyCopy.buildTestLabel, style: .secondary, isEnabled: available) {
                    buildSubject = nil
                    showBuildTest = true
                }
            }
        } else {
            VStack(alignment: .leading, spacing: BrandSpacing.sm) {
                Text(StudyCopy.emptyStudy)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                // Spec §7: Build a test is one of the three starting points,
                // with nothing saved too (its typed-topic path, and the test
                // option that holds feedback until the end). Final review
                // spec-conformance F4.
                BrandButton(StudyCopy.buildTestLabel, style: .secondary, isEnabled: available) {
                    buildSubject = nil
                    showBuildTest = true
                }
            }
        }
    }

    @ViewBuilder
    private var unfinished: some View {
        let sessions = bank.unfinishedSessions
        if !sessions.isEmpty {
            section(StudyCopy.unfinishedTitle) {
                ForEach(sessions, id: \.0.id) { session, shelf in
                    HStack(spacing: BrandSpacing.sm) {
                        Button {
                            launcher.resume(session, shelf: shelf)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.title)
                                    .font(BrandFont.bodyEmphasized)
                                    .foregroundStyle(BrandColor.text)
                                    .multilineTextAlignment(.leading)
                                Text(Self.resumeLine(session, stillWriting: bank.isStillWriting(id: session.id, on: shelf)))
                                    .font(BrandFont.caption)
                                    .foregroundStyle(BrandColor.textSecondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!available)
                        .accessibilityHint("Continues where you left off")
                        Button {
                            pendingDiscard = session
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(BrandColor.textSecondary)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Discard \(session.title)")
                    }
                }
            }
        }
    }

    private var chooseTopic: some View {
        section(StudyCopy.chooseTopicTitle) {
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                Text(StudyCopy.topicLabel)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.text)
                    .accessibilityHidden(true)
                TextField(text: $topicText,
                          prompt: Text(StudyCopy.chooseTopicPrompt).foregroundStyle(BrandColor.placeholder)) {
                    Text(StudyCopy.topicLabel)
                }
                .textFieldStyle(.plain)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .submitLabel(.go)
                .onSubmit(startTopic)
                .padding(.vertical, 10)
                .padding(.horizontal, BrandSpacing.sm)
                // The white look's grey edge is too pale on the raised fill.
                .background(look == .white ? BrandColor.surface : BrandColor.surfaceElevated,
                            in: RoundedRectangle(cornerRadius: BrandRadius.sm))
                .overlay(RoundedRectangle(cornerRadius: BrandRadius.sm).stroke(BrandColor.controlEdge, lineWidth: 1))
                .accessibilityLabel(StudyCopy.topicLabel)
            }
            BrandButton(StudyCopy.startLabel(count: StudyLauncher.reviewSize), style: .primary,
                        isEnabled: canStartTopic, action: startTopic)
            if !canStartTopic {
                Text(available ? StudyCopy.startNeedsTopic : StudyCopy.unavailable)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(StudyCopy.topicPrivacyNote)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The session sheet hangs off the tab view; it can only present once
    /// this view's own sheet has finished closing.
    private func afterSheetCloses(_ action: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            action()
        }
    }

    private var canStartTopic: Bool { available && TopicParser.parse(topicText) != nil }

    private func startTopic() {
        guard available, let skill = TopicParser.parse(topicText) else { return }
        launcher.startTopic(skill, origin: .topic)
        topicText = ""
    }

    @ViewBuilder
    private var savedSubjects: some View {
        let subjects = Self.subjects(in: bank.data)
        if !subjects.isEmpty {
            section(StudyCopy.savedSubjectsTitle) {
                ForEach(subjects, id: \.0) { subject, count in
                    rowButton(title: subject, detail: StudyCopy.skillCount(count)) {
                        buildSubject = subject
                        showBuildTest = true
                    }
                    .disabled(!available)
                    .accessibilityHint("Builds a test on \(subject)")
                }
            }
        }
    }

    @ViewBuilder
    private var recentSkills: some View {
        let skills = bank.data.skills.sorted { $0.lastUsedAt > $1.lastUsedAt }.prefix(5)
        if !skills.isEmpty {
            section(StudyCopy.recentSkillsTitle) {
                ForEach(Array(skills)) { skill in
                    rowButton(title: skill.shownName, detail: skill.displaySubject) {
                        launcher.practice(skill: skill)
                    }
                    .disabled(!available)
                    .accessibilityHint("Starts a new question on this skill")
                    .contextMenu {
                        Button(StudyCopy.removeLabel, role: .destructive) {
                            changeFailed = !bank.removeSkill(id: skill.id)
                        }
                    }
                }
            }
        }
    }

    private var starters: some View {
        section(StudyCopy.startersTitle) {
            Text(StudyCopy.startersNote)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(StarterTopics.all) { starter in
                rowButton(title: starter.skill.skill, detail: "\(starter.course) · \(starter.skill.topic)") {
                    launcher.startTopic(starter.skill, origin: .starter)
                }
                .disabled(!available)
                .accessibilityHint("Starts \(StudyLauncher.reviewSize) practice questions on this starter topic")
            }
        }
    }

    // MARK: - Pieces

    static func subjects(in data: StudyBankData) -> [(String, Int)] {
        var counts: [String: Int] = [:]
        for skill in data.skills { counts[skill.displaySubject, default: 0] += 1 }
        return counts.sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { ($0.key, $0.value) }
    }

    private func banner(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.text)
            .fixedSize(horizontal: false, vertical: true)
            .padding(BrandSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.md))
            // On white the card is the page's colour. Clear at night.
            .overlay(RoundedRectangle(cornerRadius: BrandRadius.md).strokeBorder(BrandColor.accentEdge(0, isControl: false), lineWidth: 1))
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) { content() }
            .padding(BrandSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg))
            .overlay(RoundedRectangle(cornerRadius: BrandRadius.lg).stroke(BrandColor.border, lineWidth: 1))
    }
}

/// A section heading and its rows (Study and Progress).
func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: BrandSpacing.sm) {
        Text(title)
            .font(BrandFont.subheading)
            .foregroundStyle(BrandColor.text)
            .accessibilityAddTraits(.isHeader)
        content()
    }
}

/// A tappable row: a title and a quieter detail line.
func rowButton(title: String, detail: String?, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: BrandSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, BrandSpacing.sm)
        .padding(.horizontal, BrandSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.md))
        // On white the row is the page's colour. Clear at night.
        .overlay(RoundedRectangle(cornerRadius: BrandRadius.md).strokeBorder(BrandColor.accentEdge(0), lineWidth: 1))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
}

extension View {
    /// The session and single-skill practice sheets Study and Progress
    /// start. Attach ONCE, above both tabs (one presenter for one state).
    public func studySheets(_ launcher: StudyLauncher) -> some View {
        modifier(StudySheets(launcher: launcher))
    }
}

private struct StudySheets: ViewModifier {
    @Bindable var launcher: StudyLauncher

    func body(content: Content) -> some View {
        content
            .sheet(item: $launcher.activeSession) { active in
                StudySessionView(
                    model: active.model,
                    onStartFollowUp: { entries, harder in
                        launcher.startFollowUp(from: active.model, entries: entries, harder: harder)
                    },
                    onClose: { launcher.activeSession = nil })
                .id(active.id)
                .largerText()
                .tint(BrandColor.accentText)
            }
            .sheet(item: $launcher.singleSkill) { launch in
                PracticeView(model: launcher.makePracticeModel(for: launch),
                             dismissAction: { launcher.singleSkill = nil })
                .largerText()
                .tint(BrandColor.accentText)
            }
    }
}
