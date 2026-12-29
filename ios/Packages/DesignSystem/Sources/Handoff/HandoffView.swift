import SwiftUI

/// A handoff over a page that is already in its new mode.
///
///     HandoffView(run, seats: HandoffSeats(from: mercOnThePage, to: marsOnThePage))
///
/// A full or a still scene covers the whole screen, whatever the safe area of
/// the view it is put on. A short one covers exactly the room it is given,
/// which should be the messages alone, and lets every touch through.
///
/// It draws from one clock (`HandoffRun`) and lays out once: only transforms,
/// opacities and one clip change from frame to frame. Leaving the app ends
/// it.
public struct HandoffView: View {
    private let run: HandoffRun
    private let seats: HandoffSeats

    @Environment(\.scenePhase) private var scenePhase

    /// `seats`: where the two of them stand on the page, in global
    /// coordinates. They may still change while it plays.
    public init(_ run: HandoffRun, seats: HandoffSeats = .init()) {
        self.run = run
        self.seats = seats
    }

    public var body: some View {
        Group {
            if run.script.kind == .short {
                HandoffShow(run: run, seats: seats)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else {
                HandoffShow(run: run, seats: seats)
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityIdentifier("handoff.scene")
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { run.finish(.interrupted) }
        }
        .task { await run.watch() }
    }
}

/// The picture and its two buttons. `fixed`: one moment, for the gallery.
struct HandoffShow: View {
    let run: HandoffRun
    let seats: HandoffSeats
    var fixed: HandoffMoment?

    var needsFrames: Bool { fixed == nil && run.isPlaying }

    /// Everything has been drawn once: the clock may start.
    @State private var isWarm = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.colorSchemeContrast) private var contrast
    // The kit's sizes, growing as `BrandType`'s do.
    @ScaledMetric(relativeTo: .largeTitle) private var title: CGFloat = 56
    @ScaledMetric(relativeTo: .body) private var line: CGFloat = 19
    @ScaledMetric(relativeTo: .title2) private var said: CGFloat = 22
    @ScaledMetric(relativeTo: .footnote) private var name: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var button: CGFloat = 52

    var body: some View {
        if run.script.kind == .still, dynamicTypeSize.isAccessibilitySize {
            HandoffPage(run: run, fixed: fixed)
        } else {
            // The room without the bars, and the whole screen round it.
            Color.clear
                .anchorPreference(key: RoomKey.self, value: .bounds) { $0 }
                .overlayPreferenceValue(RoomKey.self) { room in
                    GeometryReader { whole in
                        if let room, whole.size.width > 1, whole.size.height > 1 { show(stage(whole, whole[room])) }
                    }
                    .ignoresSafeArea(.container, edges: run.script.kind == .short ? [] : .all)
                }
        }
    }

    private struct RoomKey: PreferenceKey {
        static let defaultValue: Anchor<CGRect>? = nil
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
    }

    private func stage(_ whole: GeometryProxy, _ room: CGRect) -> HandoffStage {
        let origin = whole.frame(in: .global).origin
        var stage = HandoffStage(
            run.script, size: whole.size, room: room, seats: seats.offsetBy(dx: -origin.x, dy: -origin.y),
            text: .init(title: min(title, 72), line: line, said: said, name: name, button: max(button, 52),
                        isBold: legibilityWeight == .bold))
        stage.increasedContrast = contrast == .increased
        #if os(iOS)
        stage.hasParticles = !ProcessInfo.processInfo.isLowPowerModeEnabled
        #endif
        return stage
    }

    private func show(_ stage: HandoffStage) -> some View {
        MercFrames(runs: needsFrames, isSlow: run.isWaiting) {
            let isReady = isWarm || fixed != nil
            let moment = fixed ?? (isReady ? run.moment : HandoffMoment(0)), frame = stage.frame(moment)
            ZStack(alignment: .topLeading) {
                if !isReady { HandoffWarmUp(stage: stage) }
                HandoffPicture(stage: stage, frame: frame)
                if run.script.kind != .short { controls(stage, frame, moment) }
            }
            .frame(width: stage.size.width, height: stage.size.height, alignment: .topLeading)
            .clipped()
            .onChange(of: moment, initial: true) { _, moment in
                if fixed == nil, isWarm {
                    run.note(moment, covers: run.script.kind == .short ? moment.time > HandoffShort.covered : frame.page > 0.99)
                }
            }
        }
        .task {
            // Two frames: this one is on the screen by then.
            try? await Task.sleep(for: .milliseconds(34))
            isWarm = true
        }
    }

    @ViewBuilder private func controls(_ stage: HandoffStage, _ frame: HandoffFrame, _ moment: HandoffMoment) -> some View {
        // Nothing reaches the page underneath until it shows again.
        Color.clear.contentShape(Rectangle()).allowsHitTesting(moment.left == nil)
        if moment.left == nil {
            reads(run.script.words.title, stage.title, frame.title).accessibilityAddTraits(.isHeader).accessibilitySortPriority(3)
            reads(run.script.words.line, stage.line, frame.line).accessibilitySortPriority(2)
        }
        if let words = run.script.words.button, moment.time >= run.script.timing.button {
            HandoffButton(title: words, host: run.script.to, minHeight: stage.button.height, isBusy: run.isHeldUp) { run.start() }
                .frame(width: stage.button.width)
                .fixedSize(horizontal: false, vertical: true)
                .scaleEffect(frame.button.scale)
                .opacity(frame.button.opacity)
                .position(x: stage.button.midX, y: stage.button.midY + frame.button.y)
                .allowsHitTesting(moment.left == nil)
                .accessibilitySortPriority(1)
        }
        if moment.left == nil {
            HandoffSkip { run.finish(.skipped) }
                .fixedSize()
                .opacity(max(frame.skip, 0.02))
                .frame(width: stage.room.width - 24, height: 44, alignment: .trailing)
                .position(x: stage.room.midX, y: stage.room.minY + 26)
        }
    }

    /// The words are drawn letter by letter. Once they are all there, whoever
    /// doesn't see the picture can find them too.
    @ViewBuilder private func reads(_ words: String, _ block: HandoffStage.Block, _ pieces: [HandoffFrame.Piece]) -> some View {
        if !pieces.isEmpty, pieces.allSatisfy({ $0.opacity > 0.9 }) {
            Color.clear
                .frame(width: block.frame.width, height: block.frame.height)
                .accessibilityElement()
                .accessibilityLabel(words)
                .accessibilityAddTraits(.isStaticText)
                .allowsHitTesting(false)
                .position(x: block.frame.midX, y: block.frame.midY)
        }
    }
}

/// Black on white with a dark edge: it reads on the page, on every flood and
/// on the bolt without ever changing. Sol's gold and Mars's bolt are nearly as
/// light as the button, so there the edge alone has to show where it is.
struct HandoffSkip: View {
    static let ink = UInt32(0x000000)
    static let fill = UInt32(0xFFFFFF)
    static let edge = UInt32(0x444444)
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(HandoffWords.skip)
                .font(.system(.subheadline, weight: .medium))
                .foregroundStyle(Color(hex: UInt(Self.ink)))
                .padding(.horizontal, 16)
                .frame(minWidth: 60, minHeight: 34)
                .background(Color(hex: UInt(Self.fill)), in: Capsule())
                .overlay(Capsule().strokeBorder(Color(hex: UInt(Self.edge)), lineWidth: 1))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(BrandPressStyle())
        .accessibilityIdentifier("handoff.skip")
    }
}

/// The arriving host's main button. Its own drawing, not `BrandButton`: a
/// handoff is white wherever it is shown.
struct HandoffButton: View {
    let title: String
    let host: CastMember
    var minHeight: CGFloat = 52
    /// It was pressed, and what it leads to is on its way.
    var isBusy = false
    let action: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let increased = contrast == .increased
        func paint(_ pair: WhitePalette.Pair) -> Color { pair.shade(increasedContrast: increased).fixedColor }
        let shape = RoundedRectangle(cornerRadius: 26, style: .circular)
        return Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                if isBusy {
                    ProgressView().controlSize(.small).tint(paint(WhitePalette.onAccent[host])).accessibilityHidden(true)
                }
            }
                .brandType(.button)
                .multilineTextAlignment(.center)
                .foregroundStyle(paint(WhitePalette.onAccent[host]))
                .padding(.vertical, 8)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: minHeight)
                .background(paint(WhitePalette.accent[host]), in: shape)
                .overlay(shape.strokeBorder(paint(WhitePalette.buttonEdge[host]), lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(BrandPressStyle())
        .accessibilityIdentifier("handoff.start")
    }
}

/// The still page at the accessibility text sizes: it scrolls, so however
/// large the words are, all of them can be read.
private struct HandoffPage: View {
    let run: HandoffRun
    var fixed: HandoffMoment?

    var body: some View {
        MercFrames(runs: fixed == nil && run.isPlaying) {
            let moment = fixed ?? run.moment
            let shown = HandoffCurve.part(moment.time, 0, HandoffStill.fade) * (1 - HandoffCurve.part(moment.left ?? 0, 0, HandoffStill.fade))
            page.opacity(shown)
                .allowsHitTesting(moment.left == nil)
                .onChange(of: moment, initial: true) { _, moment in
                    if fixed == nil { run.note(moment, covers: moment.time > HandoffStill.fade) }
                }
        }
    }

    private var page: some View {
        let words = run.script.words, host = run.script.to
        return ScrollView {
            VStack(spacing: 16) {
                figure(host)
                    .padding(.top, 60)
                Text(words.title).brandType(.handoff).lineLimit(2).minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                Text(words.line).font(.system(.title3))
                if let button = words.button {
                    HandoffButton(title: button, host: host, isBusy: run.isHeldUp) { run.start() }.padding(.top, 16)
                }
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(Color(hex: 0x000000))
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .topTrailing) {
            HandoffSkip { run.finish(.skipped) }.padding(.trailing, 12)
        }
        .background(Color(hex: 0xFFFFFF).ignoresSafeArea())
    }

    private func figure(_ host: CastMember) -> some View {
        let height = 170.0
        return HandoffPicture(stage: HandoffStage(run.script, size: CGSize(width: height, height: height)),
                              frame: { var f = HandoffFrame()
                                  var figure = HandoffFrame.Figure(host, x: height / 2, feet: height, height: height * 0.92)
                                  figure.rig = MercSpec.Pose.waving
                                  figure.rig.shadowOpacity = 0
                                  f.arriver = figure
                                  return f }())
    }
}
