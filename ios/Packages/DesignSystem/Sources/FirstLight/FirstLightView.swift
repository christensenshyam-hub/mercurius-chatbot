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
        }
        .frame(width: stage.size.width, height: stage.size.height, alignment: .topLeading)
        // A night scene in every look: its words stay light.
        .brandLook(.night)
    }
}
