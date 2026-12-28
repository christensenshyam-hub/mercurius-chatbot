import SwiftUI
import DesignSystem

/// Alert shown when "Delete my data" / "Withdraw consent" couldn't complete.
/// Offers a retry (the server endpoint is idempotent, so retrying is safe)
/// and the local-only fallback. Shared by `SettingsView` and
/// `PrivacyChoicesView`; each owns its own `message` state so only the
/// visible screen presents.
///
/// The fallback doesn't reset straight away (AUD-54): resetting drops the ID
/// that is the only key to the student's server data. It first opens
/// `DeviceOnlyResetSheet`, which says so and shows the end of that
/// ID with a Copy button.
struct DeleteFailureAlert: ViewModifier {
    @Binding var message: String?
    let retry: () -> Void
    /// Reads the ID the data sits under, for the confirmation sheet.
    let notice: () -> DeviceOnlyResetNotice
    let resetDeviceOnly: () -> Void

    @State private var confirming: DeviceOnlyResetNotice?

    func body(content: Content) -> some View {
        content
            .brandPrompts {
                $0.alert(
                    "Couldn't delete your data",
                    isPresented: Binding(
                        get: { message != nil },
                        set: { if !$0 { message = nil } }
                    )
                ) {
                    Button("Try again", action: retry)
                    Button("Reset this device only…") { confirming = notice() }
                    Button("Cancel", role: .cancel) { }
                } message: {
                    Text(message ?? "")
                }
            }
            .sheet(item: $confirming) { notice in
                DeviceOnlyResetSheet(
                    notice: notice,
                    onReset: {
                        confirming = nil
                        resetDeviceOnly()
                    },
                    onCancel: { confirming = nil }
                )
                .largerText()
            }
    }
}

/// The last step before a device-only reset: what it leaves behind, the end
/// of the ID to quote to privacy@, a Copy button for the whole of it, then the
/// reset itself.
struct DeviceOnlyResetSheet: View {
    let notice: DeviceOnlyResetNotice
    let onReset: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BrandSpacing.lg) {
                    Text(notice.message)
                        .font(BrandFont.body)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)

                    if let id = notice.sessionId {
                        SessionIDCopyCard(id: id, identifierPrefix: "settings.deviceReset")
                    }

                    Button(role: .destructive, action: onReset) {
                        Text("Reset this device only")
                            .font(BrandFont.bodyEmphasized)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    // Bordered, so the label is red text (`errorText`, AA in
                    // both themes) rather than white on a light red fill.
                    .buttonStyle(.bordered)
                    .tint(BrandColor.errorText)
                    .accessibilityIdentifier("settings.deviceReset.confirm")
                }
                .padding(BrandSpacing.xl)
            }
            .background(BrandColor.background)
            .navigationTitle(notice.title)
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                        .foregroundStyle(BrandColor.accentText)
                }
            }
        }
    }
}

/// Alert for the local-only reset failing (Keychain error). Nothing to
/// retry against a server here, so a single dismiss button.
struct ResetFailureAlert: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.brandPrompts {
            $0.alert(
                "Couldn't reset",
                isPresented: Binding(
                    get: { message != nil },
                    set: { if !$0 { message = nil } }
                )
            ) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(message ?? "")
            }
        }
    }
}
