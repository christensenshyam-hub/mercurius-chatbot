import SwiftUI

/// First Light, over the first screen of a new install (`FirstLight`). The
/// screen under it is already there: `header` is where Merc stands on it, in
/// global coordinates, and in the last half second the same Merc goes there
/// while the night fades from around him.
///
/// It draws from one clock (`FirstLightRun`) and lays out once: only
/// transforms and opacities change from frame to frame.
public struct FirstLightView: View {
    private let run: FirstLightRun
    private let tagline: String
    private let header: CGRect?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.brandLook) private var look
    @State private var isLeaving = false

    /// `header`: Merc's art box on the screen below, or nil if he isn't on it.
    public init(_ run: FirstLightRun, tagline: String, header: CGRect?) {
        self.run = run
        self.tagline = tagline
        self.header = header
    }

    public var body: some View {
        // Nobody sees this one: it says how much room the words need.
        words
            .frame(maxWidth: .infinity)
            .hidden()
            .anchorPreference(key: PlacesKey.self, value: .bounds) { Places(tagline: $0) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Added to the words' place: a second `anchorPreference` would
            // take it away, and then nothing is drawn.
            .transformAnchorPreference(key: PlacesKey.self, value: .bounds) { $0.room = $1 }
            .accessibilityHidden(true)
            .overlayPreferenceValue(PlacesKey.self) { places in
                GeometryReader { whole in
                    if let page = page(places, in: whole) { scene(page, in: whole) }
                }
                .ignoresSafeArea()
            }
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) { skip }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("firstLight")
            .task { await run.watch() }
    }

    // MARK: Where things are

    private struct Places {
        var room: Anchor<CGRect>?
        var tagline: Anchor<CGRect>?
    }

    private struct PlacesKey: PreferenceKey {
        static let defaultValue = Places()
        static func reduce(value: inout Places, nextValue: () -> Places) {
            let next = nextValue()
            value.room = next.room ?? value.room
            value.tagline = next.tagline ?? value.tagline
        }
    }

    private func page(_ places: Places, in whole: GeometryProxy) -> FirstLightPage? {
        guard let room = places.room.map({ whole[$0] }), let line = places.tagline.map({ whole[$0] }), room.width > 0 else { return nil }
        let window = whole.frame(in: .global).origin
        return FirstLightPage(
            screen: whole.size, room: room, words: line.height, isLarge: dynamicTypeSize.isAccessibilitySize,
            header: header.map {
                .init(soles: CGPoint(x: $0.midX - window.x, y: $0.minY - window.y + $0.height * MercSpec.solesShare),
                      visible: $0.height * MercSpec.visibleShare)
            })
    }

    /// On one line where it fits; else a line breaks between sentences.
    private var words: some View {
        ViewThatFits(in: .horizontal) {
            line(tagline).lineLimit(1)
            line(Self.balanced(tagline)).lineLimit(2)
            line(tagline)
        }
    }

    /// The last sentence on a line of its own.
    static func balanced(_ text: String) -> String {
        guard let gap = text.range(of: ". ", options: .backwards) else { return text }
        return text.replacingCharacters(in: gap, with: ".\n")
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(BrandFont.bodyEmphasized)
            .foregroundStyle(BrandColor.text)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, BrandSpacing.md)
    }

    // MARK: What is drawn

    private func scene(_ page: FirstLightPage, in whole: GeometryProxy) -> some View {
        let duration = FirstLight.duration(page.stage)
        return MercFrames(runs: run.isPlaying) {
            let now = run.time(of: duration)
            FirstLightPicture(page: page, time: now) { words }
                .onChange(of: now >= skipLeaves) { _, leaves in
                    guard leaves else { return }
                    run.dawn()
                    withAnimation(.easeOut(duration: 0.16)) { isLeaving = true }
                }
                .onChange(of: now >= duration) { _, isOver in
                    if isOver { run.finish(.played) }
                }
        }
        .frame(width: whole.size.width, height: whole.size.height, alignment: .topLeading)
        .clipped()
        .allowsHitTesting(false)
        #if DEBUG
        .overlay(alignment: .topLeading) {
            if MercDebug.probe {
                Color.clear.frame(width: 2, height: 2)
                    .accessibilityElement()
                    .accessibilityIdentifier("firstLight.header")
                    .accessibilityValue(page.stage.header == nil ? "none" : "\(Int(page.stage.header?.visible ?? 0))")
            }
        }
        #endif
    }

    /// Skip is white like the other words, so on a white page it goes with the
    /// night; on a dark one it stays until the page is there.
    private var skipLeaves: TimeInterval { look == .white ? 7.15 : 7.75 }

    private var skip: some View {
        Button {
            run.finish(.skipped)
        } label: {
            Text("Skip")
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
                .padding(.horizontal, BrandSpacing.md)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isLeaving ? 0.02 : 1)
        .padding(.trailing, BrandSpacing.xs)
        .accessibilityIdentifier("firstLight.skip")
        .brandLook(.night)
    }
}

/// The stage and the lettering that goes on it, worked out when the page is
/// laid out and not again.
struct FirstLightPage {
    let stage: FirstLightStage
    let wordmark: FirstLightWordmark
    /// How tall the tagline is.
    let words: CGFloat

    /// `room`: the screen without its bars. `isLarge`: at the accessibility
    /// sizes Skip is taller too.
    init(screen: CGSize, room: CGRect, words: CGFloat, isLarge: Bool = false, header: FirstLightStage.Header?) {
        let skip: CGFloat = isLarge ? 36 : 0
        let s = FirstLightStage.scale(in: room.size, words: words, skip: skip)
        wordmark = FirstLightWordmark(fontSize: FirstLightStage.lettering * s)
        let dot = wordmark.dot.boundingRect
        stage = FirstLightStage(
            screen: screen, room: room, words: words, skip: skip,
            dot: CGPoint(x: FirstLightStage.reference.width / 2 + (dot.midX - wordmark.size.width / 2) / s,
                         y: FirstLightStage.baseline + (dot.midY - wordmark.size.height) / s),
            header: header)
        self.words = words
    }

    /// The corner of the lettering.
    var letters: CGPoint {
        let p = stage.point(FirstLightStage.reference.width / 2, FirstLightStage.baseline)
        return CGPoint(x: p.x - wordmark.size.width / 2, y: p.y - wordmark.size.height)
    }
}

/// One frame, drawn.
struct FirstLightPicture<Words: View>: View {
    let page: FirstLightPage
    let time: TimeInterval
    @ViewBuilder let words: Words
    @Environment(\.brandLook) private var look

    var body: some View {
        let stage = page.stage, frame = FirstLight.frame(time, stage), s = stage.scale
        ZStack(alignment: .topLeading) {
            FirstLightSky(stage: stage, time: time).opacity(frame.scenery > 0 ? 1 : 0)
            // The page's own colour: the night goes into the screen below.
            BrandColor.background.brandLook(look).opacity(frame.scenery > 0 ? 1 - frame.scenery : frame.cover)
            FirstLightAir(stage: stage).equatable().opacity(frame.air)
            // The light is the dot: the i has no other.
            page.wordmark.letters.fill(BrandColor.text)
                .frame(width: page.wordmark.size.width, height: page.wordmark.size.height, alignment: .topLeading)
                .offset(x: page.letters.x, y: page.letters.y + frame.wordmarkDrop * s)
                .opacity(frame.wordmark)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(FirstLightWordmark.text)
            words
                .frame(width: stage.size.width, height: page.words, alignment: .top)
                .offset(y: stage.point(0, FirstLightStage.words).y + frame.taglineDrop * s)
                .opacity(frame.tagline)
            FirstLightCast(layer: .behindMerc, stage: stage, frame: frame)
            if let merc = frame.merc { FirstLightMerc(figure: merc, drawn: 260 * s) }
            FirstLightCast(layer: .inFront, stage: stage, frame: frame)
            if look == .white, time < 1 { FirstLightDusk(time: time).brandLook(look) }
        }
        .frame(width: stage.size.width, height: stage.size.height, alignment: .topLeading)
        // A night scene in every look: its words stay light.
        .brandLook(.night)
    }
}

/// The system's launch screen is white: the night comes out of it.
private struct FirstLightDusk: View {
    let time: TimeInterval
    @State private var fade = FirstLightFade()

    var body: some View {
        BrandColor.background.opacity(fade.white(at: time))
    }
}

/// Counted from the second frame that is drawn: building the first one can
/// take as long as the whole fade, and white would cut to night.
@MainActor
final class FirstLightFade {
    static let length: TimeInterval = 0.3
    private var first: TimeInterval?
    private var start: TimeInterval?

    func white(at time: TimeInterval) -> Double {
        guard let first else {
            first = time
            return max(0, 1 - time / Self.length)
        }
        // A picture of a later moment, not a showing.
        if first > 0.05 { return max(0, 1 - time / Self.length) }
        if start == nil, time > first { start = min(time, 0.6) }
        return min(1, max(0, 1 - (time - (start ?? time)) / Self.length))
    }
}

// MARK: - Every later launch

/// Merc in the app's opening (`OpeningRun`, in AppFeature), which has its own
/// clock: how he holds himself, stretched and squashed about his soles. Where
/// he is on the way down is the opening's.
public struct OpeningMerc: View {
    private let size: CGFloat
    private let time: TimeInterval
    private let lands: TimeInterval
    private let waves: TimeInterval?
    private let tall: CGFloat

    /// - Parameters:
    ///   - size: his art box's height.
    ///   - time: the opening's, in seconds.
    ///   - lands: when his feet touch the floor.
    ///   - waves: when he waves, or nil if he doesn't.
    ///   - tall: his height as a share of itself.
    public init(size: CGFloat, time: TimeInterval, lands: TimeInterval, waves: TimeInterval?, tall: CGFloat) {
        self.size = size
        self.time = time
        self.lands = lands
        self.waves = waves
        self.tall = tall
    }

    public var body: some View {
        Merc(state: .idle, size: size, rig: rig)
            .scaleEffect(x: 1 / tall.squareRoot(), y: tall, anchor: UnitPoint(x: 0.5, y: MercSpec.solesShare))
            // Violet on violet: the light edge the handoffs give him.
            .compositingGroup()
            .shadow(color: CastRim.color(1), radius: CastRim.radius(height: size))
            // As one, so he can fade: his layers don't show through each other.
            .compositingGroup()
            .accessibilityHidden(true)
    }

    private var rig: MercRig {
        typealias C = HandoffCurve
        let l = time - lands
        var r = MercActing.stand(time)
        r = .mix(r, MercActing.land(time), C.out(C.part(l, -0.02, 0.04)) * (1 - C.ramp(l, 0.08, 0.25)))
        r = .mix(r, MercActing.dropIn(time), 1 - C.out(C.part(l, 0, 0.07)))
        r.wings += C.wobble(l, 18, beats: 3, drag: 8)
        if let waves {
            let w = time - waves
            r = .mix(r, MercActing.wave(w), C.pulse(w, -0.05, 0.08, 0.2, 0.33))
        }
        r.shadowOpacity = 0
        return r
    }
}

public extension View {
    /// Says where Merc's place on this view's `mercStage` is, in global
    /// coordinates: the opening goes back into him there.
    func mercHome(_ found: @escaping (CGRect) -> Void) -> some View {
        backgroundPreferenceValue(MercSpotKey.self) { marks in
            GeometryReader { page in
                let origin = page.frame(in: .global).origin
                let place = marks.spots[.home].map { page[$0].offsetBy(dx: origin.x, dy: origin.y) }
                Color.clear.onChange(of: place, initial: true) { if let place { found(place) } }
            }
            .accessibilityHidden(true)
        }
    }
}

/// The opening's title, set once: each letter then comes by itself.
public struct OpeningTitle: Equatable, Sendable {
    let lettering: HandoffLettering

    /// One line, set smaller where `width` is too narrow for `size`.
    public init(_ text: String, size: CGFloat, width: CGFloat) {
        lettering = HandoffLettering(text, .init(size: size, weight: HandoffLettering.Style.medium, tracking: -0.04, smallest: 0.1),
                                     width: width, by: .letters)
    }

    public var size: CGSize { lettering.size }
    public var count: Int { lettering.pieces.count }
    /// The letters' ink, in the title's own box.
    public var ink: CGRect { lettering.pieces.reduce(CGRect.null) { $0.union($1.box) } }
}

public struct OpeningTitleView: View {
    private let title: OpeningTitle
    private let color: Color
    private let letter: (Int) -> (opacity: Double, drop: CGFloat)

    public init(_ title: OpeningTitle, color: Color, letter: @escaping (Int) -> (opacity: Double, drop: CGFloat)) {
        self.title = title
        self.color = color
        self.letter = letter
    }

    public var body: some View {
        Canvas { context, _ in
            for (i, piece) in title.lettering.pieces.enumerated() {
                let state = letter(i)
                guard state.opacity > 0.001 else { continue }
                var c = context
                c.opacity = state.opacity
                c.translateBy(x: piece.middle.x, y: piece.middle.y + state.drop)
                c.fill(piece.outline, with: .color(color))
            }
        }
        // Room for a letter that is still under its place.
        .frame(width: title.size.width, height: title.size.height + 12, alignment: .top)
        .accessibilityHidden(true)
    }
}
