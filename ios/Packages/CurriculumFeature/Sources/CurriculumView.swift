import SwiftUI
import DesignSystem

/// Root curriculum screen — the "Duolingo-blueprint" learning path. A single
/// winding scroll of unit checkpoints and lesson nodes (`LearningPathView`),
/// auto-scrolled to the learner's frontier. Tapping an unlocked node invokes the
/// `onStartLesson` / `onStartUnitTest` callback provided by the host.
///
/// `TopBar` is an optional header pinned above the path via `safeAreaInset`. The
/// curriculum screen lives in `CurriculumFeature`, which (by the architecture
/// layering rules) may NOT depend on `EngagementFeature`; so the gamified
/// streak/XP bar is composed at the `AppFeature` root and injected here through
/// this slot. The defaulted `EmptyView` convenience init keeps the original
/// three-argument call site (and the snapshot test) source-compatible.
public struct CurriculumView<TopBar: View>: View {
    @Bindable var progress: CurriculumProgressStore
    /// Only this unit's stretch of the path (the Mac sidebar's "Path by
    /// unit"); nil is the whole path, as on iOS.
    let unitId: String?
    let onStartLesson: (Lesson) -> Void
    let onStartUnitTest: (Unit) -> Void
    /// In place of `onStartLesson` for a tap on the iPhone's path: also where
    /// the lesson's disc is, in global points.
    let onStartLessonFrom: ((Lesson, CGRect) -> Void)?
    /// A lesson or a unit test is open over the path (`LearningPathView`).
    let isCovered: Bool
    let topBar: TopBar
    /// The learner's course choice. With a store the path shows the
    /// "Basics | Deep dive" switch and follows it; without one it is the
    /// Deep dive's path alone, exactly as before Basics.
    let tracks: CurriculumTrackStore?
    /// Items for the navigation bar on iOS (the host's streak and way Home):
    /// the stack lives in here, so a toolbar the host attaches outside
    /// never reaches its bar.
    let leadingBarItem: AnyView?
    let trailingBarItem: AnyView?

    public init(
        progress: CurriculumProgressStore,
        unitId: String? = nil,
        tracks: CurriculumTrackStore? = nil,
        onStartLesson: @escaping (Lesson) -> Void,
        onStartUnitTest: @escaping (Unit) -> Void,
        leadingBarItem: AnyView? = nil,
        trailingBarItem: AnyView? = nil,
        onStartLessonFrom: ((Lesson, CGRect) -> Void)? = nil,
        isCovered: Bool = false,
        @ViewBuilder topBar: () -> TopBar
    ) {
        self.onStartLessonFrom = onStartLessonFrom
        self.isCovered = isCovered
        self.leadingBarItem = leadingBarItem
        self.trailingBarItem = trailingBarItem
        self.progress = progress
        self.unitId = unitId
        self.tracks = tracks
        self.onStartLesson = onStartLesson
        self.onStartUnitTest = onStartUnitTest
        self.topBar = topBar()
    }

    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    private var track: CurriculumTrack { tracks?.track ?? .deepDive }

    public var body: some View {
        NavigationStack {
            Group {
                if let tracks {
                    trackedPath(tracks)
                } else {
                    deepDivePath
                }
            }
#if os(iOS)
            .toolbar {
                if let leadingBarItem {
                    ToolbarItem(placement: .topBarLeading) { leadingBarItem }
                }
                if let trailingBarItem {
                    ToolbarItem(placement: .topBarTrailing) { trailingBarItem }
                }
            }
#endif
            // The path keeps Merc's colors, whatever the chat behind wears and
            // while Daily Debate slides up over it. Inside the stack, and only
            // here: the stack doesn't pass it on.
            .brandTheme(.merc)
        }
    }

    /// The path with the "Basics | Deep dive" switch pinned under the top
    /// bar, following the learner's choice.
    private func trackedPath(_ tracks: CurriculumTrackStore) -> some View {
        LearningPathView(
            progress: progress,
            unitId: unitId,
            track: track,
            onStartLesson: onStartLesson,
            onStartUnitTest: onStartUnitTest,
            onStartLessonFrom: onStartLessonFrom,
            isCovered: isCovered
        )
        // A new track is a new path: it opens scrolled to its own frontier.
        .id(track)
        .background(BrandColor.background.ignoresSafeArea())
#if os(iOS)
        .navigationTitle(Self.title(unitId: unitId))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                topBar
                if tracks.courses.count > 1 { TrackSwitch(tracks: tracks) }
            }
            // Solid up to the top edge: iOS 26's bar is clear, and the path
            // showed above the pinned row as it scrolled under.
            .background(BrandColor.background, ignoresSafeAreaEdges: .top)
        }
        // The system colours the title for the path behind the pinned row: a
        // unit's violet banner under it made it white, on the white bar.
        .toolbarColorScheme(look == .white ? .light : nil, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 0) { if look == .white { tabBarGround } }
#else
        .navigationTitle("Learning Path")
        .navigationSubtitle(Self.macSubtitle(unitId: unitId))
#endif
    }

    #if os(iOS)
    /// The page's colour under the glass tab bar, as over the pinned row: a
    /// violet banner behind the glass took the selected tab's label to 3.5:1.
    private var tabBarGround: some View {
        Color.clear
            .frame(height: 0)
            .background(BrandColor.background, ignoresSafeAreaEdges: .bottom)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [BrandColor.background.opacity(0), BrandColor.background], startPoint: .top, endPoint: .bottom)
                    .frame(height: 20)
            }
            .allowsHitTesting(false)
    }
    #endif

    /// The Deep dive's path alone, built exactly as before Basics (the
    /// snapshot test's screen; no store, no switch).
    private var deepDivePath: some View {
            LearningPathView(
                progress: progress,
                unitId: unitId,
                onStartLesson: onStartLesson,
                onStartUnitTest: onStartUnitTest,
                onStartLessonFrom: onStartLessonFrom,
                isCovered: isCovered
            )
            .background(BrandColor.background.ignoresSafeArea())
#if os(iOS)
            .navigationTitle(Self.title(unitId: unitId))
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top, spacing: 0) { topBar }
#else
            // The unit's banner names it; the window says where that is.
            // No top bar on the Mac: its streak is a toolbar button. (Even
            // an empty top inset left the path drawn blank once the split
            // view folded its sidebar away in a narrow window, macOS 26.)
            .navigationTitle("Learning Path")
            .navigationSubtitle(Self.macSubtitle(unitId: unitId))
#endif
    }
}

extension CurriculumView {
    /// The tab's name and the path's title, on either course.
    public static var tabTitle: String { "Learn AI" }

    /// The tab's name for the whole path; "Unit 1 · <title>" for one unit.
    static func title(unitId: String?) -> String {
        guard let unitId, let unit = MercuriusCurriculum.unit(withId: unitId) else { return tabTitle }
        return "Unit \(Int(unit.number) ?? 0) · \(unit.title)"
    }

    /// The Mac window's subtitle under "Learning Path": "Unit 1 of 8", or
    /// "All units" for the whole path.
    static func macSubtitle(unitId: String?) -> String {
        let units = MercuriusCurriculum.units
        guard let unitId, let index = units.firstIndex(where: { $0.id == unitId }) else { return "All units" }
        return "Unit \(index + 1) of \(units.count)"
    }
}

// Source-compatible convenience init: the original three-argument call site
// (AppShellView's old wiring, the snapshot test) resolves here with no top bar.
public extension CurriculumView where TopBar == EmptyView {
    init(
        progress: CurriculumProgressStore,
        unitId: String? = nil,
        onStartLesson: @escaping (Lesson) -> Void,
        onStartUnitTest: @escaping (Unit) -> Void
    ) {
        self.init(
            progress: progress,
            unitId: unitId,
            onStartLesson: onStartLesson,
            onStartUnitTest: onStartUnitTest,
            topBar: { EmptyView() }
        )
    }
}

/// "Basics | Deep dive": which course the path shows. Two large, labelled
/// segments across the top (BEGINNER_GUIDE §2.1); each course keeps its own
/// progress, and the choice is remembered.
struct TrackSwitch: View {
    @Bindable var tracks: CurriculumTrackStore

    @Environment(\.brandLook) private var look

    private var isWhite: Bool {
        #if os(iOS)
        look == .white
        #else
        false
        #endif
    }

    var body: some View {
        HStack(spacing: isWhite ? BrandSpacing.sm : 4) {
            ForEach(CurriculumTrack.allCases, id: \.self) { track in
                segment(track)
            }
        }
        .padding(isWhite ? 0 : 4)
        // Two buttons on white, with no tray round them.
        .background(isWhite ? .clear : BrandColor.surfaceElevated,
                    in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        // Chrome above the path: it stops growing at AX1, as the header's
        // controls do (AUD-48), so "Deep dive" never truncates to "Deep
        // di…" beside "Basics"; a long press shows it large.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, isWhite ? BrandSpacing.xl : BrandSpacing.lg)
        .padding(.vertical, BrandSpacing.sm)
        .frame(maxWidth: isWhite ? WhitePathMetrics.columnWidth : .infinity)
        .frame(maxWidth: .infinity)
        .background(BrandColor.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Course")
    }

    private func segment(_ track: CurriculumTrack) -> some View {
        let selected = tracks.track == track
        return Button {
            guard !selected else { return }
            tracks.choose(track)
        } label: {
            segmentFace(track, selected: selected)
        }
        .pathButtonStyle()
        .accessibilityLabel(track.displayName)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityShowsLargeContentViewer()
        .accessibilityIdentifier("path.track.\(track.rawValue)")
    }

    @ViewBuilder
    private func segmentFace(_ track: CurriculumTrack, selected: Bool) -> some View {
        #if os(iOS)
        if look == .white {
            Text(track.displayName)
                .brandType(.button)
                .fontWeight(selected ? .semibold : nil)
                .foregroundStyle(selected ? BrandColor.accentText : BrandColor.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, BrandSpacing.md)
                .frame(maxWidth: .infinity, minHeight: 44)
                .controlSurface(isSelected: selected, radius: 22, style: .circular)
                .contentShape(Rectangle())
        } else {
            classicFace(track, selected: selected)
        }
        #else
        classicFace(track, selected: selected)
        #endif
    }

    private func classicFace(_ track: CurriculumTrack, selected: Bool) -> some View {
        Text(track.displayName)
            .font(BrandFont.bodyEmphasized)
            .foregroundStyle(selected ? BrandColor.onAccent : BrandColor.text)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous)
                        .fill(BrandGradient.merc)
                }
            }
            .contentShape(Rectangle())
    }
}
