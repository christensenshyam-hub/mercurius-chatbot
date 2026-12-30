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
    @State private var changeFailed = false
    @Environment(\.brandLook) private var look

    public init(bank: StudyBankModel) {
        self.bank = bank
    }

    public var body: some View {
        StudyForm {
            Section {
                Toggle(StudyCopy.savingToggle, isOn: Binding(
                    get: { bank.savesTopics }, set: { bank.setSaving($0) }))
                    .tint(BrandColor.accent)
                    .brandSwitch()
                    .whiteFormRow(.only)
            } footer: {
                VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                    StudyFormCaption(StudyCopy.savingExplainer)
                    StudyFormCaption(StudyCopy.savingOffNote)
                    if !bank.isPersistent {
                        StudyFormCaption("Saving isn't available on this device right now, so topics last until you close the app.")
                    }
                }
            }
            ForEach(StudyView.subjects(in: bank.data), id: \.0) { subject, _ in
                Section {
                    let skills = bank.data.skills.filter { $0.displaySubject == subject }
                    ForEach(skills) { skill in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(skill.shownName).font(BrandFont.body)
                            if !skill.topic.isEmpty, skill.topic != skill.displayName {
                                Text(skill.topic).font(BrandFont.caption).foregroundStyle(BrandColor.textSecondary)
                            }
                        }
                        .whiteFormRow(FormRowPlace(skills.firstIndex(of: skill) ?? 0, of: skills.count))
                        .swipeActions {
                            Button(StudyCopy.removeLabel, role: .destructive) { remove(skill) }
                                .tint(look == .white ? BrandColor.errorText : BrandColor.error)
                            Button(StudyCopy.editLabel) { editing = skill }
                        }
                        .contextMenu {
                            Button(StudyCopy.editLabel) { editing = skill }
                            Button(StudyCopy.removeLabel, role: .destructive) { remove(skill) }
                        }
                        .accessibilityAction(named: StudyCopy.editLabel) { editing = skill }
                        .accessibilityAction(named: StudyCopy.removeLabel) { remove(skill) }
                    }
                } header: {
                    StudyFormCaption(subject)
                } footer: {
                    if subject == StudyBankData.unassignedSubject { StudyFormCaption(StudyCopy.unassignedNote) }
                }
            }
            if bank.hasSomethingToClear {
                Section {
                    Button(StudyCopy.clearLabel, role: .destructive) { confirmClear = true }
                        .foregroundStyle(BrandColor.errorText)
                        .whiteFormRow(.only)
                }
            } else if bank.canUndoClear {
                Section {
                    UndoRow(StudyCopy.clearedNotice) { changeFailed = !bank.undoClear() }
                        .whiteFormRow(.only)
                }
            }
        }
        .navigationTitle(StudyCopy.savedTopicsTitle)
        .brandPrompts {
            $0.alert(StudyCopy.clearTitle, isPresented: $confirmClear) {
                Button("Cancel", role: .cancel) {}
                Button("Clear", role: .destructive) { bank.clearSavedTopics() }
            } message: {
                Text(StudyCopy.clearMessage(studyDays: bank.loop?.isOn == true))
            }
        }
        .brandPrompts {
            $0.alert(StudyCopy.changeNotSaved, isPresented: $changeFailed) { Button("OK", role: .cancel) {} }
        }
        .sheet(item: $editing) { skill in
            EditSkillView(skill: skill) { subject, topic, name in
                editing = nil
                changeFailed = !bank.editSkill(id: skill.id, subject: subject.rawValue, topic: topic, skill: name)
            } onCancel: {
                editing = nil
            }
            .largerText()
        }
    }

    private func remove(_ skill: StudySkill) {
        changeFailed = !bank.removeSkill(id: skill.id)
    }
}

/// Correct a skill's subject, topic and name (spec §6 "Let the student
/// correct the subject"). The subject is picked from the fixed list, so an
/// edit can't start a second name for the same one.
struct EditSkillView: View {
    let onSave: (StudySubject, String, String) -> Void
    let onCancel: () -> Void

    @State private var subject: StudySubject
    @State private var topic: String
    @State private var name: String

    init(skill: StudySkill, onSave: @escaping (StudySubject, String, String) -> Void, onCancel: @escaping () -> Void) {
        self.onSave = onSave
        self.onCancel = onCancel
        _subject = State(initialValue: StudySubject.canonical(skill.subject))
        _topic = State(initialValue: skill.topic)
        _name = State(initialValue: skill.skill)
    }

    var body: some View {
        NavigationStack {
            StudyForm {
                Picker(StudyCopy.subjectLabel, selection: $subject) {
                    ForEach(StudySubject.allCases) { Text($0.rawValue).tag($0) }
                }
                .whiteFormRow(.only)
                Section {
                    TextField("", text: $topic).accessibilityLabel(StudyCopy.topicFieldLabel)
                        .whiteFormRow(.only, isField: true)
                } header: {
                    StudyFormCaption(StudyCopy.topicFieldLabel)
                }
                Section {
                    TextField("", text: $name).accessibilityLabel(StudyCopy.skillFieldLabel)
                        .whiteFormRow(.only, isField: true)
                } header: {
                    StudyFormCaption(StudyCopy.skillFieldLabel)
                }
            }
                .navigationTitle(StudyCopy.editLabel)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(subject, topic, name) }
                }
            }
        }
        .tint(BrandColor.accentText)
    }
}

/// A Form in the app's colors: Night's surfaces and hairlines in place of the
/// system's neutral greys, as Settings has. The Mac keeps the system's Form.
struct StudyForm<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.brandLook) private var look

    var body: some View {
        #if os(iOS)
        Form {
            // On white each row draws its own edge (`whiteFormRow`).
            Group {
                if look == .white { content } else { content.listRowBackground(BrandColor.surface) }
            }
            .listRowSeparatorTint(BrandColor.border)
        }
        .foregroundStyle(BrandColor.text)
        .whiteFormColumn()
        .scrollContentBackground(.hidden)
        .background(BrandColor.background)
        #else
        Form { content }
        #endif
    }
}

/// A StudyForm section's header or footer, in Night's secondary ink.
struct StudyFormCaption: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .foregroundStyle(BrandColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
