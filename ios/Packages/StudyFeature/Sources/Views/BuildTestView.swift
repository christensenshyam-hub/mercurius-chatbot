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

    private var subjects: [String] { StudyView.subjects(in: bank.data).map(\.0) }

    private var topics: [String] {
        guard let subject else { return [] }
        let skills = SelectionPolicy.filter(bank.data.skills, scope: StudyScope(subject: subject))
        return Array(Set(skills.map(\.topic).filter { !$0.isEmpty })).sorted()
    }

    private var typedSkill: CoachSkill? { TopicParser.parse(typedTopic) }

    var body: some View {
        NavigationStack {
            Form {
                if !subjects.isEmpty {
                    Section("Saved subject") {
                        Picker("Subject", selection: $subject) {
                            ForEach(subjects, id: \.self) { Text($0).tag(Optional($0)) }
                        }
                        .onChange(of: subject) { _, _ in topic = nil }
                        if !topics.isEmpty {
                            Picker("Topic", selection: $topic) {
                                Text("All topics").tag(String?.none)
                                ForEach(topics, id: \.self) { Text($0).tag(Optional($0)) }
                            }
                        }
                    }
                }
                Section {
                    TextField(StudyCopy.chooseTopicPrompt, text: $typedTopic)
                        .accessibilityLabel("Or type a topic")
                } header: {
                    Text(subjects.isEmpty ? StudyCopy.chooseTopicTitle : "Or type a topic")
                } footer: {
                    Text(typedSkill == nil ? StudyCopy.chooseTopicHint
                                           : "\(StudyCopy.topicPracticeLabel). \(StudyCopy.topicPrivacyNote)")
                }
                Section("Questions") {
                    Picker("Questions", selection: $count) {
                        ForEach(Self.counts, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Picker("Mode", selection: $feedback) {
                        Text(StudyCopy.practiceModeLabel).tag(true)
                        Text(StudyCopy.testModeLabel).tag(false)
                    }
                    #if os(iOS)
                    .pickerStyle(.inline)
                    #endif
                    .labelsHidden()
                } footer: {
                    Text(feedback ? StudyCopy.practiceModeDetail : StudyCopy.testModeDetail)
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
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start", action: start)
                        .fontWeight(.semibold)
                        .disabled(!canStart)
                }
            }
        }
        .tint(BrandColor.accentText)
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
