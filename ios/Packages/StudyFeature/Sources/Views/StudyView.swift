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
    #if os(iOS)
    @FocusState private var topicFocused: Bool
    /// The page's own width, for the review card. Merc's place is kept until
    /// it is known.
    @State private var pageWidth: CGFloat = 390
    @Environment(\.dynamicTypeSize) private var typeSize
    #endif
    @State private var opening = StudyRun()
    @Environment(\.brandLook) private var look

    private var isWhite: Bool { look == .white }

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
                VStack(alignment: .leading, spacing: isWhite ? 28 : BrandSpacing.xl) {
                    if !available {
                        banner(StudyCopy.unavailable, systemImage: "exclamationmark.circle")
                    }
                    if bank.hasUnsavedChanges { unsavedNote }
                    if bank.offersInvitation {
                        if !isWhite { invitation }
                    } else if bank.saveChoice == .off {
                        notSavingNote
                    }
                    reviewCard.studyOpening(.card, opening)
                    // Over the card it is so tall that the card's buttons are
                    // under the tab bar.
                    if isWhite, bank.offersInvitation { invitation }
                    if let reviews = launcher.reviews {
                        ReviewSections(launcher: launcher, reviews: reviews)
                    }
                    unfinished
                    chooseTopic.studyOpening(.choose, opening)
                    savedSubjects
                    recentSkills
                    starters
                    if !bank.data.skills.isEmpty || bank.saveChoice != .unset {
                        NavigationLink {
                            SavedTopicsView(bank: bank)
                        } label: {
                            manageLabel
                        }
                        .pressStyle(isWhite)
                    }
                }
                .padding(.horizontal, BrandSpacing.lg)
                .padding(.vertical, BrandSpacing.md)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
                .underWhitePageBar(heading: StudyCopy.studyTitle)
            }
            .scrollDismissesKeyboard(.interactively)
            #if os(iOS)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
            #endif
            .background(BrandColor.background)
            .navigationTitle(StudyCopy.studyTitle)
            .whitePageBar()
            // Merc's, whatever the chat behind wears (see CurriculumView).
            .brandTheme(.merc)
        }
        // Once for the tab, not on each way back to it.
        .onAppear { if isWhite { opening.begin(for: StudyOpening.end) } }
        .onDisappear { opening.finish() }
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

    private var invitation: some View {
        SaveTopicsInvitationCard(onSave: { bank.acceptSaving() }, onNotNow: { bank.declineSaving() })
    }

    @ViewBuilder
    private var unsavedNote: some View {
        #if os(iOS)
        if isWhite {
            noteCard {
                Label {
                    Text(StudyCopy.unsavedChanges).foregroundStyle(BrandColor.text)
                } icon: {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(BrandColor.errorText)
                }
                .font(BrandFont.caption)
                .fixedSize(horizontal: false, vertical: true)
                WhiteSmallButton(title: StudyCopy.retrySavingLabel) { bank.retrySaving() }
            }
        } else {
            classicUnsavedNote
        }
        #else
        classicUnsavedNote
        #endif
    }

    private var classicUnsavedNote: some View {
        VStack(alignment: .leading, spacing: 0) {
            banner(StudyCopy.unsavedChanges, systemImage: "exclamationmark.circle")
            Button(StudyCopy.retrySavingLabel) { bank.retrySaving() }
                .font(BrandFont.caption.weight(.semibold))
                .foregroundStyle(BrandColor.accentText)
                .frame(minHeight: 44)
        }
    }

    @ViewBuilder
    private var notSavingNote: some View {
        #if os(iOS)
        if isWhite {
            noteCard {
                Text(StudyCopy.notSavingNote)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                WhiteSmallButton(title: StudyCopy.turnOnSaving) { bank.setSaving(true) }
            }
        } else {
            classicNotSavingNote
        }
        #else
        classicNotSavingNote
        #endif
    }

    private var classicNotSavingNote: some View {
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

    private var recap: String {
        WeeklyRecap.line(data: bank.data, now: Date(), reviewSize: StudyLauncher.reviewSize)
            ?? StudyCopy.savedReviewLine(count: bank.data.skills.count, reviewSize: StudyLauncher.reviewSize)
    }

    private var manageLabel: some View {
        #if os(iOS)
        Group { if isWhite { whiteManageLabel } else { classicManageLabel } }
        #else
        classicManageLabel
        #endif
    }

    private var classicManageLabel: some View {
        Label(StudyCopy.manageLabel, systemImage: "slider.horizontal.3")
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.accentText)
            .frame(minHeight: 44)
    }

    #if os(iOS)
    private var whiteManageLabel: some View {
        HStack(spacing: BrandSpacing.sm) {
            Label {
                Text(StudyCopy.manageLabel).foregroundStyle(BrandColor.text)
            } icon: {
                Image(systemName: "slider.horizontal.3").foregroundStyle(BrandColor.accentText)
            }
            .font(BrandFont.body)
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            WhiteChevron()
        }
        .padding(.vertical, BrandSpacing.md)
        .padding(.horizontal, BrandSpacing.lg)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .studyControl()
    }

    private var whiteReviewCard: some View {
        let isReady = launcher.canQuickReview
        return StudyReviewCard(line: isReady ? recap : StudyCopy.emptyStudy, isTitle: isReady, pageWidth: pageWidth,
                               run: opening) {
            if isReady {
                BrandButton(StudyCopy.quickReviewLabel, style: .primary, isEnabled: available) {
                    launcher.startQuickReview()
                }
            }
            BrandButton(StudyCopy.buildTestLabel, style: .secondary, isEnabled: available) {
                buildSubject = nil
                showBuildTest = true
            }
        }
    }
    #endif

    /// The home card: real values only (spec §8).
    @ViewBuilder
    private var reviewCard: some View {
        #if os(iOS)
        if isWhite { whiteReviewCard } else { classicReviewCard }
        #else
        classicReviewCard
        #endif
    }

    @ViewBuilder
    private var classicReviewCard: some View {
        if launcher.canQuickReview {
            card {
                Text(recap)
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
                #if os(iOS)
                if isWhite { whiteUnfinished(sessions) } else { classicUnfinished(sessions) }
                #else
                classicUnfinished(sessions)
                #endif
            }
        }
    }

    #if os(iOS)
    private func whiteUnfinished(_ sessions: [(StudySession, StudyBankModel.Shelf)]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(sessions.enumerated()), id: \.element.0.id) { index, entry in
                let (session, shelf) = entry
                if index > 0 { WhiteRule() }
                HStack(spacing: 0) {
                    Button {
                        launcher.resume(session, shelf: shelf)
                    } label: {
                        HStack(spacing: BrandSpacing.sm) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.title)
                                    .font(BrandFont.body.weight(.medium))
                                    .foregroundStyle(available ? BrandColor.text : BrandColor.textSecondary)
                                Text(Self.resumeLine(session, stillWriting: bank.isStillWriting(id: session.id, on: shelf)))
                                    .font(BrandFont.caption)
                                    .foregroundStyle(available ? BrandColor.label : BrandColor.textSecondary)
                            }
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            WhiteChevron()
                        }
                        .padding(.vertical, BrandSpacing.md)
                        .padding(.leading, BrandSpacing.lg)
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(BrandPressStyle())
                    .disabled(!available)
                    .accessibilityHint("Continues where you left off")
                    Button {
                        pendingDiscard = session
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(BrandColor.label)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BrandPressStyle())
                    .accessibilityLabel("Discard \(session.title)")
                    .padding(.horizontal, BrandSpacing.xs)
                }
            }
        }
        .hairlineCard()
    }
    #endif

    private func classicUnfinished(_ sessions: [(StudySession, StudyBankModel.Shelf)]) -> some View {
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

    private var chooseTopic: some View {
        section(StudyCopy.chooseTopicTitle) {
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                Text(StudyCopy.topicLabel)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.text)
                    .accessibilityHidden(true)
                topicField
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

    @ViewBuilder
    private var topicField: some View {
        let field = TextField(text: $topicText,
                              prompt: Text(StudyCopy.chooseTopicPrompt).foregroundStyle(BrandColor.placeholder)) {
            Text(StudyCopy.topicLabel)
        }
        .textFieldStyle(.plain)
        .font(BrandFont.body)
        .foregroundStyle(BrandColor.text)
        .submitLabel(.go)
        .onSubmit(startTopic)
        #if os(iOS)
        if isWhite {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            field
                .focused($topicFocused)
                .padding(.vertical, BrandSpacing.md)
                .padding(.horizontal, BrandSpacing.lg)
                .frame(minHeight: 50)
                .background {
                    // The field takes a tap on its words only.
                    shape.fill(BrandColor.surface).contentShape(shape)
                        .onTapGesture { topicFocused = true }
                        .accessibilityHidden(true)
                }
                .overlay(shape.strokeBorder(topicFocused ? BrandColor.accentText : BrandColor.controlEdge,
                                            lineWidth: topicFocused ? 1.5 : 1).allowsHitTesting(false))
        } else {
            classicTopicField(field)
        }
        #else
        classicTopicField(field)
        #endif
    }

    private func classicTopicField(_ field: some View) -> some View {
        field
            .padding(.vertical, 10)
            .padding(.horizontal, BrandSpacing.sm)
            .background(BrandColor.surfaceElevated, in: RoundedRectangle(cornerRadius: BrandRadius.sm))
            .overlay(RoundedRectangle(cornerRadius: BrandRadius.sm).stroke(BrandColor.controlEdge, lineWidth: 1))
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

    @ViewBuilder
    private var starters: some View {
        #if os(iOS)
        if isWhite {
            VStack(alignment: .leading, spacing: BrandSpacing.md) {
                section(StudyCopy.startersTitle) { startersNote }.studyOpening(.starters, opening)
                // Side by side where they fit, or a row each at the largest text.
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: BrandSpacing.sm)) : AnyLayout(ChipFlow())
                layout {
                    ForEach(Array(StarterTopics.all.enumerated()), id: \.element.id) { index, starter in
                        starterButton(starter).studyOpening(.chip(index), opening)
                    }
                }
            }
        } else {
            starterRows
        }
        #else
        starterRows
        #endif
    }

    private var startersNote: some View {
        Text(StudyCopy.startersNote)
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var starterRows: some View {
        section(StudyCopy.startersTitle) {
            startersNote
            ForEach(StarterTopics.all) { starterButton($0) }
        }
    }

    private func starterButton(_ starter: StarterTopic) -> some View {
        let title = starter.skill.skill, detail = "\(starter.course) · \(starter.skill.topic)"
        let start = { launcher.startTopic(starter.skill, origin: .starter) }
        return Group {
            #if os(iOS)
            if isWhite {
                StarterChip(title: title, detail: detail, action: start)
            } else {
                rowButton(title: title, detail: detail, action: start)
            }
            #else
            rowButton(title: title, detail: detail, action: start)
            #endif
        }
        .disabled(!available)
        .accessibilityHint("Starts \(StudyLauncher.reviewSize) practice questions on this starter topic")
    }

    // MARK: - Pieces

    static func subjects(in data: StudyBankData) -> [(String, Int)] {
        var counts: [String: Int] = [:]
        for skill in data.skills { counts[skill.displaySubject, default: 0] += 1 }
        return counts.sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { ($0.key, $0.value) }
    }

    #if os(iOS)
    private func noteCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) { content() }
            .padding(BrandSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hairlineCard(radius: BrandRadius.answer)
    }
    #endif

    @ViewBuilder
    private func banner(_ text: String, systemImage: String) -> some View {
        #if os(iOS)
        if isWhite {
            noteCard {
                Label {
                    Text(text).foregroundStyle(BrandColor.text)
                } icon: {
                    Image(systemName: systemImage).foregroundStyle(BrandColor.accentText)
                }
                .font(BrandFont.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            classicBanner(text, systemImage: systemImage)
        }
        #else
        classicBanner(text, systemImage: systemImage)
        #endif
    }

    private func classicBanner(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.text)
            .fixedSize(horizontal: false, vertical: true)
            .padding(BrandSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.md))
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
    RowButton(title: title, detail: detail, action: action)
}

private struct RowButton: View {
    let title: String
    let detail: String?
    let action: () -> Void
    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    var body: some View {
        #if os(iOS)
        if look == .white {
            Button(action: action) { WhiteRowLabel(title: title, detail: detail) }
                .buttonStyle(BrandPressStyle())
        } else {
            classicBody
        }
        #else
        classicBody
        #endif
    }

    private var classicBody: some View {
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// A row's press: white's, or none as it was.
    @ViewBuilder func rowPress(_ isWhite: Bool) -> some View {
        #if os(iOS)
        if isWhite { buttonStyle(BrandPressStyle()) } else { buttonStyle(.plain) }
        #else
        buttonStyle(.plain)
        #endif
    }

    /// White's press. Elsewhere the control keeps the style it has.
    @ViewBuilder func pressStyle(_ isWhite: Bool) -> some View {
        #if os(iOS)
        if isWhite { buttonStyle(BrandPressStyle()) } else { self }
        #else
        self
        #endif
    }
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
