import SwiftUI
import DesignSystem

/// The winding "Duolingo-blueprint" learning path — the new body of the
/// Curriculum tab. A single vertical scroll of unit checkpoint banners and
/// circular lesson nodes connected by a serpentine trail, auto-scrolled to the
/// learner's current frontier.
///
/// It reads every node's state from `CurriculumProgressStore` (the same store
/// the old list used) and launches lessons / unit tests through the SAME
/// `onStartLesson` / `onStartUnitTest` callbacks — no infrastructure changes,
/// purely a presentation reshape.
struct LearningPathView: View {
    let progress: CurriculumProgressStore
    /// Show only this unit's banner and stops (the Mac sidebar's "Path by
    /// unit"); nil shows the whole path under its header, as on iOS.
    var unitId: String? = nil
    /// Which course's path this is. Basics has no unit checks and a calmer
    /// header (no bar, no cheering).
    var track: CurriculumTrack = .deepDive
    let onStartLesson: (Lesson) -> Void
    let onStartUnitTest: (Unit) -> Void
    /// In place of `onStartLesson` where a tap also says where the lesson's
    /// disc is, in global points.
    var onStartLessonFrom: ((Lesson, CGRect) -> Void)?
    /// A lesson or a unit test is open over the path. Closing one doesn't make
    /// the path appear again, as far as `onAppear` is told.
    var isCovered = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.brandLook) private var look
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase

    /// The white path's opening motion while it plays, and nil at rest.
    @State private var run: PathRun?
    @State private var runEnd: Task<Void, Never>?
    /// Where things are, for a tap and for the opening scroll. Kept out of
    /// view state: it changes with every point the path scrolls.
    @State private var places = PathPlaces()
    #endif

    /// A short line Merc "says" when poked on the path — Duolingo-style.
    @State private var mercLine: String?
    @State private var mercLineTask: Task<Void, Never>?

    /// What a tapped locked stop needs first ("Finish Lesson 2 first."),
    /// shown for a moment at the bottom of the path.
    @State private var lockedHint: String?
    @State private var lockedHintTask: Task<Void, Never>?
    /// The next stop the path last scrolled to (nil inside: none left).
    @State private var openedAt: String??

    var body: some View {
        // Compute the frontier once per render; threaded into each node.
        let current = currentStopId
        let elements = buildElements()
        let layout = LearningPathLayout.forSize(dynamicTypeSize)
        #if os(iOS)
        // Read here and handed on: read only in the lazy rows, its change
        // didn't draw them again.
        let run = self.run
        #endif

        // GeometryReader so the path-side Merc can bow out in windows too
        // narrow for him to clear the swaying nodes (iPad Slide Over /
        // one-third Split View) — his tap target must never cover a node.
        GeometryReader { geo in
            let mercFits = geo.size.width >= 360

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        // One unit's page opens on its own banner; the
                        // overall header belongs to the whole path.
                        if unitId == nil {
                            if track == .basics {
                                basicsHeader
                            } else {
                                pathHeader
                            }
                        }

                        ForEach(Array(elements.enumerated()), id: \.element.id) { index, element in
                            Group {
                                switch layout {
                                case .winding where isWhite:
                                    #if os(iOS)
                                    whiteRow(index, in: elements, current: current, page: geo.size.width, run: run)
                                    #endif
                                case .winding:
                                    row(for: element,
                                        previous: index > 0 ? elements[index - 1] : nil,
                                        current: current,
                                        mercFits: mercFits)
                                case .list:
                                    listRow(for: element, current: current)
                                }
                            }
                            // The next stop's Merc and pill reach over the
                            // rows beside it.
                            .zIndex(isWhite && element.id == current ? 1 : 0)
                            .id(element.id)
                        }

                        Color.clear.frame(height: BrandSpacing.xxl)
                    }
                    .macReadableColumn(MacLayout.pathWidth)
                    .frame(maxWidth: isWhite ? WhitePathMetrics.columnWidth : nil)
                    .frame(maxWidth: isWhite ? .infinity : nil)
                }
                .scrollContentBackground(.hidden)
                .background(BrandColor.background)
                #if os(iOS)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [places] in places.visible = $0 }
                #endif
                .overlay(alignment: .bottom) {
                    if let lockedHint {
                        LockedStopHintView(text: lockedHint)
                            .padding(.horizontal, BrandSpacing.lg)
                            .padding(.bottom, BrandSpacing.lg)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? .linear(duration: 0.15) : .easeOut(duration: 0.2), value: lockedHint)
                .onAppear {
                    // Back from a cover or another tab with the same stop next:
                    // the path stays where the student left it.
                    guard openedAt != .some(current) else { return }
                    #if os(iOS)
                    if isWhite {
                        // Under a lesson it only finds its place: the motion
                        // waits for the student.
                        if isCovered {
                            scrollOnWhite(proxy, current: current, elements: elements, layout: layout, isFirst: true)
                        } else {
                            openOnWhite(proxy, current: current, elements: elements, layout: layout)
                        }
                        return
                    }
                    #endif
                    openedAt = .some(current)
                    let opening = PathOpeningScroll.target(
                        frontierID: current,
                        rows: elements.map { (id: $0.id, isBanner: $0.isBanner) })
                    let scroll = {
                        switch opening {
                        case .top:
                            break
                        case .unitBanner(let id):
                            // These two scrolls are not Motion tokens yet: SwiftUI's default ease-in-out (about 0.35 s).
                            // Left as they are until the map's motion pass decides their token.
                            withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo(id, anchor: .top) }
                        case .centered(let id):
                            withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo(id, anchor: .center) }
                        }
                    }
                    #if os(iOS)
                    places.opening = scroll
                    #else
                    // Defer a frame so the lazy stack has laid out before scrolling.
                    DispatchQueue.main.async(execute: scroll)
                    #endif
                }
                #if os(iOS)
                .onChange(of: isCovered) { _, isCovered in
                    guard isWhite else { return }
                    if isCovered {
                        if let run, !run.wasSeen(at: .now) {
                            PathOpenings.shared.played.remove(track)
                            openedAt = nil
                        }
                        return endRun()
                    }
                    guard openedAt != .some(current) else { return }
                    // The lesson is still sliding away.
                    openOnWhite(proxy, current: current, elements: elements, layout: layout, after: 0.35)
                }
                #endif
            }
        }
        #if os(iOS)
        .onChange(of: scenePhase) { _, phase in if phase != .active { endRun() } }
        .onChange(of: reduceMotion || voiceOver || layout == .list) { _, isStill in if isStill { endRun() } }
        .onDisappear { endRun() }
        #endif
    }

    private var isWhite: Bool {
        #if os(iOS)
        look == .white
        #else
        false
        #endif
    }

    // MARK: - Header

    @ViewBuilder private var pathHeader: some View {
        #if os(iOS)
        if isWhite { whitePathHeader } else { classicPathHeader }
        #else
        classicPathHeader
        #endif
    }

    @ViewBuilder private var basicsHeader: some View {
        #if os(iOS)
        if isWhite { whiteBasicsHeader } else { classicBasicsHeader }
        #else
        classicBasicsHeader
        #endif
    }

    private var classicPathHeader: some View {
        let done = progress.totalCompleted()
        let total = progress.totalLessons
        return VStack(spacing: BrandSpacing.sm) {
            // Merc lives IN the path now (beside the current node, Duolingo
            // style) rather than posing in the header. Only when the whole
            // path is finished — no current node for him to stand next to —
            // does he return here, celebrating.
            if currentStopId == nil {
                MercMascot(.celebrate, size: MercSpec.artHeight(.milestone), pokeable: true)
                    .accessibilityHidden(true)
            }
            Text("Your learning path")
                .font(BrandFont.roundedTitle)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            overallProgressBar(done: done, total: total)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, BrandSpacing.xl)
        .padding(.top, BrandSpacing.md)
        .padding(.bottom, BrandSpacing.xs)
    }

    /// Basics' header: lessons finished in words (the switch above names the
    /// course; check marks, not a bar: BEGINNER_GUIDE §2.5), the text-size
    /// offer the first time, and a Text size button after that.
    private var classicBasicsHeader: some View {
        let done = progress.totalCompleted(in: .basics)
        let total = progress.totalLessons(in: .basics)
        return VStack(spacing: BrandSpacing.sm) {
            if currentStopId == nil {
                MercMascot(.celebrate, size: MercSpec.artHeight(.milestone), pokeable: true)
                    .accessibilityHidden(true)
            }
            Text(BasicsPathCopy.finished(done: done, total: total))
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, BrandSpacing.xl)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, BrandSpacing.md)
        .padding(.bottom, BrandSpacing.xs)
    }

    private func overallProgressBar(done: Int, total: Int) -> some View {
        let fraction = total > 0 ? CGFloat(done) / CGFloat(total) : 0
        return VStack(spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(BrandColor.surfaceElevated)
                    Capsule()
                        .fill(BrandGradient.mercHorizontal)
                        // No filled nub at 0% — a brand-new learner sees an empty
                        // track, not a sliver implying progress that doesn't exist.
                        .frame(width: fraction > 0 ? max(8, geo.size.width * fraction) : 0)
                }
            }
            .frame(height: 12)
            Text("\(done) of \(total) lessons complete")
                .font(BrandFont.roundedCaption)
                .foregroundStyle(BrandColor.textSecondary)
        }
        .padding(.horizontal, BrandSpacing.xl)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(done) of \(total) lessons complete")
    }

    // MARK: - Rows

    @ViewBuilder
    private func row(for element: PathElement, previous: PathElement?, current: String?,
                     mercFits: Bool) -> some View {
        switch element {
        case .header(let unit):
            UnitCheckpointHeader(
                unit: unit,
                completed: progress.completedCount(in: unit),
                total: unit.lessons.count,
                mastered: progress.isUnitMastered(unit.id)
            )

        case .lesson(let lesson, let unit, let nodeIndex):
            let status = lessonStatus(lesson, in: unit, current: current)
            // Frontier identity is separate from progress status: a lesson the
            // student is midway through is almost always ALSO the frontier, and
            // must show its .inProgress styling (half ring, "In progress")
            // while still getting the frontier beat (callout, Merc, lead-in).
            let isFrontier = current == PathElement.lessonId(lesson)
            VStack(spacing: 0) {
                if previous?.nodeIndex == nil {
                    // First lesson in a unit: no connector above it (the header is
                    // the break). Reserve a lead-in below the banner — extra when
                    // this is the frontier node so its callout clears the card.
                    Color.clear.frame(height: isFrontier ? 44 : 16)
                } else {
                    connector(before: element, nodeIndex: nodeIndex, previous: previous)
                }
                let hint = lockedHint(for: lesson, in: unit)
                Button {
                    guard status != .locked else { return showLockedHint(hint) }
                    onStartLesson(lesson)
                } label: {
                    LessonNode(lesson: lesson, status: status, labelSide: labelSide(for: nodeIndex),
                               isFrontier: isFrontier)
                }
                .buttonStyle(.plain)
                .lockedNode(status == .locked, hint: hint)
                .offset(x: LearningPathMetrics.offset(for: nodeIndex))
            }
            .overlay(alignment: mercSide(for: nodeIndex)) {
                if isFrontier, mercFits { pathMerc(for: nodeIndex) }
            }

        case .unitTest(let unit, let nodeIndex):
            let status = unitTestStatus(unit, current: current)
            VStack(spacing: 0) {
                connector(before: element, nodeIndex: nodeIndex, previous: previous)
                let hint = lockedHint(forTestOf: unit)
                Button {
                    guard status != .locked else { return showLockedHint(hint) }
                    onStartUnitTest(unit)
                } label: {
                    UnitTestNode(unit: unit, status: status, labelSide: labelSide(for: nodeIndex))
                }
                .buttonStyle(.plain)
                .lockedNode(status == .locked, hint: hint)
                .offset(x: LearningPathMetrics.offset(for: nodeIndex))
            }
            .overlay(alignment: mercSide(for: nodeIndex)) {
                if status == .current, mercFits { pathMerc(for: nodeIndex) }
            }
        }
    }

    /// The straight list used at accessibility text sizes (AUD-47): the same
    /// stops, states and callbacks, without the sway, the connectors or the
    /// path-side Merc.
    @ViewBuilder
    private func listRow(for element: PathElement, current: String?) -> some View {
        switch element {
        case .header(let unit):
            UnitCheckpointHeader(
                unit: unit,
                completed: progress.completedCount(in: unit),
                total: unit.lessons.count,
                mastered: progress.isUnitMastered(unit.id),
                isFirst: unit.id == track.units.first?.id
            )
            .padding(.bottom, BrandSpacing.sm)

        case .lesson(let lesson, let unit, _):
            let status = lessonStatus(lesson, in: unit, current: current)
            let hint = lockedHint(for: lesson, in: unit)
            Button {
                guard status != .locked else { return showLockedHint(hint) }
                startLesson(lesson)
            } label: {
                LessonNode(lesson: lesson, status: status, labelSide: .trailing,
                           isFrontier: current == PathElement.lessonId(lesson), layout: .list, place: place(of: lesson))
            }
            .pathButtonStyle()
            .lockedNode(status == .locked, hint: hint)

        case .unitTest(let unit, _):
            let status = unitTestStatus(unit, current: current)
            let hint = lockedHint(forTestOf: unit)
            Button {
                guard status != .locked else { return showLockedHint(hint) }
                onStartUnitTest(unit)
            } label: {
                UnitTestNode(unit: unit, status: status, labelSide: .trailing, layout: .list)
            }
            .pathButtonStyle()
            .lockedNode(status == .locked, hint: hint)
        }
    }

    /// A lesson opens from its disc where the host wants to know the place.
    private func startLesson(_ lesson: Lesson) {
        #if os(iOS)
        if let onStartLessonFrom, let disc = places.discs[lesson.id] {
            onStartLessonFrom(lesson, disc)
            return
        }
        #endif
        onStartLesson(lesson)
    }

    private func place(of lesson: Lesson, labelWidth: CGFloat = 0, run: PathStopRun? = nil) -> WhiteStopPlace {
        var place = WhiteStopPlace(labelWidth: labelWidth, run: run)
        #if os(iOS)
        place.onFrame = { [places] in places.discs[lesson.id] = $0 }
        #endif
        return place
    }

    // MARK: - Locked stops

    /// What unlocks `lesson`: the lesson before it in its unit.
    private func lockedHint(for lesson: Lesson, in unit: Unit) -> String {
        let index = unit.lessons.firstIndex(where: { $0.id == lesson.id })
        let previous = index.flatMap { $0 > 0 ? unit.lessons[$0 - 1] : nil }
        return PathStopPresentation.lockedLessonHint(previous: previous)
    }

    /// What unlocks `unit`'s test: its lessons not yet done.
    private func lockedHint(forTestOf unit: Unit) -> String {
        PathStopPresentation.lockedUnitTestHint(
            unitNumber: unit.number,
            remaining: unit.lessons.filter { !progress.isCompleted($0.id) })
    }

    /// Say what a tapped locked stop needs, for a few seconds. VoiceOver
    /// hears it too (its hint already carries the same words).
    private func showLockedHint(_ hint: String) {
        lockedHintTask?.cancel()
        lockedHint = hint
        AccessibilityNotification.Announcement(hint).post()
        lockedHintTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            lockedHint = nil
        }
    }

    // MARK: - Path-side Merc (the Duolingo beat)

    /// Merc stands on the side the current node sways TOWARD — the label text
    /// sits on the opposite side, so that's where the serpentine leaves open
    /// space for him.
    private func mercSide(for nodeIndex: Int) -> Alignment {
        LearningPathMetrics.offset(for: nodeIndex) <= 0 ? .bottomLeading : .bottomTrailing
    }

    /// Merc living on the path beside the learner's current node: idle antics
    /// every few seconds, a poke reaction + a short encouragement line on tap.
    /// Hidden at accessibility type sizes, where the wrapping labels need the
    /// horizontal room (same convention as the chat avatar).
    ///
    /// Geometry care: the stack is edge-aligned (matching the overlay edge) so
    /// the wider speech capsule grows INWARD while Merc himself never moves —
    /// his tap target stays clear of the node button. The 36pt gap floats the
    /// capsule above the node's START-callout band (it hangs over the mostly
    /// empty connector zone instead), and the capsule doesn't hit-test so it
    /// can never swallow a lesson-start tap.
    @ViewBuilder private func pathMerc(for nodeIndex: Int) -> some View {
        if !dynamicTypeSize.isAccessibilitySize {
            let edge: HorizontalAlignment =
                LearningPathMetrics.offset(for: nodeIndex) <= 0 ? .leading : .trailing
            VStack(alignment: edge, spacing: 36) {
                if let mercLine {
                    Text(mercLine)
                        .font(BrandFont.roundedCaption)
                        .foregroundStyle(BrandColor.text)
                        .lineLimit(1)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 10)
                        .background(
                            Capsule()
                                .fill(BrandColor.surfaceElevated)
                                .overlay(Capsule().strokeBorder(BrandColor.border, lineWidth: 1))
                                .brandShadow(.card)
                        )
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .bottom)))
                }
                MercMascot(.idle, size: 76, idleAntics: true, pokeable: true,
                           onTap: speakMercLine)
            }
            .padding(.horizontal, BrandSpacing.md)
            // Bottom-aligned to the row; lift so Merc centers on the node circle.
            // (76pt Merc is ~68pt wide: edge padding 12 + 68 = 80pt clears the
            // node's near edge at the deepest sway, 91.5pt, on a 375pt screen —
            // and windows narrower than 360pt drop him entirely via mercFits.)
            .offset(y: -(LearningPathMetrics.nodeCellHeight - 76) / 2)
            // Not a Motion token yet: 0.2 s sits between `fast` and `standard`.
            // Left as it is until the map's motion pass decides its token.
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: mercLine)
            .accessibilityHidden(true)
        }
    }

    private func speakMercLine() {
        mercLineTask?.cancel()
        // Basics speaks as one adult to another: no cheering (BEGINNER_GUIDE §1.2).
        let lines = track == .basics
            ? ["Ready when you are.", "One step at a time.", "Take your time."]
            : ["You've got this!", "Ready when you are!", "One step at a time.", "Let's go!"]
        mercLine = lines.randomElement()
        mercLineTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            mercLine = nil
        }
    }

    /// Draw the trail segment leading into a node — but only when the previous
    /// element is itself a node (a header is a visual break, so no connector
    /// crosses it).
    @ViewBuilder
    private func connector(before element: PathElement, nodeIndex: Int, previous: PathElement?) -> some View {
        if let previous, let prevIndex = previous.nodeIndex {
            PathConnector(
                fromOffset: LearningPathMetrics.offset(for: prevIndex),
                toOffset: LearningPathMetrics.offset(for: nodeIndex),
                filled: isStopCompleted(previous)
            )
        }
    }

    private func labelSide(for nodeIndex: Int) -> NodeLabelSide {
        LearningPathMetrics.offset(for: nodeIndex) <= 0 ? .trailing : .leading
    }

    // MARK: - Status derivation

    private func lessonStatus(_ lesson: Lesson, in unit: Unit, current: String?) -> PathNodeStatus {
        let state = progress.state(of: lesson.id)
        if state == .completed { return .completed }
        if !progress.isLessonUnlocked(lesson, in: unit) { return .locked }
        // Progress state outranks frontier identity: the frontier is the first
        // non-completed unlocked lesson, which is exactly where a mid-lesson
        // student sits — it must read "In progress" (half ring, resume), not
        // "Start now". The frontier decorations key off `isFrontier` in `row`.
        if state == .inProgress { return .inProgress }
        if current == PathElement.lessonId(lesson) { return .current }
        return .available
    }

    private func unitTestStatus(_ unit: Unit, current: String?) -> PathNodeStatus {
        if progress.isUnitMastered(unit.id) { return .completed }
        if !progress.isUnitTestUnlocked(unit) { return .locked }
        if current == PathElement.unitTestId(unit) { return .current }
        return .available
    }

    private func isStopCompleted(_ element: PathElement) -> Bool {
        switch element {
        case .lesson(let l, _, _): return progress.state(of: l.id) == .completed
        case .unitTest(let u, _):  return progress.isUnitMastered(u.id)
        case .header:              return false
        }
    }

    /// The row id of the learner's frontier (`CurriculumProgressStore.frontier()`).
    private var currentStopId: String? {
        switch progress.frontier(in: track) {
        case .lesson(let lesson): return PathElement.lessonId(lesson)
        case .unitTest(let unit): return PathElement.unitTestId(unit)
        case nil:                 return nil
        }
    }

    // MARK: - Element model

    private func buildElements() -> [PathElement] {
        var out: [PathElement] = []
        var nodeIndex = 0
        for unit in track.units where unitId == nil || unit.id == unitId {
            out.append(.header(unit))
            for lesson in unit.lessons {
                out.append(.lesson(lesson, unit, nodeIndex: nodeIndex))
                nodeIndex += 1
            }
            // Basics has no unit checks.
            if track.hasUnitTests {
                out.append(.unitTest(unit, nodeIndex: nodeIndex))
                nodeIndex += 1
            }
        }
        return out
    }
}

/// One row on the path: a unit banner, a lesson node, or a unit-test node.
/// `nodeIndex` drives the serpentine sway and is `nil` for headers (which don't
/// participate in the trail). The `id` doubles as the `ScrollViewReader` target.
private enum PathElement: Identifiable {
    case header(Unit)
    case lesson(Lesson, Unit, nodeIndex: Int)
    case unitTest(Unit, nodeIndex: Int)

    static func lessonId(_ lesson: Lesson) -> String { "L_" + lesson.id }
    static func unitTestId(_ unit: Unit) -> String { "T_" + unit.id }

    var id: String {
        switch self {
        case .header(let u):        return "H_" + u.id
        case .lesson(let l, _, _):  return PathElement.lessonId(l)
        case .unitTest(let u, _):   return PathElement.unitTestId(u)
        }
    }

    var unit: Unit {
        switch self {
        case .header(let u), .lesson(_, let u, _), .unitTest(let u, _): return u
        }
    }

    var isBanner: Bool {
        if case .header = self { return true }
        return false
    }

    var nodeIndex: Int? {
        switch self {
        case .header:                 return nil
        case .lesson(_, _, let i):    return i
        case .unitTest(_, let i):     return i
        }
    }
}

extension View {
    /// White's press, and no effect of its own in the night look and on the
    /// Mac.
    func pathButtonStyle() -> some View { modifier(PathButtonStyle()) }
}

private extension View {
    /// A locked node isn't announced as a button and keeps its full
    /// colours: `.disabled` dimmed the already-secondary "Locked" label
    /// below a readable contrast (AUD-21). A tap says what unlocks it
    /// instead of starting anything (retention audit finding 22), and
    /// VoiceOver reads the same words as its hint. The node's own
    /// accessibility label still says "Locked".
    @ViewBuilder
    func lockedNode(_ locked: Bool, hint: String) -> some View {
        if locked {
            accessibilityRemoveTraits(.isButton)
                .accessibilityHint(hint)
        } else {
            self
        }
    }
}

/// The note a tapped locked stop shows at the bottom of the path.
private struct LockedStopHintView: View {
    let text: String

    @Environment(\.brandLook) private var look

    var body: some View {
        drawing
            .allowsHitTesting(false)
            // The tap already announced it; don't read it twice.
            .accessibilityHidden(true)
    }

    @ViewBuilder private var drawing: some View {
        #if os(iOS)
        if look == .white {
            // Not a capsule: at large text it is a few lines.
            words
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.text)
                .padding(.vertical, BrandSpacing.md)
                .padding(.horizontal, BrandSpacing.lg)
                .background(BrandColor.surfaceElevated, in: RoundedRectangle(cornerRadius: BrandRadius.answer, style: .continuous))
        } else {
            classic
        }
        #else
        classic
        #endif
    }

    private var words: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "lock.fill")
                .accessibilityHidden(true)
        }
    }

    private var classic: some View {
        words
            .font(BrandFont.roundedCaption)
            .foregroundStyle(BrandColor.text)
            .padding(.vertical, BrandSpacing.sm)
            .padding(.horizontal, BrandSpacing.md)
            .background(
                Capsule()
                    .fill(BrandColor.surfaceElevated)
                    .overlay(Capsule().strokeBorder(BrandColor.border, lineWidth: 1))
                    .brandShadow(.card)
            )
    }
}

private struct PathButtonStyle: ViewModifier {
    @Environment(\.brandLook) private var look

    @ViewBuilder func body(content: Content) -> some View {
        #if os(iOS)
        if look == .white { content.buttonStyle(BrandPressStyle()) } else { content.buttonStyle(.plain) }
        #else
        content.buttonStyle(.plain)
        #endif
    }
}

#if os(iOS)
// MARK: - The white path

/// Where the white path's parts are on the page.
@MainActor
private final class PathPlaces {
    /// Each drawn lesson's disc, by lesson, in global points.
    var discs: [String: CGRect] = [:]
    var pageHeader: CGFloat = 0
    /// The tallest unit header laid out so far.
    var unitHeader: CGFloat = 0
    /// How much of the path shows between the bars.
    var visible: CGFloat = 0 { didSet { tryOpening() } }

    /// The opening scroll, until the path has its size. As a tab comes up the
    /// pinned rows over the path are measured over three layouts, and a scroll
    /// between them sometimes went past the first unit's title.
    var opening: (() -> Void)? { didSet { tryOpening() } }
    private var wait: Task<Void, Never>?

    private func tryOpening() {
        guard opening != nil, visible > 0 else { return }
        wait?.cancel()
        wait = Task {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, let opening else { return }
            self.opening = nil
            opening()
        }
    }
}

private extension LearningPathView {
    static let topID = "path.top"

    // MARK: Opening

    /// The path comes up, or comes back with another stop next: its scroll,
    /// and its motion `delay` seconds from now.
    func openOnWhite(_ proxy: ScrollViewProxy, current: String?, elements: [PathElement], layout: LearningPathLayout,
                     after delay: Double = 0) {
        let isFirst = openedAt == nil
        startRun(current: current, elements: elements, layout: layout, after: delay)
        openedAt = .some(current)
        scrollOnWhite(proxy, current: current, elements: elements, layout: layout, isFirst: isFirst)
    }

    func scrollOnWhite(_ proxy: ScrollViewProxy, current: String?, elements: [PathElement], layout: LearningPathLayout,
                       isFirst: Bool) {
        let rows = elements.map { (id: $0.id, isBanner: $0.isBanner) }
        places.opening = { [places] in
            let opening: PathOpeningScroll
            switch layout {
            case .winding:
                opening = .onWhite(frontierID: current, rows: rows, visible: places.visible,
                                   pageHeader: places.pageHeader, unitHeader: places.unitHeader)
            // Its rows are as tall as their words.
            case .list:
                opening = .target(frontierID: current, rows: rows)
            }
            withAnimation(reduceMotion ? nil : .easeInOut) {
                switch opening {
                // It is there already the first time.
                case .top: if !isFirst { proxy.scrollTo(Self.topID, anchor: .top) }
                case .unitBanner(let id): proxy.scrollTo(id, anchor: .top)
                case .centered(let id): proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }

    func startRun(current: String?, elements: [PathElement], layout: LearningPathLayout, after delay: Double) {
        let openings = PathOpenings.shared
        let index = current.flatMap { id in elements.first { $0.id == id } }.map { Self.stops(of: $0.unit, in: elements).firstIndex(of: $0.id) ?? 0 }
        guard let kind = PathRun.kind(hasOpened: openings.played.contains(track), openedAt: openedAt, frontier: current,
                                      frontierIndex: index, isStill: reduceMotion || voiceOver || layout == .list)
        else { return }
        openings.played.insert(track)
        let run = PathRun(start: .now.addingTimeInterval(delay), kind: kind)
        self.run = run
        runEnd?.cancel()
        runEnd = Task {
            try? await Task.sleep(for: .seconds(delay + run.length))
            if !Task.isCancelled { self.run = nil }
        }
    }

    /// To the end state, once: nothing is drawn off the page.
    func endRun() {
        runEnd?.cancel()
        runEnd = nil
        if run != nil { run = nil }
    }

    static func stops(of unit: Unit, in elements: [PathElement]) -> [String] {
        elements.filter { !$0.isBanner && $0.unit.id == unit.id }.map(\.id)
    }

    // MARK: Headers

    var whitePathHeader: some View {
        let done = progress.totalCompleted(), total = progress.totalLessons
        return VStack(alignment: .leading, spacing: BrandSpacing.md) {
            cheeringMerc
            Text("Your learning path")
                .brandType(.lessonTitle)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: BrandSpacing.sm) {
                Capsule()
                    .fill(BrandColor.accentSoft)
                    .frame(height: 8)
                    .overlay {
                        // Nothing filled at 0: a sliver would be progress
                        // that isn't there.
                        GeometryReader { geo in
                            let share = total > 0 ? CGFloat(done) / CGFloat(total) : 0
                            Capsule()
                                .fill(BrandColor.accent)
                                .frame(width: share > 0 ? max(8, geo.size.width * share) : 0)
                        }
                    }
                Text("\(done) of \(total) lessons complete")
                    .brandType(.label)
                    .foregroundStyle(BrandColor.label)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(done) of \(total) lessons complete")
        }
        .modifier(WhitePageHeader(places: places, id: Self.topID))
    }

    var whiteBasicsHeader: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            cheeringMerc
            Text(BasicsPathCopy.finished(done: progress.totalCompleted(in: .basics), total: progress.totalLessons(in: .basics)))
                .brandType(.answer)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .modifier(WhitePageHeader(places: places, id: Self.topID))
    }

    /// The whole path is done: no next stop for him to stand beside.
    @ViewBuilder private var cheeringMerc: some View {
        if currentStopId == nil {
            MercMascot(.celebrate, size: MercSpec.artHeight(.milestone), pokeable: true)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
    }

    // MARK: Rows

    @ViewBuilder
    func whiteRow(_ index: Int, in elements: [PathElement], current: String?, page: CGFloat, run: PathRun?) -> some View {
        let element = elements[index]
        switch element {
        case .header(let unit):
            UnitCheckpointHeader(
                unit: unit,
                completed: progress.completedCount(in: unit),
                total: unit.lessons.count,
                mastered: progress.isUnitMastered(unit.id),
                isFirst: index == 0
            )
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [places] in
                places.unitHeader = max(places.unitHeader, $0)
            }

        case .lesson(let lesson, let unit, let nodeIndex):
            let status = lessonStatus(lesson, in: unit, current: current)
            let hint = lockedHint(for: lesson, in: unit)
            whiteStop(index, nodeIndex, in: elements, current: current, page: page, run: run) { run in
                Button {
                    guard status != .locked else { return showLockedHint(hint) }
                    startLesson(lesson)
                } label: {
                    LessonNode(lesson: lesson, status: status, labelSide: whiteLabelSide(nodeIndex),
                               isFrontier: element.id == current,
                               place: place(of: lesson, labelWidth: WhitePathMetrics.labelWidth(page: page), run: run))
                }
                .pathButtonStyle()
                .lockedNode(status == .locked, hint: hint)
            }

        case .unitTest(let unit, let nodeIndex):
            let status = unitTestStatus(unit, current: current)
            let hint = lockedHint(forTestOf: unit)
            whiteStop(index, nodeIndex, in: elements, current: current, page: page, run: run) { run in
                Button {
                    guard status != .locked else { return showLockedHint(hint) }
                    onStartUnitTest(unit)
                } label: {
                    UnitTestNode(unit: unit, status: status, labelSide: whiteLabelSide(nodeIndex),
                                 place: WhiteStopPlace(labelWidth: WhitePathMetrics.labelWidth(page: page), run: run))
                }
                .pathButtonStyle()
                .lockedNode(status == .locked, hint: hint)
            }
        }
    }

    private func whiteLabelSide(_ nodeIndex: Int) -> NodeLabelSide {
        WhitePathMetrics.offset(for: nodeIndex) < 0 ? .trailing : .leading
    }

    /// A stop in its row: the line behind it, and Merc beside the next one.
    private func whiteStop(_ index: Int, _ nodeIndex: Int, in elements: [PathElement], current: String?, page: CGFloat, run: PathRun?,
                           @ViewBuilder button: (PathStopRun?) -> some View) -> some View {
        let element = elements[index]
        let previous = index > 0 ? elements[index - 1] : nil
        let next = index + 1 < elements.count ? elements[index + 1] : nil
        let stops = Self.stops(of: element.unit, in: elements)
        let place = stops.firstIndex(of: element.id) ?? 0
        let offset = WhitePathMetrics.offset(for: nodeIndex)
        let isNext = element.id == current
        // Only the next stop's unit moves; the others are done with it.
        let nextPlace = current.flatMap { stops.firstIndex(of: $0) }
        let run = nextPlace == nil ? nil : run
        return button(run.map { PathStopRun(run: $0, index: place) })
            .offset(x: offset)
            .background {
                WhitePathLine(
                    arriving: previous?.nodeIndex.map {
                        .init(from: WhitePathMetrics.offset(for: $0), to: offset, index: place - 1,
                              isDone: previous.map(isStopCompleted) ?? false)
                    },
                    leaving: next?.nodeIndex.map {
                        .init(from: offset, to: WhitePathMetrics.offset(for: $0), index: place, isDone: isStopCompleted(element))
                    },
                    run: run.map { PathLineRun(run: $0, count: stops.count, doneCount: nextPlace ?? 0) })
            }
            .overlay {
                if isNext, page >= 360, !dynamicTypeSize.isAccessibilitySize {
                    WhitePathMerc(side: offset < 0 ? .leading : .trailing, page: min(page, WhitePathMetrics.columnWidth),
                                  line: mercLine, run: run.map { PathStopRun(run: $0, index: place) }, onTap: speakMercLine)
                }
            }
            .padding(.top, isNext && place == 0 ? WhitePathMetrics.pillRoom : 0)
    }
}

/// The two courses' page headers share their place and its measure.
private struct WhitePageHeader: ViewModifier {
    let places: PathPlaces
    let id: String

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, BrandSpacing.xl)
            .padding(.top, BrandSpacing.md)
            .padding(.bottom, BrandSpacing.sm)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [places] in places.pageHeader = $0 }
            .id(id)
    }
}

/// Merc on the white path, beside the next stop: he drops in as it opens and
/// waves, then looks about now and then. A tap gets a word out of him, under
/// his feet: over his head it would cover the last stop's title.
private struct WhitePathMerc: View {
    let side: HorizontalEdge
    let page: CGFloat
    let line: String?
    let run: PathStopRun?
    let onTap: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state = MercState.idle
    @State private var wave: Task<Void, Never>?
    @State private var lands: Date?

    private static let height = MercSpec.artHeight(visible: WhitePathMetrics.mercVisible)
    /// His soles are 177 of the drawing's 180 units down.
    private static let soles = height * 177 / 180

    var body: some View {
        let centre = WhitePathMetrics.rowHeight / 2
        ZStack(alignment: .top) {
            MercMascot(state, size: Self.height, emphasis: .softGlow, idleAntics: run == nil, pokeable: true, onTap: onTap)
                .pathRun(run, .merc)
                .offset(x: side == .leading ? -WhitePathMetrics.mercOffset : WhitePathMetrics.mercOffset,
                        y: centre + WhitePathMetrics.mercSoles - Self.soles)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: side == .leading ? .topLeading : .topTrailing) {
            if let line {
                Text(line)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.text)
                    .lineLimit(1)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .background(BrandColor.surfaceElevated, in: Capsule())
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.85, anchor: .top)))
                    // At the page's side on a phone, and under him where the
                    // page is wider.
                    .padding(side == .leading ? .leading : .trailing, max(BrandSpacing.xl, page / 2 - 171))
                    .padding(.top, centre + 46)
            }
        }
        .animation(reduceMotion ? Motion.fade : .easeOut(duration: 0.2), value: line)
        .accessibilityHidden(true)
        .onChange(of: run, initial: true) { _, run in greet(run) }
        .onDisappear { greet(nil) }
    }

    /// Hello, once he is down. A run cut short has him in his place, without
    /// a wave.
    private func greet(_ run: PathStopRun?) {
        guard let run, run.run.kind == .opening else {
            // Down already: the run is over, and his wave may be a moment late.
            if state != .wave, lands.map({ Date.now < $0 }) ?? true {
                wave?.cancel()
                wave = nil
            }
            return
        }
        lands = run.run.start.addingTimeInterval(PathMotion.mercLands)
        wave?.cancel()
        wave = Task {
            try? await Task.sleep(for: .seconds(PathMotion.mercLands - run.run.seconds(at: .now)))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { state = .wave }
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(.easeOut(duration: 0.3)) { state = .idle }
        }
    }
}
#endif
