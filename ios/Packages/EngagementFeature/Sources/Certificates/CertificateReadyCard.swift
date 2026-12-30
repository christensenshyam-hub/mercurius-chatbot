import SwiftUI
import DesignSystem

/// "Get your certificate": shown on the result of the check (or lesson)
/// that just completed a course — the moment the eighth unit is mastered.
/// The button opens the name sheet.
public struct CertificateReadyCard: View {
    private let kind: CertificateKind
    private let name: String
    private let date: Date?
    private let compact: Bool
    private let onOpen: () -> Void
    /// "Take the Deep dive", under the certificate button. Only on the
    /// Basics card, and only when the host can lead there.
    private let onDeepDive: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// `compact` (iPhone): a small preview beside the words, as the Mac's
    /// card always has it, for the lesson-complete sheet, which also holds
    /// the headline, "Try this today" and the way on.
    ///
    /// `onDeepDive`: the Basics card's way on into the Deep dive, so
    /// finishing the Basics isn't a dead end (retention audit finding 11).
    /// Ignored on the Deep dive's own card.
    public init(kind: CertificateKind, name: String, date: Date? = nil, compact: Bool = false,
                onOpen: @escaping () -> Void, onDeepDive: (() -> Void)? = nil) {
        self.kind = kind
        self.name = name
        self.date = date
        self.compact = compact
        self.onOpen = onOpen
        self.onDeepDive = Self.deepDiveAction(for: kind, onDeepDive)
    }

    /// The "Take the Deep dive" action a card of `kind` keeps: the Basics
    /// card's only.
    nonisolated static func deepDiveAction(for kind: CertificateKind, _ action: (() -> Void)?) -> (() -> Void)? {
        kind == .basics ? action : nil
    }

    public var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 14) {
            NightEyebrow(CertificateReadyCopy.eyebrow, systemImage: "rosette")
            HStack(alignment: .center, spacing: 18) {
                CertificatePreview(kind: kind, name: name, date: nil, shadow: false)
                    .frame(width: 168)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(CertificateReadyCopy.headline(kind))
                        .nightFont(.title2)
                        .foregroundStyle(Night.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(CertificateReadyCopy.detail(kind))
                        .nightFont(.callout)
                        .foregroundStyle(Night.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                    NightSecondaryButton(CertificateReadyCopy.button, systemImage: "rosette", action: onOpen)
                        .help("Add your name, then print or save your certificate")
                        .padding(.top, 4)
                    if let onDeepDive {
                        NightTextButton(CertificateReadyCopy.deepDiveButton, action: onDeepDive)
                            .help(CertificateReadyCopy.deepDiveHint)
                            .accessibilityIdentifier("certificate.deepDive")
                    }
                }
            }
        }
        .padding(Night.Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nightLit(radius: Night.Radius.card)
        .accessibilityElement(children: .contain)
        #else
        VStack(spacing: BrandSpacing.md) {
            if compact {
                // Beside the words, or above them at the largest text sizes.
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: BrandSpacing.md))
                    : AnyLayout(HStackLayout(alignment: .center, spacing: BrandSpacing.md))
                layout {
                    preview.frame(width: 112)
                    words(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                preview.frame(maxWidth: 280)
                words(.center)
            }
            BrandButton(CertificateReadyCopy.button, style: .secondary, action: onOpen)
                .accessibilityHint("Add your name, then print or save your certificate")
            if let onDeepDive {
                BrandButton(CertificateReadyCopy.deepDiveButton, style: .ghost, action: onDeepDive)
                    .accessibilityHint(CertificateReadyCopy.deepDiveHint)
                    .accessibilityIdentifier("certificate.deepDive")
            }
        }
        .padding(BrandSpacing.lg)
        .frame(maxWidth: .infinity)
        .modifier(ReadySurface())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("certificate.ready")
        #endif
    }

    #if !os(macOS)
    private var preview: some View {
        CertificatePreview(kind: kind, name: name, date: date)
            .accessibilityHidden(true)
    }

    private func words(_ alignment: HorizontalAlignment) -> some View {
        let textAlignment: TextAlignment = alignment == .leading ? .leading : .center
        return VStack(alignment: alignment, spacing: BrandSpacing.xs) {
            Text(CertificateReadyCopy.headline(kind))
                .font(BrandFont.subheading)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(textAlignment)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(CertificateReadyCopy.detail(kind))
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.textSecondary)
                .multilineTextAlignment(textAlignment)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    #endif
}

#if !os(macOS)
private struct ReadySurface: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content.quietCard()
        } else {
            content
                .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                    .strokeBorder(BrandColor.accentEdge(0.35, isControl: false), lineWidth: 1))
        }
    }
}
#endif

public enum CertificateReadyCopy {
    public static let eyebrow = "Course complete"
    public static let button = "Get Your Certificate"
    /// The Basics card's way on: the words "Your path" uses for the course.
    public static let deepDiveButton = "Take the Deep dive"
    public static let deepDiveHint = "Opens the Deep dive, the next course"

    public static func headline(_ kind: CertificateKind) -> String {
        switch kind {
        case .deepDive: return "You finished the AI Literacy Course"
        case .basics: return "You finished AI Basics"
        }
    }

    public static func detail(_ kind: CertificateKind) -> String {
        switch kind {
        case .deepDive: return "All eight unit checks passed. Your certificate is ready to print."
        case .basics: return "Every lesson done. Your certificate is ready to print."
        }
    }
}
