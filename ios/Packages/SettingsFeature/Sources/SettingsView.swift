import SwiftUI
import UniformTypeIdentifiers
import DesignSystem
import NetworkingKit
#if canImport(UIKit)
import UIKit
#endif

/// Settings screen. Presented as a sheet from the chat header.
///
/// Sections (no Appearance: the app has one look, `BrandAppearance`):
/// - Session — full, copyable session id + "Delete my data & start over"
/// - Privacy — pushes `PrivacyChoicesView` (disclosure + withdraw consent)
/// - About — version, "How Mercurius teaches", feedback / policy / support links
public struct SettingsView: View {
    @State private var model: SettingsViewModel
    @State private var showDeleteConfirm = false
    @State private var showCopied = false
    @State private var showClearStudy = false
    @State private var undoFailed = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.brandLook) private var look
    // Alerts are driven by view-local copies of the model's error text so a
    // pushed `PrivacyChoicesView` can show its own alert without this
    // screen's alert competing for the same presentation.
    @State private var deleteFailure: String?
    @State private var resetFailure: String?

    private let dismissAction: () -> Void

    public init(
        model: SettingsViewModel,
        dismissAction: @escaping () -> Void
    ) {
        _model = State(initialValue: model)
        self.dismissAction = dismissAction
    }

    /// Whether the session ID's Copy button shows its icon alone.
    static func copyShowsIconOnly(at size: DynamicTypeSize) -> Bool {
        size.isAccessibilitySize
    }

    public var body: some View {
        NavigationStack {
            Form {
                // On white each row brings its own ground and edge
                // (`whiteFormRow`).
                if look == .white {
                    sections
                        .listRowSeparatorTint(BrandColor.border)
                } else {
                    // Night's lit surface for the rows: the system's neutral
                    // grey rows sat apart from the ink canvas. Night's
                    // hairline divides them.
                    sections
                        .listRowBackground(BrandColor.surface)
                        .listRowSeparatorTint(BrandColor.border)
                }
            }
            .whiteFormRowHeight()
            .scrollContentBackground(.hidden)
            .background(BrandColor.background)
            .navigationTitle("Settings")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: dismissAction)
                        .fontWeight(.semibold)
                        .foregroundStyle(BrandColor.accentText)
                        // Leaving mid-erasure would let a send start under the
                        // OLD id: the server re-creates rows the user was told
                        // were gone, and the message vanishes at the local reset.
                        .disabled(model.isDeleteInProgress || model.isResetInProgress)
                }
            }
#if os(iOS)
            .interactiveDismissDisabled(model.isDeleteInProgress || model.isResetInProgress)
#endif
            .task { model.loadSessionId() }
            .brandPrompts {
                $0.alert(
                    "Delete my data?",
                    isPresented: $showDeleteConfirm
                ) {
                    Button("Cancel", role: .cancel) { }
                    Button("Delete", role: .destructive, action: deleteData)
                } message: {
                    Text(PrivacyDraftCopy.deleteAlert(studyAlso: model.studyControls != nil, showsStreak: model.showsStreak))
                }
            }
            .modifier(DeleteFailureAlert(
                message: $deleteFailure,
                retry: deleteData,
                notice: { model.deviceOnlyResetNotice() },
                resetDeviceOnly: resetDeviceOnly
            ))
            .modifier(ResetFailureAlert(message: $resetFailure))
        }
        // The pushed pages' back button and the alerts' buttons: the asset
        // accent (#6366F1) as text is 4.2:1 on the ink canvas.
        .tint(BrandAppearance.tint)
    }

    // MARK: - Actions

    private func deleteData() {
        Task {
            let ok = await model.deleteServerDataAndStartOver()
            if !ok {
                deleteFailure = model.deleteErrorMessage
                model.clearDeleteError()
            }
        }
    }

    private func resetDeviceOnly() {
        Task {
            let ok = await model.resetSession()
            if !ok {
                resetFailure = model.resetErrorMessage
                model.clearResetError()
            }
        }
    }

    private func copySessionId() {
        guard model.canCopySessionId else { return }
#if canImport(UIKit)
        // The id is the only key to this student's server data: keep it off
        // Universal Clipboard, and out of the pasteboard after two minutes.
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: model.sessionId]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)]
        )
#elseif os(macOS)
        MacPasteboard.copy(model.sessionId, currentHostOnly: true, concealed: true, clearAfter: 120)
#endif
        showCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            showCopied = false
        }
    }

    // MARK: - Sections

    @ViewBuilder private var sections: some View {
        // Standby gamification toggle — only shown when the client
        // flag is on, so the default Settings screen is unchanged.
        if GamificationFlag.clientEnabled {
            nudgesSection
        }
        if model.coachAvailable {
            chatsSection
        }
        if let study = model.studyControls {
            studySection(study)
        }
        sessionSection
        privacySection
        aboutSection
    }

    private var nudgesSection: some View {
        Section {
            Toggle("Show progress nudges", isOn: $model.nudgesEnabled)
                .tint(BrandColor.accent)
                .brandSwitch()
                .whiteFormRow(.only)
        } header: {
            Text("Progress")
                .nightSectionTitle()
        } footer: {
            Text("Brief, factual credit when you make a good reasoning move — asking a sharper question, revising your view, catching your own mistake. Turn this off for a quieter experience; your progress still counts.")
                .nightSectionCaption()
        }
    }

    /// Spec R2: the explicit "New chats" preference.
    private var chatsSection: some View {
        Section {
            NewChatsRow(style: $model.tutoringDefault)
                .accessibilityIdentifier("settings.tutoringDefault")
                .whiteFormRow(.only)
        } header: {
            Text("Chats")
                .nightSectionTitle()
        } footer: {
            Text(Self.tutoringFooter)
                .nightSectionCaption()
        }
    }

    /// Spec R2 Pass 3: saving study topics, and clearing them (separate).
    private func studySection(_ study: SettingsViewModel.StudyControls) -> some View {
        let hasSaved = study.hasSaved()
        let canUndo = !hasSaved && study.canUndoClear()
        return Section {
            Toggle("Save topics for practice", isOn: Binding(get: { study.isOn() }, set: { study.setOn($0) }))
                .tint(BrandColor.accent)
                .brandSwitch()
                .accessibilityIdentifier("settings.saveTopics")
                .whiteFormRow(hasSaved || canUndo ? .first : .only)
            if hasSaved {
                Button("Clear saved topics", role: .destructive) { showClearStudy = true }
                    .foregroundStyle(BrandColor.errorText)
                    .accessibilityIdentifier("settings.clearTopics")
                    .whiteFormRow(.last)
            } else if canUndo {
                UndoRow("Saved topics cleared.") { undoFailed = !study.undoClear() }
                    .whiteFormRow(.last)
            }
        } header: {
            Text("Study")
                .nightSectionTitle()
        } footer: {
            Text(PrivacyDraftCopy.studyFooter)
                .nightSectionCaption()
        }
        .brandPrompts {
            $0.alert("Clear saved topics?", isPresented: $showClearStudy) {
                Button("Cancel", role: .cancel) {}
                Button("Clear", role: .destructive) { study.clear() }
            } message: {
                Text(Self.clearStudyMessage(studyDays: model.keepsStudyDays))
            }
        }
        .brandPrompts {
            $0.alert("That didn't save on this device, so your topics are still cleared. Try again.",
                   isPresented: $undoFailed) { Button("OK", role: .cancel) {} }
        }
    }

    /// `studyDays`: they and what was earned go too.
    static func clearStudyMessage(studyDays: Bool) -> String {
        "This deletes every saved topic, practice result\(studyDays ? ", study day" : "") and unfinished practice "
            + "on this device\(studyDays ? ", and what you earned" : ""). "
            + "Your chats aren't touched. You can undo this right after, but not once you practice, save a topic, "
            + "answer or correct Merc, delete a chat or leave the app."
    }

    static let tutoringFooter =
        "Answer first: the answer, then one quick question about it. "
        + "Guide me first: help working it out before the answer. "
        + "To switch one chat, tap its mode at the top of that chat."

    @ViewBuilder
    private var sessionSection: some View {
        Section {
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                HStack {
                    Text("Session ID")
                    Spacer()
                    Button(action: copySessionId) {
                        let icon = Image(systemName: showCopied ? "checkmark" : "doc.on.doc")
                        // At accessibility sizes the word wrapped mid-word
                        // beside "Session ID" ("C / opy"): the icon alone,
                        // which VoiceOver still reads as "Copy session ID".
                        if Self.copyShowsIconOnly(at: dynamicTypeSize) {
                            icon
                                .font(BrandFont.caption)
                                .frame(minWidth: 44, minHeight: 44)
                        } else {
                            // An HStack, not a Label: inside a Form row a Label takes the
                            // list's icon column, which pushed the glyph ~30 pt from the word.
                            HStack(spacing: BrandSpacing.xs) {
                                icon
                                Text(showCopied ? "Copied" : "Copy")
                            }
                            .font(BrandFont.caption)
                            .tapTarget()
                        }
                    }
                    .buttonStyle(.borderless)
                    // `accentText`: the fill indigo as text was 3.1:1 on the
                    // dark row.
                    .tint(BrandColor.accentText)
                    .disabled(!model.canCopySessionId)
                    .accessibilityLabel("Copy session ID")
                    .accessibilityHint("Copies the whole ID")
                }
                // The end of it only; Copy has the whole ID (`SessionIDMask`).
                Text(model.maskedSessionId)
                    .font(BrandFont.mono)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(model.spokenSessionId)
                    .accessibilityIdentifier("settings.sessionId")
            }
            .padding(.vertical, BrandSpacing.xxs)
#if os(iOS)
            // The divider below starts at "Session ID", across the row. The
            // list took its start from the Copy button's label: a stub.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
#endif
            .whiteFormRow(.first)

            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                HStack {
                    // The icon tells it from Mars's links, whose orange is
                    // near this red.
                    Image(systemName: "trash")
                        .foregroundStyle(BrandColor.errorText)
                        .accessibilityHidden(true)
                    Text("Delete my data & start over")
                        // The readable red: the system red on white is
                        // 3.57:1 (AUD-21). 6.5:1 light, 6.2:1 dark.
                        .foregroundStyle(BrandColor.errorText)
                    Spacer()
                    if model.isDeleteInProgress {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(model.isDeleteInProgress || model.isResetInProgress)
            .accessibilityIdentifier("settings.deleteData")
            .whiteFormRow(.last)
        } header: {
            Text("Session")
                .nightSectionTitle()
        } footer: {
            Text(PrivacyDraftCopy.deleteFooter(showsStreak: model.showsStreak))
                .nightSectionCaption()
        }
    }

    private var privacySection: some View {
        Section {
            NavigationLink {
                PrivacyChoicesView(model: model)
            } label: {
                Text("Privacy choices")
            }
            .accessibilityIdentifier("settings.privacyChoices")
            .whiteFormRow(.only)
        } header: {
            Text("Privacy")
                .nightSectionTitle()
        } footer: {
            Text("Where your messages go, and how to withdraw consent.")
                .nightSectionCaption()
        }
    }

    private var aboutSection: some View {
        Section {
            LabeledRow(title: "Version", value: "\(model.appVersion) (\(model.buildNumber))")
                .whiteFormRow(.first)

            NavigationLink {
                HowMercuriusTeachesView(answersFirst: model.coachAvailable)
            } label: {
                Text("How Mercurius teaches")
            }
            .accessibilityIdentifier("settings.howItTeaches")
            .whiteFormRow(.middle)

            NavigationLink {
                MercLimitsPage()
            } label: {
                Text(MercLimits.title)
            }
            .accessibilityIdentifier("settings.limits")
            .whiteFormRow(.middle)

            if let faq = URL(string: "https://trymercurius.com/support") {
                Link("Help & FAQ", destination: faq)
                    .foregroundStyle(BrandColor.accentText)
                    .whiteFormRow(.middle)
            }
            if let feedback = URL(string: "https://trymercurius.com/feedback") {
                Link("Send feedback", destination: feedback)
                    .foregroundStyle(BrandColor.accentText)
                    .accessibilityIdentifier("settings.sendFeedback")
                    .whiteFormRow(.middle)
            }
            if let support = URL(string: "mailto:support@trymercurius.com") {
                Link("Contact support", destination: support)
                    .foregroundStyle(BrandColor.accentText)
                    .whiteFormRow(.middle)
            }
            if let terms = URL(string: "https://trymercurius.com/terms") {
                Link("Terms of Use", destination: terms)
                    .foregroundStyle(BrandColor.accentText)
                    .whiteFormRow(.middle)
            }
            if let privacy = URL(string: "https://trymercurius.com/privacy") {
                Link("Privacy Policy", destination: privacy)
                    .foregroundStyle(BrandColor.accentText)
                    .whiteFormRow(.middle)
            }

            Text("Mercurius AI is an AI literacy tutor — built to help you think critically about AI, not think for you.")
                .font(.footnote)
                .foregroundStyle(BrandColor.textSecondary)
                .padding(.vertical, 4)
                .whiteFormRow(.last)
        } header: {
            Text("About")
                .nightSectionTitle()
        }
    }
}

// MARK: - Small helpers

extension View {
    /// On white a Form's rows are at least 52 tall, as the look's other
    /// controls are. At night and on the Mac they are the system's.
    @ViewBuilder func whiteFormRowHeight() -> some View {
        #if os(iOS)
        modifier(WhiteFormRowHeight())
        #else
        self
        #endif
    }

    /// A Form section's footer in the look's secondary ink on the
    /// iPhone, like the rest of its text: the system's neutral grey sat
    /// apart from the Night rows. The Mac's Settings window keeps the
    /// system's styling.
    @ViewBuilder
    func nightSectionCaption() -> some View {
        #if os(iOS)
        foregroundStyle(BrandColor.textSecondary)
        #else
        self
        #endif
    }

    /// The same for a header. On white it is the footers' size, in semibold:
    /// iOS 26's own is as large as the rows under it.
    @ViewBuilder
    func nightSectionTitle() -> some View {
        #if os(iOS)
        modifier(FormSectionTitle())
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct FormSectionTitle: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content.font(BrandFont.caption.weight(.semibold)).nightSectionCaption()
        } else {
            content.nightSectionCaption()
        }
    }
}

private struct WhiteFormRowHeight: ViewModifier {
    @Environment(\.brandLook) private var look
    @Environment(\.defaultMinListRowHeight) private var systems

    func body(content: Content) -> some View {
        content.environment(\.defaultMinListRowHeight, look == .white ? BrandSize.mainButton : systems)
    }
}
#endif

private struct LabeledRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(BrandColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value)")
    }
}

/// How new chats start: a menu of the two styles.
struct NewChatsRow: View {
    @Binding var style: TutoringStyle
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.brandLook) private var look

    var body: some View {
        #if os(iOS)
        // At the largest sizes the system's own row cuts the choice short.
        if look == .white, dynamicTypeSize.isAccessibilitySize {
            Menu { picker } label: {
                VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                    Text("New chats").foregroundStyle(BrandColor.text)
                    Text(TutoringPreferenceStore.title(for: style)).foregroundStyle(BrandColor.accentText)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("New chats")
            .accessibilityValue(TutoringPreferenceStore.title(for: style))
        } else {
            picker
        }
        #else
        picker
        #endif
    }

    private var picker: some View {
        Picker("New chats", selection: $style) {
            ForEach(TutoringStyle.allCases, id: \.self) { style in
                Text(TutoringPreferenceStore.title(for: style)).tag(style)
            }
        }
        .tint(BrandColor.accentText)
    }
}
