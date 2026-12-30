import SwiftUI
import DesignSystem

/// Shared geometry for the winding learning path. Node diameters are FIXED in
/// points (the node is a graphic), so they don't balloon at accessibility text
/// sizes — only the side labels scale and wrap. The sway offsets are relative
/// (points from center), never absolute coordinates, so the column reflows
/// cleanly as it grows vertically.
enum LearningPathMetrics {
    static let nodeDiameter: CGFloat = 76
    static let nodeRadius: CGFloat = 38
    static let nodeCellHeight: CGFloat = 92
    static let connectorHeight: CGFloat = 30
    static let labelGap: CGFloat = 16
    static let labelWidth: CGFloat = 148

    /// How far the START callout sits above the node center. Kept small so the
    /// bubble HUGS its node (pointer touching the disc) and stays within the
    /// connector gap — it must not reach up into the previous node or the unit
    /// banner. First-lesson clearance below a banner is handled in LearningPathView.
    static let calloutLift: CGFloat = 26

    /// The serpentine — a gentle S the nodes follow as you scroll.
    static let swayOffsets: [CGFloat] = [-30, 30, 58, 30, -30, -58]

    static func offset(for nodeIndex: Int) -> CGFloat {
        let n = swayOffsets.count
        return swayOffsets[((nodeIndex % n) + n) % n]
    }

    /// The node in the straight list (accessibility sizes).
    static let listNodeDiameter: CGFloat = 52
}

/// The white path's geometry, in points from the page's centre: one stop a
/// row, its disc in the row's middle.
enum WhitePathMetrics {
    static let rowHeight: CGFloat = 134
    static let discDiameter: CGFloat = 68
    /// The lip is the same circle, this much lower, behind the disc.
    static let lip: CGFloat = 5
    static let listDiscDiameter: CGFloat = 52
    static let listLip: CGFloat = 4
    /// How much wider than its disc the ring round the next stop is.
    static let ringMargin: CGFloat = 7
    static let lineWidth: CGFloat = 9
    static let labelGap: CGFloat = 14
    /// The page's column: all of it on a phone.
    static let columnWidth: CGFloat = 640
    /// Over a unit's first stop when it is the next one: room for the pill.
    static let pillRoom: CGFloat = 16

    static let mercVisible: CGFloat = 95
    static let mercOffset: CGFloat = 133
    /// His soles, below the disc's centre.
    static let mercSoles: CGFloat = 30

    static func offset(for nodeIndex: Int) -> CGFloat { nodeIndex.isMultiple(of: 2) ? -45 : 45 }

    /// As wide as leaves 20 points at the page's side.
    static func labelWidth(page: CGFloat) -> CGFloat {
        min(220, min(page, columnWidth) / 2 - 23)
    }
}

/// How the path is drawn. The winding path gives each title a fixed 148 pt
/// beside a fixed-height node, which at accessibility text sizes cut titles
/// to one word ("Few-shot…", "Comple…"), and at xxxLarge still cut them on
/// every phone ("What happens when you type a p…"). From xxxLarge up the
/// path is a straight list whose titles wrap freely (AUD-47).
enum LearningPathLayout: Equatable {
    case winding
    case list

    /// The smallest size drawn as the list.
    static let listFrom: DynamicTypeSize = .xxxLarge

    static func forSize(_ size: DynamicTypeSize) -> LearningPathLayout {
        size >= listFrom ? .list : .winding
    }
}

/// Where the path opens. Centring the frontier node used to cut a unit's
/// banner in half under the pinned streak bar at large text (on the first
/// lesson of a unit the banner sits right above the node), leaving
/// "UNIT 01" and the start of the unit's name hidden.
enum PathOpeningScroll: Equatable {
    /// At the top: the whole path is done (Merc celebrates in its header).
    case top
    /// The frontier opens its unit: that unit's banner at the top, the node
    /// right below it. Also for the path's very first stop: at AX5 the top
    /// of the path is "Your learning path" and the progress line alone, with
    /// the banner and the node below the fold.
    case unitBanner(id: String)
    /// The frontier node in the middle of the screen.
    case centered(id: String)

    /// - Parameters:
    ///   - frontierID: the row of the learner's next stop, if any.
    ///   - rows: every row of the path, in order; `isBanner` marks a unit banner.
    static func target(frontierID: String?, rows: [(id: String, isBanner: Bool)]) -> PathOpeningScroll {
        guard let frontierID, let index = rows.firstIndex(where: { $0.id == frontierID }) else { return .top }
        guard index > 0, rows[index - 1].isBanner else { return .centered(id: frontierID) }
        return .unitBanner(id: rows[index - 1].id)
    }

    /// The white winding path's: with its unit's title in view wherever the
    /// unit fits down to the next stop, and from the very top where that fits
    /// too. Centring the third stop took the title off the page.
    ///
    /// - Parameters:
    ///   - visible: how much of the path the page shows, between its bars.
    ///   - pageHeader: the height of what is over the first unit.
    ///   - unitHeader: a unit header's height.
    static func onWhite(frontierID: String?, rows: [(id: String, isBanner: Bool)], visible: CGFloat,
                        pageHeader: CGFloat, unitHeader: CGFloat) -> PathOpeningScroll {
        guard let frontierID, let index = rows.firstIndex(where: { $0.id == frontierID }) else { return .top }
        guard let banner = rows[..<index].lastIndex(where: { $0.isBanner }) else { return .centered(id: frontierID) }
        let unit = unitHeader + WhitePathMetrics.pillRoom + CGFloat(index - banner) * WhitePathMetrics.rowHeight
        if banner == 0, pageHeader + unit <= visible { return .top }
        // A unit's first stop goes under its title however little there is.
        guard unit <= visible || index == banner + 1 else { return .centered(id: frontierID) }
        return .unitBanner(id: rows[banner].id)
    }
}

/// What a stop says and shows for its status: shared by the winding node and
/// the list row so the two can't drift.
struct PathStopPresentation: Equatable {
    let systemImage: String
    /// nil for an available lesson, which shows no status line.
    let statusText: String?
    let tone: Tone

    enum Tone: Equatable {
        case done, active, muted
    }

    /// The status line's colour: the text tokens, so "Completed" and
    /// "Start now" read at 4.5:1 or better (AUD-21).
    var statusColor: Color {
        switch tone {
        case .done:   return BrandColor.successText
        case .active: return BrandColor.accentText
        case .muted:  return BrandColor.textSecondary
        }
    }

    /// On white a finished stop's violet and its check say it, so green is
    /// left for right answers.
    var whiteStatusColor: Color {
        tone == .active ? BrandColor.accentText : BrandColor.label
    }

    static func lesson(_ status: PathNodeStatus) -> PathStopPresentation {
        switch status {
        case .completed:  return .init(systemImage: "checkmark", statusText: "Completed", tone: .done)
        case .current:    return .init(systemImage: "star.fill", statusText: "Start now", tone: .active)
        case .inProgress: return .init(systemImage: "arrow.triangle.2.circlepath", statusText: "In progress", tone: .active)
        case .available:  return .init(systemImage: "book.fill", statusText: nil, tone: .muted)
        case .locked:     return .init(systemImage: "lock.fill", statusText: "Locked", tone: .muted)
        }
    }

    static func unitTest(_ status: PathNodeStatus) -> PathStopPresentation {
        switch status {
        case .completed: return .init(systemImage: "checkmark.seal.fill", statusText: "Mastered", tone: .done)
        case .current:   return .init(systemImage: "crown.fill", statusText: "Take the test", tone: .active)
        case .locked:    return .init(systemImage: "lock.fill", statusText: "Finish the unit first", tone: .muted)
        default:         return .init(systemImage: "crown.fill", statusText: "Ready", tone: .active)
        }
    }

    /// What a tap on a locked lesson says, and VoiceOver's hint for it
    /// (retention audit finding 22: a locked lesson used to ignore taps
    /// without saying why). A lesson opens once the one before it in its unit
    /// is done; `previous` is that lesson.
    static func lockedLessonHint(previous: Lesson?) -> String {
        guard let previous else { return "Finish the lesson before this one first." }
        return "Finish Lesson \(previous.number) first."
    }

    /// What a tap on a locked unit test says: the one lesson still to do,
    /// or every lesson in the unit.
    static func lockedUnitTestHint(unitNumber: String, remaining: [Lesson]) -> String {
        if remaining.count == 1, let last = remaining.first {
            return "Finish Lesson \(last.number) first."
        }
        return "Finish every lesson in Unit \(Int(unitNumber).map(String.init) ?? unitNumber) first."
    }

    /// VoiceOver's reading of a lesson stop.
    static func lessonLabel(number: Int, title: String, status: PathNodeStatus) -> String {
        "Lesson \(number): \(title). \(lesson(status).statusText ?? "Available")."
    }

    /// VoiceOver's reading of a unit-test stop.
    static func unitTestLabel(unitNumber: String, status: PathNodeStatus) -> String {
        "Unit \(unitNumber) cumulative test. \(unitTest(status).statusText ?? "Available")."
    }
}

/// The visual state of a single node, derived from `CurriculumProgressStore`.
/// The frontier beat (callout, pulse, path-side Merc) is keyed to frontier
/// IDENTITY separately (`isFrontier`), because the frontier is usually the
/// in-progress lesson — status carries the progress semantics only.
enum PathNodeStatus: Equatable {
    case locked       // a prior lesson isn't finished yet
    case available    // unlocked, not yet the frontier
    case current      // the frontier, not yet started — "Start now"
    case inProgress   // started, resumable
    case completed    // finished (lesson) or mastered (unit test)
}

enum NodeLabelSide { case leading, trailing }

/// What the white path tells a stop about its place there.
struct WhiteStopPlace {
    var labelWidth = WhitePathMetrics.labelWidth(page: 390)
    /// Its part in the path's motion; nil at rest.
    var run: PathStopRun?
    /// The disc, in global points, as it moves.
    var onFrame: ((CGRect) -> Void)?
}

// MARK: - Node circle

/// The circular node graphic — a gradient disc (or a muted disc when locked),
/// a progress ring, a glyph, and — for the current node — a pulsing halo.
struct PathNodeCircle: View {
    let status: PathNodeStatus
    let systemImage: String
    /// The learner's frontier node keeps its pulsing halo even when its status
    /// is `.inProgress` (the common mid-lesson case). Defaults off so non-path
    /// callers (unit-test nodes) are unchanged.
    var isFrontier: Bool = false
    /// The disc's size: the path's 76 pt, or smaller in the list.
    var diameter: CGFloat = LearningPathMetrics.nodeDiameter

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    /// The pulsing halo marks the frontier beat, not a progress state.
    private var showsPulse: Bool { status == .current || isFrontier }

    var body: some View {
        ZStack {
            if showsPulse {
                Circle()
                    .stroke(BrandColor.accent.opacity(0.35), lineWidth: 4)
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(pulse ? 1.24 : 1.0)
                    .opacity(pulse ? 0 : 0.9)
            }

            Circle()
                .trim(from: 0, to: ringTrim)
                .stroke(BrandGradient.mercHorizontal, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: diameter + 10, height: diameter + 10)

            Circle()
                .fill(bodyStyle)
                .frame(width: diameter, height: diameter)
                .overlay(
                    Circle().strokeBorder(borderStyle, lineWidth: 1.5)
                )
                .brandShadow(status == .locked ? .card : .node)

            Image(systemName: systemImage)
                .font(.system(size: diameter * 0.37, weight: .bold))
                .foregroundStyle(iconColor)
        }
        .onAppear {
            guard showsPulse, !reduceMotion else { return }
            withAnimation(Motion.ambientPulse) { pulse = true }
        }
        // LazyVStack preserves @State across scroll-out, but the repeatForever
        // animation dies with the view — reset so reappearing re-arms it
        // instead of freezing at the peak frame.
        .onDisappear { pulse = false }
    }

    private var ringTrim: CGFloat {
        switch status {
        case .completed:  return 1
        case .inProgress: return 0.5
        default:          return 0
        }
    }

    private var bodyStyle: AnyShapeStyle {
        status == .locked ? AnyShapeStyle(BrandColor.surfaceElevated) : AnyShapeStyle(BrandGradient.merc)
    }

    /// Locked discs use the adaptive border token so their edge stays visible in
    /// dark mode (where the muted fill is only ~1.2:1 against the page); active
    /// discs keep a soft white inner highlight on the gradient.
    private var borderStyle: AnyShapeStyle {
        status == .locked ? AnyShapeStyle(BrandColor.border) : AnyShapeStyle(BrandColor.onAccent.opacity(0.25))
    }

    private var iconColor: Color {
        status == .locked ? BrandColor.textSecondary : BrandColor.onAccent
    }
}

#if os(iOS)
// MARK: - White disc

/// A stop's disc on white, with a lip under it. What the state is, the icon
/// and the words beside it say; the ring only marks where the student is.
struct WhiteNodeDisc: View {
    let status: PathNodeStatus
    let systemImage: String
    var diameter = WhitePathMetrics.discDiameter
    var lip = WhitePathMetrics.lip
    /// The next stop's ring breathes, once the path's run is over.
    var breathes = false
    /// The next stop's, before that.
    var waitsToBreathe = false

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var isWide = false

    private var isBreathing: Bool { breathes && !reduceMotion && scenePhase == .active }

    var body: some View {
        ZStack {
            Circle().fill(colors.lip).offset(y: lip)
            Circle().fill(colors.disc)
            if let edge { Circle().strokeBorder(edge, lineWidth: 1.5) }
            Image(systemName: systemImage)
                .font(.system(size: diameter * 0.38, weight: .semibold))
                .foregroundStyle(colors.icon)
        }
        .frame(width: diameter, height: diameter)
        .background {
            ring
                .frame(width: diameter + 2 * WhitePathMetrics.ringMargin, height: diameter + 2 * WhitePathMetrics.ringMargin)
                .scaleEffect(ringScale)
        }
        .onChange(of: isBreathing, initial: true) { _, isBreathing in breathe(isBreathing) }
        // The loop dies with the view; a row that comes back starts it again.
        .onDisappear { breathe(false) }
    }

    /// 0.95 to 1.05. It waits at the small end, so the loop starts without a
    /// jump.
    private var ringScale: CGFloat {
        guard !reduceMotion, waitsToBreathe else { return 1 }
        return isWide ? 1.05 : 0.95
    }

    private func breathe(_ on: Bool) {
        if on {
            withAnimation(Motion.ambientBreath) { isWide = true }
        } else {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { isWide = false }
        }
    }

    @ViewBuilder private var ring: some View {
        switch status {
        case .current:
            Circle().strokeBorder(BrandColor.pathDone, lineWidth: 3)
        case .inProgress:
            ZStack {
                Circle().inset(by: 2).stroke(BrandColor.accentSoft, lineWidth: 4)
                Circle().inset(by: 2).trim(from: 0, to: 0.5)
                    .stroke(BrandColor.accentText, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        case .completed, .available, .locked:
            EmptyView()
        }
    }

    private var colors: (disc: Color, lip: Color, icon: Color) {
        switch status {
        case .completed: return (BrandColor.pathDone, BrandColor.pathDoneLip, BrandColor.accentDark)
        case .current, .inProgress: return (BrandColor.accent, BrandColor.accentDark, BrandColor.onAccent)
        case .available: return (BrandColor.surface, BrandColor.border, BrandColor.accentText)
        case .locked: return (BrandColor.surfaceElevated, BrandColor.border, BrandColor.textSecondary)
        }
    }

    /// A white disc needs one to be seen; a pale one gets it under Increase
    /// Contrast.
    private var edge: Color? {
        switch status {
        case .available: return BrandColor.controlEdge
        case .completed, .locked: return contrast == .increased ? BrandColor.controlEdge : nil
        case .current, .inProgress: return nil
        }
    }
}

#endif

/// What VoiceOver draws its box round on the white winding path: the disc and
/// its words. The row they are in is as wide as the page, and swayed with the
/// disc it ran off the side.
private struct WhiteStopOutline: ViewModifier {
    let layout: LearningPathLayout
    let side: NodeLabelSide
    let labelWidth: CGFloat

    @Environment(\.brandLook) private var look

    @ViewBuilder func body(content: Content) -> some View {
        #if os(iOS)
        if look == .white, layout == .winding {
            content
                .contentShape(.accessibility, Outline(side: side, labelWidth: labelWidth))
                .accessibilityActivationPoint(.center)
        } else {
            content
        }
        #else
        content
        #endif
    }

    private struct Outline: Shape {
        let side: NodeLabelSide
        let labelWidth: CGFloat

        func path(in rect: CGRect) -> Path {
            let disc = WhitePathMetrics.discDiameter / 2, height: CGFloat = 90
            let width = disc * 2 + WhitePathMetrics.labelGap + labelWidth
            let left = side == .trailing ? rect.midX - disc : rect.midX + disc - width
            return Path(CGRect(x: left, y: rect.midY - height / 2, width: width, height: height))
        }
    }
}

#if os(iOS)
/// A stop of the white path. Winding: the disc in the middle of a row of its
/// own, the words beside it and START over it. In the list: the disc, and the
/// words wrapping freely.
private struct WhitePathStop: View {
    let title: String
    let presentation: PathStopPresentation
    let status: PathNodeStatus
    let labelSide: NodeLabelSide
    let isFrontier: Bool
    let layout: LearningPathLayout
    let place: WhiteStopPlace

    var body: some View {
        switch layout {
        case .winding: winding
        case .list: listRow
        }
    }

    private var listRow: some View {
        // Top-aligned, as the night look's list is, for a title of many lines.
        HStack(alignment: .top, spacing: BrandSpacing.lg) {
            WhiteNodeDisc(status: status, systemImage: presentation.systemImage,
                          diameter: WhitePathMetrics.listDiscDiameter, lip: WhitePathMetrics.listLip)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place.onFrame?($0) }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .brandType(.button)
                    .foregroundStyle(status == .locked ? BrandColor.textSecondary : BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let statusText = presentation.statusText {
                    Text(statusText)
                        .font(BrandFont.caption)
                        .foregroundStyle(presentation.whiteStatusColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, BrandSpacing.xl)
        .padding(.vertical, BrandSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var winding: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: WhitePathMetrics.rowHeight)
            .overlay {
                // Its old disc, until the line gets there.
                if let before = place.run?.before {
                    WhiteNodeDisc(status: before, systemImage: PathStopPresentation.lesson(before).systemImage)
                }
            }
            .overlay {
                WhiteNodeDisc(status: status, systemImage: presentation.systemImage,
                              breathes: isFrontier && place.run == nil, waitsToBreathe: isFrontier)
                    .pathRun(place.run, .disc)
                    .contentShape(Circle())
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place.onFrame?($0) }
            }
            .overlay {
                label
                    // From 30 over the disc's centre down. Taller than 90 it
                    // is centred there, or it would meet the next stop's.
                    .alignmentGuide(VerticalAlignment.center) { $0.height > 90 ? $0.height / 2 : 30 }
                    .offset(x: labelOffset)
            }
            .overlay {
                if isFrontier {
                    StartCallout(title: status == .inProgress ? "RESUME" : "START", bobs: place.run == nil)
                        .pathRun(place.run, .pill)
                        // Its foot 10 over the disc, however tall it is.
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, WhitePathMetrics.rowHeight / 2 + WhitePathMetrics.discDiameter / 2 + 10)
                }
            }
    }

    private var label: some View {
        let isLeading = labelSide == .trailing
        return VStack(alignment: isLeading ? .leading : .trailing, spacing: 3) {
            Text(title)
                .font(.system(.subheadline, weight: isFrontier ? .semibold : .medium))
                .foregroundStyle(status == .locked ? BrandColor.textSecondary : BrandColor.text)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .truncationMode(.tail)
            if let statusText = presentation.statusText {
                Text(statusText)
                    .font(BrandFont.caption)
                    .foregroundStyle(presentation.whiteStatusColor)
            }
        }
        .multilineTextAlignment(isLeading ? .leading : .trailing)
        .pathRun(place.run, .label)
        // Outside the fade: what can't be seen yet can be tapped.
        .contentShape(Rectangle())
        .frame(width: place.labelWidth, alignment: isLeading ? .leading : .trailing)
    }

    private var labelOffset: CGFloat {
        let far = WhitePathMetrics.discDiameter / 2 + WhitePathMetrics.labelGap + place.labelWidth / 2
        return labelSide == .trailing ? far : -far
    }
}
#endif

// MARK: - Lesson node

/// A lesson stop on the path: the circular node, a side label, and (when it's
/// the frontier) a START callout. Purely visual — the host wraps it in a Button.
struct LessonNode: View {
    let lesson: Lesson
    let status: PathNodeStatus
    let labelSide: NodeLabelSide
    /// The frontier node carries the callout + pulse regardless of whether it
    /// is untouched (.current, "START") or midway (.inProgress, "RESUME").
    var isFrontier: Bool = false
    var layout: LearningPathLayout = .winding
    var place = WhiteStopPlace()

    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    private var presentation: PathStopPresentation { .lesson(status) }

    var body: some View {
        Group {
            #if os(iOS)
            if look == .white {
                WhitePathStop(title: lesson.title, presentation: presentation, status: status, labelSide: labelSide,
                              isFrontier: isFrontier, layout: layout, place: place)
            } else {
                classicStop
            }
            #else
            classicStop
            #endif
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PathStopPresentation.lessonLabel(number: lesson.number, title: lesson.title, status: status))
        .accessibilityAddTraits(status == .locked ? [] : .isButton)
        .modifier(WhiteStopOutline(layout: layout, side: labelSide, labelWidth: place.labelWidth))
    }

    private var classicStop: some View {
        Group {
            switch layout {
            case .winding:
                ZStack {
                    PathNodeCircle(status: status, systemImage: presentation.systemImage, isFrontier: isFrontier)
                        .overlay(alignment: .top) {
                            if isFrontier {
                                StartCallout(title: status == .inProgress ? "RESUME" : "START")
                                    .offset(y: -LearningPathMetrics.calloutLift)
                            }
                        }

                    NodeLabel(title: lesson.title, statusText: presentation.statusText,
                              statusColor: presentation.statusColor, side: labelSide)
                        .offset(x: labelXOffset(for: labelSide))
                }
                .frame(maxWidth: .infinity)
                .frame(height: LearningPathMetrics.nodeCellHeight)
            case .list:
                PathListRow(title: lesson.title, presentation: presentation,
                            status: status, isFrontier: isFrontier)
            }
        }
    }
}

// MARK: - Unit-test node

/// The cumulative unit-test stop — a "crown" checkpoint at the end of a unit.
struct UnitTestNode: View {
    let unit: Unit
    let status: PathNodeStatus
    let labelSide: NodeLabelSide
    var layout: LearningPathLayout = .winding
    var place = WhiteStopPlace()

    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    private var presentation: PathStopPresentation { .unitTest(status) }

    var body: some View {
        Group {
            #if os(iOS)
            if look == .white {
                WhitePathStop(title: "Unit \(unit.number) test", presentation: presentation, status: status,
                              labelSide: labelSide, isFrontier: status == .current, layout: layout, place: place)
            } else {
                classicStop
            }
            #else
            classicStop
            #endif
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PathStopPresentation.unitTestLabel(unitNumber: unit.number, status: status))
        .accessibilityAddTraits(status == .locked ? [] : .isButton)
        .modifier(WhiteStopOutline(layout: layout, side: labelSide, labelWidth: place.labelWidth))
    }

    private var classicStop: some View {
        Group {
            switch layout {
            case .winding:
                ZStack {
                    PathNodeCircle(status: status, systemImage: presentation.systemImage)
                        .overlay(alignment: .top) {
                            if status == .current {
                                StartCallout()
                                    .offset(y: -LearningPathMetrics.calloutLift)
                            }
                        }

                    NodeLabel(title: "Unit \(unit.number) test", statusText: presentation.statusText,
                              statusColor: presentation.statusColor, side: labelSide)
                        .offset(x: labelXOffset(for: labelSide))
                }
                .frame(maxWidth: .infinity)
                .frame(height: LearningPathMetrics.nodeCellHeight)
            case .list:
                PathListRow(title: "Unit \(unit.number) test", presentation: presentation,
                            status: status, isFrontier: status == .current)
            }
        }
    }
}

// MARK: - List row (accessibility sizes)

/// One stop in the straight list: a small node on the left, the whole title
/// wrapping freely beside it, and the status underneath. The row grows with
/// its text instead of holding a fixed height (AUD-47).
private struct PathListRow: View {
    let title: String
    let presentation: PathStopPresentation
    let status: PathNodeStatus
    let isFrontier: Bool

    var body: some View {
        // Top-aligned: at accessibility sizes a title wraps to many lines,
        // and a centred node would sink below the fold beside them.
        HStack(alignment: .top, spacing: BrandSpacing.md) {
            PathNodeCircle(status: status, systemImage: presentation.systemImage,
                           isFrontier: isFrontier, diameter: LearningPathMetrics.listNodeDiameter)
                .frame(width: LearningPathMetrics.listNodeDiameter + 10,
                       height: LearningPathMetrics.listNodeDiameter + 10)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(BrandFont.roundedBodyEmphasized)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let statusText = presentation.statusText {
                    Text(statusText)
                        .font(BrandFont.roundedCaption)
                        .foregroundStyle(presentation.statusColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, BrandSpacing.lg)
        .padding(.vertical, BrandSpacing.sm)
        .frame(maxWidth: .infinity, minHeight: LearningPathMetrics.listNodeDiameter + 20, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Shared label + callout

/// Title + optional status caption placed beside a node. Sized to a fixed width
/// and allowed to wrap, but rendered as a sibling that doesn't change the node
/// cell's fixed height, so Dynamic Type growth can't break the path's rhythm.
private struct NodeLabel: View {
    let title: String
    let statusText: String?
    let statusColor: Color
    let side: NodeLabelSide

    var body: some View {
        VStack(alignment: side == .trailing ? .leading : .trailing, spacing: 2) {
            Text(title)
                .font(BrandFont.roundedBodyEmphasized)
                .foregroundStyle(BrandColor.text)
                // Bound the label so it can't grow past the fixed node cell and
                // bleed into neighbouring nodes at large Dynamic Type sizes.
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .truncationMode(.tail)
            if let statusText {
                Text(statusText)
                    .font(BrandFont.roundedCaption)
                    .foregroundStyle(statusColor)
            }
        }
        .multilineTextAlignment(side == .trailing ? .leading : .trailing)
        .frame(width: LearningPathMetrics.labelWidth, alignment: side == .trailing ? .leading : .trailing)
    }
}

/// Horizontal offset that places a label just beside the node on the given side.
private func labelXOffset(for side: NodeLabelSide) -> CGFloat {
    let magnitude = LearningPathMetrics.nodeRadius + LearningPathMetrics.labelGap + LearningPathMetrics.labelWidth / 2
    return side == .trailing ? magnitude : -magnitude
}

/// The bouncing "START" (or "RESUME", for a mid-lesson frontier) bubble above
/// the frontier node.
private struct StartCallout: View {
    var title: String = "START"
    /// On white it waits for the end of the path's run.
    var bobs = true

    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var bob = false

    var body: some View {
        #if os(iOS)
        if look == .white { whitePill } else { classicBubble }
        #else
        classicBubble
        #endif
    }

    #if os(iOS)
    private var whitePill: some View {
        word(weight: .bold, design: .default)
            .tracking(0.6)
            .padding(.horizontal, BrandSpacing.lg)
            .frame(minHeight: 28)
            .background(BrandColor.accent, in: Capsule())
            .offset(y: bob ? -3 : 0)
            .onChange(of: bobs && !reduceMotion && scenePhase == .active, initial: true) { _, isBobbing in
                if isBobbing {
                    withAnimation(Motion.ambientBob) { bob = true }
                } else {
                    rest()
                }
            }
            .onDisappear { rest() }
            // The most button-like thing on the page is part of the button.
            .contentShape(Capsule())
            .accessibilityHidden(true)
    }

    private func rest() {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { bob = false }
    }
    #endif

    /// One word that must never wrap ("STAR/T"); it is decoration on a node
    /// whose label already says "Start now", so it stops growing at xxxLarge
    /// (AUD-47).
    private func word(weight: Font.Weight, design: Font.Design) -> some View {
        Text(title)
            .font(.system(.caption, design: design, weight: weight))
            .foregroundStyle(BrandColor.onAccent)
            .lineLimit(1)
            .fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var classicBubble: some View {
        word(weight: .heavy, design: .rounded)
            .padding(.horizontal, BrandSpacing.md)
            .padding(.vertical, 6)
            .background(BrandGradient.merc, in: Capsule())
            .overlay(alignment: .bottom) {
                DownPointer()
                    .fill(BrandColor.mercViolet)
                    .frame(width: 14, height: 7)
                    .offset(y: 6)
            }
            .brandShadow(.node)
            .offset(y: bob ? -3 : 0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(Motion.ambientBob) { bob = true }
            }
            // Reset on scroll-out so a lazy-container reappearance re-arms
            // the bob instead of freezing at the lifted frame.
            .onDisappear { bob = false }
            .accessibilityHidden(true)
    }
}

/// A small downward triangle that anchors the START bubble to its node.
private struct DownPointer: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
