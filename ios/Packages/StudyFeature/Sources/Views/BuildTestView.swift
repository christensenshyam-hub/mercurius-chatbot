import SwiftUI
import ChatFeature
import DesignSystem
import NetworkingKit
import PersistenceKit

/// "Build a test" (spec §7): a saved subject, optionally narrowed to a
/// topic, or a typed topic; 5 or 10 questions; practice with feedback after
/// each question, or a test that withholds feedback until it is submitted.
/// Twenty isn't offered: the per-minute limit and a 20-item generation would
/// not be comfortable today.
struct BuildTestView: View {
    let bank: StudyBankModel
    let available: Bool
    let onStart: (String?, String?, Int, Bool) -> Void
    let onTopic: (CoachSkill, Int, Bool) -> Void
    let onCancel: () -> Void

    @State private var subject: String?
    @State private var topic: String?
    @State private var typedTopic = ""
    @State private var count = 5
    @State private var feedback = true

    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    static let counts = [5, 10]

    init(bank: StudyBankModel, initialSubject: String?, available: Bool,
         onStart: @escaping (String?, String?, Int, Bool) -> Void,
         onTopic: @escaping (CoachSkill, Int, Bool) -> Void,
         onCancel: @escaping () -> Void) {
        self.bank = bank
        self.available = available
        self.onStart = onStart
        self.onTopic = onTopic
        self.onCancel = onCancel
        _subject = State(initialValue: initialSubject ?? StudyView.subjects(in: bank.data).first?.0)
    }

    private var modePicker: some View {
        Picker("Mode", selection: $feedback) {
            Text(StudyCopy.practiceModeLabel).tag(true)
            Text(StudyCopy.testModeLabel).tag(false)
        }
        .labelsHidden()
    }

    #if os(iOS)
    private func whiteMode(_ title: String, feedback isOn: Bool) -> some View {
        Button { feedback = isOn } label: {
            HStack {
                Text(title).foregroundStyle(BrandColor.text)
                Spacer(minLength: BrandSpacing.sm)
                if feedback == isOn {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(BrandColor.accentText)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityAddTraits(feedback == isOn ? .isSelected : [])
    }
    #endif

    private var subjects: [String] { StudyView.subjects(in: bank.data).map(\.0) }

    private var topics: [String] {
        guard let subject else { return [] }
        let skills = SelectionPolicy.filter(bank.data.skills, scope: StudyScope(subject: subject))
        return Array(Set(skills.map(\.topic).filter { !$0.isEmpty })).sorted()
    }

    private var typedSkill: CoachSkill? { TopicParser.parse(typedTopic) }

    var body: some View {
        NavigationStack {
            StudyForm {
                if !subjects.isEmpty {
                    Section {
                        Picker(StudyCopy.subjectLabel, selection: $subject) {
                            ForEach(subjects, id: \.self) { Text($0).tag(Optional($0)) }
                        }
                        .onChange(of: subject) { _, _ in topic = nil }
                        .whiteFormRow(topics.isEmpty ? .only : .first)
                        if !topics.isEmpty {
                            Picker(StudyCopy.topicFieldLabel, selection: $topic) {
                                Text("All topics").tag(String?.none)
                                ForEach(topics, id: \.self) { Text($0).tag(Optional($0)) }
                            }
                            .whiteFormRow(.last)
                        }
                    } header: {
                        StudyFormCaption(StudyCopy.savedSubjectTitle)
                    }
                }
                Section {
                    TextField("", text: $typedTopic,
                              prompt: Text(StudyCopy.chooseTopicPrompt).foregroundStyle(BrandColor.placeholder))
                        .accessibilityLabel(topicLabel)
                        .whiteFormRow(.only, isField: true)
                } header: {
                    StudyFormCaption(topicLabel)
                } footer: {
                    StudyFormCaption(typedSkill == nil ? StudyCopy.chooseTopicHint
                                                       : "\(StudyCopy.topicPracticeLabel). \(StudyCopy.topicPrivacyNote)")
                }
                Section {
                    Picker(StudyCopy.questionsLabel, selection: $count) {
                        ForEach(Self.counts, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .whiteFormRow(.only)
                } header: {
                    StudyFormCaption(StudyCopy.questionsLabel)
                }
                Section {
                    #if os(iOS)
                    if look == .white {
                        // An inline picker gives both its rows the same edges.
                        whiteMode(StudyCopy.practiceModeLabel, feedback: true).whiteFormRow(.first)
                        whiteMode(StudyCopy.testModeLabel, feedback: false).whiteFormRow(.last)
                    } else {
                        modePicker.pickerStyle(.inline)
                    }
                    #else
                    modePicker
                    #endif
                } footer: {
                    StudyFormCaption(feedback ? StudyCopy.practiceModeDetail : StudyCopy.testModeDetail)
                }
            }
            .navigationTitle(StudyCopy.buildTestLabel)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { startBar }
        }
        .tint(BrandColor.accentText)
    }

    private var topicLabel: String { subjects.isEmpty ? StudyCopy.topicLabel : StudyCopy.typedTopicLabel }

    /// Start, and while it is off, what it is waiting for.
    private var startBar: some View {
        VStack(spacing: BrandSpacing.xs) {
            BrandButton(StudyCopy.startLabel(count: count), style: .primary, isEnabled: canStart, action: start)
            if let note = startNote {
                Text(note)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, BrandSpacing.lg)
        .padding(.vertical, BrandSpacing.sm)
        .background(BrandColor.background)
        #if os(iOS)
        .overlay(alignment: .top) { if look == .white { WhiteRule() } }
        #endif
    }

    private var startNote: String? {
        if !available { return StudyCopy.unavailable }
        return canStart ? nil : (subjects.isEmpty ? StudyCopy.startNeedsTopic : StudyCopy.startNeedsSubject)
    }

    private var canStart: Bool {
        guard available else { return false }
        return typedSkill != nil || subject != nil
    }

    private func start() {
        if let skill = typedSkill {
            onTopic(skill, count, feedback)
        } else {
            onStart(subject, topic, count, feedback)
        }
    }
}
