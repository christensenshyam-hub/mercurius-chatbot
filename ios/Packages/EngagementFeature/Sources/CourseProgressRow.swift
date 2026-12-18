import SwiftUI
import DesignSystem

/// The Progress hub's course row: the course's name, "12 of 37 lessons", a
/// slim bar, and the next milestone (the next unit check, or the
/// certificate). Read by VoiceOver as one element ("Deep dive: 12 of 37
/// lessons done. Next: Unit 3 check, 2 lessons to go."). Wraps freely up to
/// the largest accessibility text sizes: nothing has a fixed height but the
/// bar, which scales with the text.
public struct CourseProgressRow: View {
    private let summary: CourseProgressSummary
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var barHeight: CGFloat = 8

    public init(summary: CourseProgressSummary) {
        self.summary = summary
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Text(summary.courseName)
                .font(BrandFont.roundedCaption)
                .foregroundStyle(BrandColor.textSecondary)
            Text(summary.countText)
                .font(BrandFont.roundedTitle3)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
            bar
            milestone
            if let note = summary.startNote {
                Text(note)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BrandSpacing.md)
        .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary.accessibilityLabel)
        .accessibilityIdentifier("progress.course")
    }

    private var isEarned: Bool { summary.milestone == .certificateEarned }

    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(BrandColor.textSecondary.opacity(0.2))
                if summary.done > 0 {
                    // Never thinner than it is tall, so one lesson shows.
                    Capsule()
                        .fill(isEarned ? BrandColor.success : BrandColor.accent)
                        .frame(width: max(barHeight, geo.size.width * summary.fraction))
                }
            }
        }
        .frame(height: barHeight)
        .accessibilityHidden(true)
    }

    private var milestone: some View {
        HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.sm) {
            // The icon gives way at accessibility sizes, so the words keep
            // the width.
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: isEarned ? "rosette" : "flag.checkered")
                    .font(BrandFont.roundedCaption)
                    .foregroundStyle(BrandColor.accentText)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.milestoneTitle)
                    .font(BrandFont.subheading)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(summary.milestoneDetail)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, BrandSpacing.xs)
    }
}
