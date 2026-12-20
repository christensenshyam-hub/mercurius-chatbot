import SwiftUI
import DesignSystem
import PersistenceKit

/// "Manage saved topics" (spec §6): turn future saving on or off, correct a
/// skill's labels, remove one, or clear the whole bank. Turning saving off
/// and clearing are separate on purpose.
public struct SavedTopicsView: View {
    let bank: StudyBankModel

    @State private var confirmClear = false
    @State private var editing: StudySkill?

    public init(bank: StudyBankModel) {
        self.bank = bank
    }

    public var body: some View {
        Form {
            Section {
                Toggle(StudyCopy.savingToggle, isOn: Binding(
                    get: { bank.savesTopics }, set: { bank.setSaving($0) }))
            } footer: {
                VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                    Text(StudyCopy.savingExplainer)
                    Text(StudyCopy.savingOffNote)
                    if !bank.isPersistent {
                        Text("Saving isn't available on this device right now, so topics last until you close the app.")
                    }
                }
            }
            ForEach(StudyView.subjects(in: bank.data), id: \.0) { subject, _ in
                Section {
                    ForEach(bank.data.skills.filter { $0.displaySubject == subject }) { skill in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(skill.displayName).font(BrandFont.body)
                            if !skill.topic.isEmpty, skill.topic != skill.displayName {
                                Text(skill.topic).font(BrandFont.caption).foregroundStyle(BrandColor.textSecondary)
                            }
                        }
                        .swipeActions {
                            Button(StudyCopy.removeLabel, role: .destructive) { bank.removeSkill(id: skill.id) }
                            Button(StudyCopy.editLabel) { editing = skill }
                        }
                        .contextMenu {
                            Button(StudyCopy.editLabel) { editing = skill }
                            Button(StudyCopy.removeLabel, role: .destructive) { bank.removeSkill(id: skill.id) }
                        }
                        .accessibilityAction(named: StudyCopy.editLabel) { editing = skill }
                        .accessibilityAction(named: StudyCopy.removeLabel) { bank.removeSkill(id: skill.id) }
                    }
                } header: {
                    Text(subject)
                } footer: {
                    if subject == StudyBankData.unassignedSubject { Text(StudyCopy.unassignedNote) }
                }
            }
            if !bank.data.isEmpty {
                Section {
                    Button(StudyCopy.clearLabel, role: .destructive) { confirmClear = true }
                }
            }
        }
        .navigationTitle(StudyCopy.savedTopicsTitle)
        .alert(StudyCopy.clearTitle, isPresented: $confirmClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { bank.clearSavedTopics() }
        } message: {
            Text(StudyCopy.clearMessage)
        }
        .sheet(item: $editing) { skill in
            EditSkillView(skill: skill) { subject, topic, name in
                bank.editSkill(id: skill.id, subject: subject, topic: topic, skill: name)
                editing = nil
            } onCancel: {
                editing = nil
            }
        }
    }
}

/// Correct a skill's subject, topic and name (spec §6 "Let the student
/// correct the subject").
struct EditSkillView: View {
    let onSave: (String, String, String) -> Void
    let onCancel: () -> Void

    @State private var subject: String
    @State private var topic: String
    @State private var name: String

    init(skill: StudySkill, onSave: @escaping (String, String, String) -> Void, onCancel: @escaping () -> Void) {
        self.onSave = onSave
        self.onCancel = onCancel
        _subject = State(initialValue: skill.assigned ? skill.subject : "")
        _topic = State(initialValue: skill.topic)
        _name = State(initialValue: skill.skill)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Subject", text: $subject)
                TextField("Topic", text: $topic)
                TextField("Skill", text: $name)
            }
            .navigationTitle(StudyCopy.editLabel)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(subject, topic, name) }
                        .disabled(subject.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .tint(BrandColor.accentText)
    }
}
