import SwiftUI
import DesignSystem

/// Pushed from Settings. A plain-language version of the disclosure the
/// student agreed to at first launch, plus the way to take that agreement
/// back. Withdrawing consent is the full deletion (server + device) followed
/// by the host re-showing the agreement, so nothing is sent until they
/// agree again.
struct PrivacyChoicesView: View {
    let model: SettingsViewModel

    @State private var showWithdrawConfirm = false
    @State private var withdrawFailure: String?
    @State private var resetFailure: String?
    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    var body: some View {
        Form {
            #if os(iOS)
            // As in Settings: on white each row brings its own ground and
            // edge; at night the rows are Night's lit surface.
            if look == .white {
                sections
                    .listRowSeparatorTint(BrandColor.border)
            } else {
                sections
                    .listRowBackground(BrandColor.surface)
                    .listRowSeparatorTint(BrandColor.border)
            }
            #else
            // The Mac's Settings sheet keeps its own rows.
            sections
            #endif
        }
        .whiteFormRowHeight()
        .scrollContentBackground(.hidden)
        .background(BrandColor.background)
        .navigationTitle("Privacy choices")
#if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        // Popping back mid-erasure would reach the Settings Done button's
        // sibling paths; keep the user here until the server has answered.
        .navigationBarBackButtonHidden(model.isDeleteInProgress)
#endif
        .brandPrompts {
            $0.alert(
                "Withdraw consent?",
                isPresented: $showWithdrawConfirm
            ) {
                Button("Cancel", role: .cancel) { }
                Button("Withdraw", role: .destructive, action: withdraw)
            } message: {
                Text("This erases your chats, \(PrivacyDraftCopy.erased(studyAlso: studyAlso, showsStreak: model.showsStreak)) on this device and on our server, removes your anonymous ID, and shows the agreement again before you can chat. A new ID is made only if you agree again. This can't be undone.")
            }
        }
        .modifier(DeleteFailureAlert(
            message: $withdrawFailure,
            retry: withdraw,
            notice: { model.deviceOnlyResetNotice() },
            resetDeviceOnly: withdrawLocally
        ))
        .modifier(ResetFailureAlert(message: $resetFailure))
    }

    // MARK: - Actions

    private func withdraw() {
        Task {
            let ok = await model.withdrawConsent()
            if !ok {
                withdrawFailure = model.deleteErrorMessage
                model.clearDeleteError()
            }
        }
    }

    private func withdrawLocally() {
        Task {
            let ok = await model.withdrawConsentLocally()
            if !ok {
                resetFailure = model.resetErrorMessage
                model.clearResetError()
            }
        }
    }

    // MARK: - Sections

    @ViewBuilder private var sections: some View {
        disclosureSection
        usageSection
        withdrawSection
    }

    private var disclosureSection: some View {
        Section {
            DisclosureRow(
                title: "Where your messages go",
                text: PrivacyDraftCopy.whereMessagesGo
            )
            .whiteFormRow(.first)
            DisclosureRow(title: PrivacyDraftCopy.howLongTitle, text: PrivacyDraftCopy.howLong)
                .whiteFormRow(.middle)
            DisclosureRow(title: PrivacyDraftCopy.anthropicTitle, text: PrivacyDraftCopy.anthropic)
                .whiteFormRow(.middle)
            DisclosureRow(
                title: "No accounts",
                text: PrivacyDraftCopy.noAccounts
            )
            .whiteFormRow(.middle)
            DisclosureRow(
                title: "You can delete everything",
                text: PrivacyDraftCopy.deleteEverything(studyAlso: studyAlso)
            )
            .whiteFormRow(.middle)
            if model.studyControls != nil {
                DisclosureRow(
                    title: "Saved study topics",
                    text: PrivacyDraftCopy.studyDisclosure
                )
                .whiteFormRow(.middle)
                if model.keepsTestDates {
                    DisclosureRow(title: PrivacyDraftCopy.reviewTitle, text: PrivacyDraftCopy.review)
                        .whiteFormRow(.middle)
                    if let reminders = model.reminderControls, reminders.isShown() {
                        Toggle(PrivacyDraftCopy.reviewToggle,
                               isOn: Binding(get: { reminders.isOn() }, set: { reminders.setOn($0) }))
                            .tint(BrandColor.accent)
                            .brandSwitch()
                            .accessibilityIdentifier("settings.reviewReminders")
                            .whiteFormRow(.middle)
                    }
                }
            }
            if model.keepsStudyDays {
                DisclosureRow(title: "Study days", text: PrivacyDraftCopy.studyDaysDisclosure)
                    .whiteFormRow(.middle)
            }
            if let privacy = URL(string: "https://trymercurius.com/privacy") {
                Link("Read the full privacy policy", destination: privacy)
                    .foregroundStyle(BrandColor.accentText)
                    .whiteFormRow(.last)
            }
        } header: {
            Text("How Mercurius uses your data")
                .nightSectionTitle()
        }
    }

    @ViewBuilder
    private var usageSection: some View {
        if let usage = model.usageControls {
            Section {
                Toggle(PrivacyDraftCopy.usageToggle, isOn: Binding(get: { usage.isOn() }, set: { usage.setOn($0) }))
                    .tint(BrandColor.accent)
                    .brandSwitch()
                    .accessibilityIdentifier("settings.usageCounts")
                    .whiteFormRow(.only)
            } header: {
                Text(PrivacyDraftCopy.usageTitle)
                    .nightSectionTitle()
            } footer: {
                Text(PrivacyDraftCopy.usage)
                    .nightSectionCaption()
            }
        }
    }

    /// Spec R2 Pass 3: this device keeps a study bank (iOS), so the delete
    /// copy names it. The Mac has none, and its copy is unchanged.
    private var studyAlso: Bool { model.studyControls != nil }

    private var withdrawSection: some View {
        Section {
            Button(role: .destructive) {
                showWithdrawConfirm = true
            } label: {
                HStack {
                    Text("Withdraw consent")
                        .foregroundStyle(BrandColor.errorText)
                    Spacer()
                    if model.isDeleteInProgress || model.isResetInProgress {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(model.isDeleteInProgress || model.isResetInProgress)
            .accessibilityIdentifier("settings.withdrawConsent")
            .whiteFormRow(.only)
        } footer: {
            Text("Deletes your data\(studyAlso ? " (saved study topics included)" : "") on this device and on our server, removes your anonymous ID, and shows the agreement again before you can chat.")
                .nightSectionCaption()
        }
    }
}

// MARK: - Small helpers

private struct DisclosureRow: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Text(title)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
            Text(text)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, BrandSpacing.xxs)
        .accessibilityElement(children: .combine)
    }
}
