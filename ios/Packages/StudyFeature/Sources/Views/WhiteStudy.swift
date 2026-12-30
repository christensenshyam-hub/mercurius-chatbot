import SwiftUI
import DesignSystem
import PersistenceKit

// What Study, Practice and Progress share on white (docs/white-ui/PLAN.md §3,
// Phase 6). The parts without an `#if` are plain sums, tested on the Mac.

/// Chips from left to right, onto a new line when one is full. None is wider
/// than the page: a long one wraps its words.
struct ChipFlow: Layout {
    var spacing: CGFloat = BrandSpacing.sm

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let places = Self.places(sizes(subviews, width: width), width: width, spacing: spacing)
        return CGSize(width: proposal.width ?? places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = Self.places(sizes(subviews, width: bounds.width), width: bounds.width, spacing: spacing)
        for (chip, place) in zip(subviews, places) {
            chip.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY),
                       proposal: ProposedViewSize(place.size))
        }
    }

    private func sizes(_ subviews: Subviews, width: CGFloat) -> [CGSize] {
        subviews.map { chip in
            let own = chip.sizeThatFits(.unspecified)
            return own.width <= width ? own : chip.sizeThatFits(ProposedViewSize(width: width, height: nil))
        }
    }

    static func places(_ sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> [CGRect] {
        var places: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for size in sizes {
            let chip = CGSize(width: min(size.width, width), height: size.height)
            if x > 0, x + chip.width > width { (x, y, line) = (0, y + line + spacing, 0) }
            places.append(CGRect(origin: CGPoint(x: x, y: y), size: chip))
            x += chip.width + spacing
            line = max(line, chip.height)
        }
        return places
    }
}

/// Study's opening on white, from one clock: the card, the topic, the
/// starters. Once, when the tab first shows. Pure sums, so a test can ask for
/// any moment.
enum StudyOpening {
    enum Part: Equatable {
        case card, choose, starters
        case chip(Int)
    }

    static let rise: CGFloat = 24
    static let duration = 0.35
    static let mercDelay = 0.10
    /// A control that can't be seen takes no tap, so none starts later.
    static let latest = 0.26
    /// Merc's spring has settled by then.
    static let end = 1.2

    static func delay(_ part: Part) -> Double {
        switch part {
        case .card: return 0
        case .choose: return 0.06
        case .starters: return 0.10
        case .chip(let index): return min(0.12 + 0.03 * Double(index), latest)
        }
    }

    /// 0 to 1, quick first.
    static func shown(_ part: Part, at t: TimeInterval) -> Double {
        let left = 1 - min(max((t - delay(part)) / duration, 0), 1)
        return 1 - left * left * left
    }

    static func mercScale(at t: TimeInterval) -> Double {
        pop(t - mercDelay, from: 0.6, response: 0.45, damping: 0.6)
    }

    /// `from` to 1 on a spring.
    static func pop(_ t: TimeInterval, from: Double, response: Double, damping: Double) -> Double {
        guard t > 0 else { return from }
        // At rest. The spring itself has no answer for a run that is over.
        guard t < 10 else { return 1 }
        return from + (1 - from) * Spring(response: response, dampingRatio: damping).value(target: 1.0, time: t)
    }
}

/// The days that are new on the Progress tab come up on its card one after
/// another. The rest are there already.
enum StudyDayPop {
    static let start = 0.5
    static let step = 0.12
    static let settles = 0.9

    /// The `index`th new day's disc: its size, or nil before its turn.
    static func scale(_ index: Int, at t: TimeInterval) -> Double? {
        let t = t - start - step * Double(index)
        return t < 0 ? nil : StudyOpening.pop(t, from: 0.6, response: 0.4, damping: 0.55)
    }

    static func end(count: Int) -> TimeInterval { start + step * Double(max(count - 1, 0)) + settles }
}

/// One run of a screen's motion: when it began, and whether it is over. Off
/// screen, or with nothing to show, it asks for no frames.
@MainActor @Observable
final class StudyRun {
    private(set) var began: Date?
    private(set) var isOver = false
    @ObservationIgnored private var ending: Task<Void, Never>?

    var isPlaying: Bool { began != nil && !isOver }

    /// Only the first call counts, until `reset`.
    func begin(for duration: TimeInterval) {
        guard began == nil, !isOver else { return }
        began = Date()
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    func finish() {
        ending?.cancel()
        isOver = true
    }

    func reset() {
        ending?.cancel()
        (began, isOver) = (nil, false)
    }

    /// Seconds in. The last picture once it is over.
    func time(at date: Date) -> TimeInterval {
        if isOver { return .greatestFiniteMagnitude }
        return began.map { max(date.timeIntervalSince($0), 0) } ?? 0
    }
}

extension View {
    /// This part of Study comes up in the opening. At night, on the Mac, with
    /// Reduce Motion or VoiceOver it is simply there.
    @ViewBuilder func studyOpening(_ part: StudyOpening.Part, _ run: StudyRun) -> some View {
        #if os(iOS)
        modifier(StudyOpeningPart(part: part, run: run))
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct StudyOpeningPart: ViewModifier {
    let part: StudyOpening.Part
    let run: StudyRun
    @Environment(\.brandLook) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    func body(content: Content) -> some View {
        if look == .white {
            TimelineView(.animation(paused: !run.isPlaying)) { frame in
                let shown = reduceMotion || voiceOver ? 1 : StudyOpening.shown(part, at: run.time(at: frame.date))
                content
                    .opacity(shown)
                    .offset(y: StudyOpening.rise * (1 - shown))
            }
        } else {
            content
        }
    }
}

/// The card at the top of Study: what to do next, with Merc on its right.
/// He is decoration. Where he would squeeze the words he stays away.
struct StudyReviewCard<Buttons: View>: View {
    let line: String
    /// The recap is the card's title; the note for a new student is not.
    let isTitle: Bool
    /// The whole page's.
    let pageWidth: CGFloat
    let run: StudyRun
    @ViewBuilder let buttons: Buttons

    /// Scrolled away he keeps still.
    @State private var isOnPage = true
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    static var mercHeight: CGFloat { 120 }
    static var padding: CGFloat { 20 }
    /// How far down his drawing his soles are.
    private static var soles: CGFloat { 177.0 / 180 }
    private static var floor: CGFloat { 4 }

    static func hasMerc(pageWidth: CGFloat, typeSize: DynamicTypeSize) -> Bool {
        pageWidth >= 360 && !typeSize.isAccessibilitySize
    }

    var body: some View {
        let hasMerc = Self.hasMerc(pageWidth: pageWidth, typeSize: typeSize)
        VStack(alignment: .leading, spacing: BrandSpacing.lg) {
            Text(line)
                .font(isTitle ? .title3.weight(.semibold) : BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                // 130 clear at the card's right edge.
                .padding(.trailing, hasMerc ? 130 - Self.padding : 0)
                .frame(maxWidth: .infinity, minHeight: hasMerc ? Self.mercHeight - BrandSpacing.lg : 0, alignment: .leading)
                .overlay(alignment: .bottomTrailing) { if hasMerc { merc } }
            VStack(spacing: BrandSpacing.sm + 2) { buttons }
        }
        .padding(Self.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .quietCard(radius: 26)
    }

    /// His soles just over the first button, so his shadow shows, and 12 from
    /// the card's side.
    private var merc: some View {
        let height = Self.mercHeight
        return TimelineView(.animation(paused: !run.isPlaying)) { frame in
            let scale = reduceMotion || voiceOver ? 1 : StudyOpening.mercScale(at: run.time(at: frame.date))
            MercMascot(.idle, size: height, emphasis: .softGlow, idleLife: isOnPage)
                // His breathing starts when he appears.
                .id(isOnPage)
                .scaleEffect(scale, anchor: .bottom)
        }
        .onGeometryChange(for: Bool.self) { place in
            guard let window = place.bounds(of: .scrollView) else { return true }
            return window.intersects(CGRect(origin: .zero, size: place.size))
        } action: { isOnPage = $0 }
        .offset(x: Self.padding - 12, y: BrandSpacing.lg + height * (1 - Self.soles) - Self.floor)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One starter topic on white: its name, and the course it is from.
struct StarterChip: View {
    let title: String
    let detail: String
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            ChipWords(title: title, detail: detail)
                .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil, alignment: .leading)
                .studyControl(radius: 20)
        }
        .buttonStyle(BrandPressStyle())
    }

    private struct ChipWords: View {
        let title: String
        let detail: String
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(isEnabled ? BrandColor.text : BrandColor.textSecondary)
                Text(detail)
                    .font(BrandFont.caption)
                    .foregroundStyle(isEnabled ? BrandColor.label : BrandColor.textSecondary)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, BrandSpacing.lg)
            .padding(.vertical, 9)
        }
    }
}

extension View {
    /// Something to tap on Study's white pages. Off, it is the quiet fill with
    /// no edge: a fade would take its words under 4.5:1.
    func studyControl(radius: CGFloat = BrandRadius.answer) -> some View {
        modifier(StudyControl(radius: radius))
    }
}

private struct StudyControl: ViewModifier {
    let radius: CGFloat
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if isEnabled {
                content.controlSurface(radius: radius)
            } else {
                content.background(BrandColor.surfaceElevated, in: shape)
            }
        }
        .contentShape(shape)
    }
}

/// A row to tap on white: a name, a quieter line under it, a chevron.
struct WhiteRowLabel: View {
    let title: String
    let detail: String?
    var helper: CastMember? = nil
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: helper == nil ? BrandSpacing.sm : BrandSpacing.md) {
            if let helper { CastBadge(helper, size: 44) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(BrandFont.body)
                    .foregroundStyle(isEnabled ? BrandColor.text : BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(BrandFont.caption)
                        .foregroundStyle(isEnabled ? BrandColor.label : BrandColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            WhiteChevron()
        }
        .padding(.vertical, BrandSpacing.md)
        .padding(.horizontal, BrandSpacing.lg)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .studyControl()
    }
}

struct WhiteChevron: View {
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isEnabled ? BrandColor.label : BrandColor.textSecondary)
            .accessibilityHidden(true)
    }
}

/// A small outlined button on a white card.
struct WhiteSmallButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(BrandFont.caption.weight(.semibold))
                .foregroundStyle(BrandColor.accentText)
                .padding(.horizontal, BrandSpacing.lg)
                .padding(.vertical, BrandSpacing.sm)
                .frame(minHeight: 44)
                .controlSurface(radius: 22, style: .circular)
                .contentShape(RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(BrandPressStyle())
    }
}

/// A line between rows on the page.
struct WhiteRule: View {
    var body: some View {
        BrandColor.border.frame(height: 1).accessibilityHidden(true)
    }
}

/// How far a session is on white: one bar a question, filled up to the one
/// shown. It counts questions, so right and wrong look alike and VoiceOver has
/// the line over it instead.
struct SessionSegments: View {
    let index: Int
    let total: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { question in
                Capsule()
                    .fill(BrandColor.accentSoft)
                    .overlay(Capsule().strokeBorder(BrandColor.border, lineWidth: 1))
                    .overlay(Capsule().fill(BrandColor.accent).opacity(question <= index ? 1 : 0))
                    .frame(height: 7)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: index)
        .accessibilityHidden(true)
    }
}
#endif

/// Fewer than two say nothing, and more than ten are too thin to count.
enum SessionSteps {
    static func shows(total: Int) -> Bool { (2...10).contains(total) }
}
