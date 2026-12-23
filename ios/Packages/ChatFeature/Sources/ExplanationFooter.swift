import SwiftUI
import DesignSystem
import NetworkingKit

/// The words under every explanation Merc writes (R2 fixes section 4 item 1):
/// a card's reason and help, and practice explanations and feedback. DRAFT
/// wording, kept here only.
///
/// "Checked" means the server's code worked the answer out itself and the
/// explanation agrees with it (`checked: true`). A missing field, an item
/// saved before and an older server all read as not checked.
public enum ExplanationLabel {
    public static let checked = "Checked"
    public static let unchecked = "AI-written, not checked"
    public static let report = "Report a problem"

    public static func text(checked: Bool) -> String { checked ? Self.checked : unchecked }
    static func symbol(checked: Bool) -> String { checked ? "checkmark.shield" : "sparkles" }
}

/// The one row under an explanation: whether it was checked, and "Report a
/// problem" beside it. `onReport` nil: nothing to report to here.
public struct ExplanationFooter: View {
    let checked: Bool
    let onReport: ((ReportReason) -> Void)?
    /// Whose seal stamps when the check passes. Nil: no motion here.
    let merc: MercMotion?

    public init(checked: Bool, onReport: ((ReportReason) -> Void)?, merc: MercMotion? = nil) {
        self.checked = checked
        self.onReport = onReport
        self.merc = merc
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: BrandSpacing.md) {
                label
                Spacer(minLength: 0)
                report
            }
            VStack(alignment: .leading, spacing: 0) {
                label
                report
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var label: some View {
        if checked, let merc {
            CheckedSeal(merc, label: ExplanationLabel.checked)
                .font(BrandFont.caption)
        } else {
            Label(ExplanationLabel.text(checked: checked), systemImage: ExplanationLabel.symbol(checked: checked))
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ExplanationLabel.text(checked: checked))
        }
    }

    @ViewBuilder
    private var report: some View {
        if let onReport { ReportProblemMenu(onReport: onReport) }
    }
}

/// "Report a problem", with its reasons.
public struct ReportProblemMenu: View {
    let hint: String
    let onReport: (ReportReason) -> Void

    public init(hint: String = "Tell us this looks wrong", onReport: @escaping (ReportReason) -> Void) {
        self.hint = hint
        self.onReport = onReport
    }

    public var body: some View {
        Menu {
            ForEach(ReportReason.allCases, id: \.self) { reason in
                Button(reason.title) { onReport(reason) }
            }
        } label: {
            Label(ExplanationLabel.report, systemImage: "flag")
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .tapTarget()
        }
        .accessibilityHint(hint)
    }
}
