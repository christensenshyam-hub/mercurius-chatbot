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
    @State private var isLeaving = false

    /// `header`: Merc's art box on the screen below, or nil if he isn't on it.
    public init(_ run: FirstLightRun, tagline: String, header: CGRect?) {
        self.run = run
        self.tagline = tagline
        self.header = header
    }

    public var body: some View {
        GeometryReader { screen in
            let wordmark = FirstLightWordmark.fitted(to: screen.size)
            page(wordmark, in: screen.size)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlayPreferenceValue(PlacesKey.self) { places in
                    GeometryReader { whole in
                        if let stage = stage(places, wordmark, in: whole) {
                            scene(stage, wordmark, places, in: whole)
                        }
                    }
                    .ignoresSafeArea()
                }
        }
        .contentShape(Rectangle())
        .overlay(alignment: .topTrailing) { skip }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("firstLight")
    }

    // MARK: Where things are

    private struct Places {
        var merc: Anchor<CGRect>?
        var wordmark: Anchor<CGRect>?
        var tagline: Anchor<CGRect>?
    }

    private struct PlacesKey: PreferenceKey {
        static let defaultValue = Places()
        static func reduce(value: inout Places, nextValue: () -> Places) {
            let next = nextValue()
            value.merc = next.merc ?? value.merc
            value.wordmark = next.wordmark ?? value.wordmark
            value.tagline = next.tagline ?? value.tagline
        }
    }

    /// The room for each part, drawn by nobody: the scene draws at the places
    /// it takes. Merc gives way to the words, never the other way round.
    private func page(_ wordmark: FirstLightWordmark, in room: CGSize) -> some View {
        let standing = min(room.width / FirstLightStage.reference.width, room.height / 760, 1.35) * FirstLightStage.standing
        return VStack(spacing: 0) {
            Color.clear
                .frame(minHeight: standing * 0.5, maxHeight: standing)
                .anchorPreference(key: PlacesKey.self, value: .bounds) { Places(merc: $0) }
            Color.clear
                .frame(width: wordmark.size.width, height: wordmark.size.height)
                .padding(.top, standing * 0.11)
                .anchorPreference(key: PlacesKey.self, value: .bounds) { Places(wordmark: $0) }
            // As wide as the page both here and where it is drawn: in a frame
            // of its own exact width it can round down and break again.
            words
                .frame(maxWidth: .infinity)
                .padding(.top, standing * 0.07)
                .hidden()
                .anchorPreference(key: PlacesKey.self, value: .bounds) { Places(tagline: $0) }
                .layoutPriority(1)
        }
        // Clear of Skip, and of the horizon.
        .padding(.top, 52)
        .padding(.bottom, dynamicTypeSize.isAccessibilitySize ? BrandSpacing.md : room.height * 0.17)
        .accessibilityHidden(true)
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

    private func stage(_ places: Places, _ wordmark: FirstLightWordmark, in whole: GeometryProxy) -> FirstLightStage? {
        guard let merc = places.merc.map({ whole[$0] }), let letters = places.wordmark.map({ whole[$0] }) else { return nil }
        // The mark sits on the lower edge of its padded place.
        let origin = CGPoint(x: letters.midX - wordmark.size.width / 2, y: letters.maxY - wordmark.size.height)
        let window = whole.frame(in: .global).origin
        return FirstLightStage(
            size: whole.size,
            stand: CGPoint(x: merc.midX, y: merc.maxY),
            height: merc.height,
            dot: wordmark.dot.boundingRect.offsetBy(dx: origin.x, dy: origin.y),
            header: header.map {
                .init(soles: CGPoint(x: $0.midX - window.x, y: $0.minY - window.y + $0.height * MercSpec.solesShare),
                      visible: $0.height * MercSpec.visibleShare)
            })
    }

    // MARK: What is drawn

    private func scene(_ stage: FirstLightStage, _ wordmark: FirstLightWordmark, _ places: Places,
                       in whole: GeometryProxy) -> some View {
        let duration = FirstLight.duration(stage)
        let letters = places.wordmark.map { whole[$0] } ?? .zero
        let line = places.tagline.map { whole[$0] } ?? .zero
        let origin = CGPoint(x: letters.midX - wordmark.size.width / 2, y: letters.maxY - wordmark.size.height)
        return MercFrames(runs: run.isPlaying) {
            let now = run.time(of: duration)
            let frame = FirstLight.frame(now, stage)
            ZStack(alignment: .topLeading) {
                FirstLightSky(stage: stage).equatable().opacity(frame.sky)
                FirstLightSunrise(stage: stage).equatable().opacity(frame.sky * frame.sunrise)
                lettering(frame, wordmark).offset(x: origin.x, y: origin.y)
                words
                    .frame(width: line.width, height: line.height, alignment: .bottom)
                    .offset(x: line.minX, y: line.minY)
                    .opacity(frame.tagline)
                // Its light falls behind him; only the star is in front.
                FirstLightSpark(layer: .light, frame: frame, dot: stage.dot)
                if let merc = frame.merc { FirstLightMerc(figure: merc, drawn: stage.height * 1.1) }
                FirstLightSpark(layer: .star, frame: frame, dot: stage.dot)
            }
            .onChange(of: now >= FirstLight.Cue.leaves) { _, leaves in
                if leaves { withAnimation(.easeOut(duration: 0.25)) { isLeaving = true } }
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
                    .accessibilityValue(stage.header == nil ? "none" : "\(Int(stage.header?.visible ?? 0))")
            }
        }
        #endif
    }

    private func lettering(_ frame: FirstLightFrame, _ wordmark: FirstLightWordmark) -> some View {
        ZStack(alignment: .topLeading) {
            wordmark.letters.fill(BrandColor.text).opacity(frame.wordmark)
            wordmark.dot.fill(MercGold.light).opacity(frame.dot)
        }
        .frame(width: wordmark.size.width, height: wordmark.size.height, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FirstLightWordmark.text)
    }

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
    }
}

extension FirstLightWordmark {
    /// As wide as the reference has it: a little over half the screen.
    static func fitted(to room: CGSize) -> FirstLightWordmark {
        FirstLightWordmark(fontSize: 43 * min(room.width / FirstLightStage.reference.width, room.height / 760, 1.35))
    }
}

/// Merc drawn once, at his largest, and scaled: his size changes on every
/// frame and must not lay him out again.
private struct FirstLightMerc: View {
    let figure: MercFigure
    /// The visible height he is drawn at.
    let drawn: CGFloat

    var body: some View {
        let size = MercSpec.artHeight(visible: drawn)
        Merc(state: .idle, size: size, rig: figure.rig)
            .rotationEffect(.degrees(figure.spin))
            .scaleEffect(figure.height / size)
            // Right before the fade: with anything between the two, his
            // layers show through each other.
            .compositingGroup()
            .opacity(figure.opacity)
            .position(x: figure.x, y: figure.y)
            .accessibilityHidden(true)
    }
}

/// The spark, the taper behind it, and the star it leaves on the i. Also the
/// ground under him: on a night this dark his own shadow doesn't show.
private struct FirstLightSpark: View {
    enum Layer { case light, star }
    let layer: Layer
    let frame: FirstLightFrame
    let dot: CGRect

    var body: some View {
        Canvas { context, _ in
            if layer == .light, let merc = frame.merc { ground(under: merc, in: context) }
            if let spark = frame.spark {
                context.opacity = spark.opacity
                let middle = CGPoint(x: spark.x, y: spark.y)
                if layer == .light {
                    light(at: middle, radius: spark.size * 2.6, in: &context)
                    taper(spark, in: &context)
                } else {
                    star(at: middle, size: spark.size, in: &context)
                }
            }
            if frame.glint > 0.01 {
                context.opacity = frame.glint
                let middle = CGPoint(x: dot.midX, y: dot.midY)
                if layer == .light {
                    light(at: middle, radius: dot.width * 5, in: &context)
                } else {
                    star(at: middle, size: dot.width * (2 + 3.4 * frame.glint), in: &context)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// A pool of violet light, wide while he comes down and tight once he
    /// stands. It stays with the night when he leaves.
    private func ground(under merc: MercFigure, in context: GraphicsContext) {
        let strength = merc.rig.shadowOpacity * frame.sky * merc.opacity
        guard strength > 0.01 else { return }
        var context = context
        let half = merc.height * 0.3 * Double(merc.rig.shadowScale)
        context.translateBy(x: merc.x, y: merc.feet)
        context.scaleBy(x: 1, y: 0.17)
        context.fill(Path(ellipseIn: CGRect(x: -half, y: -half, width: half * 2, height: half * 2)), with: .radialGradient(
            Gradient(colors: [Color(hex: 0x7C5CFF).opacity(0.5 * strength), Color(hex: 0x7C5CFF).opacity(0.2 * strength), Color(hex: 0x7C5CFF).opacity(0)]),
            center: .zero, startRadius: 0, endRadius: half))
    }

    private func star(at p: CGPoint, size: Double, in context: inout GraphicsContext) {
        let box = CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)
        context.fill(SparkleStar().path(in: box), with: .radialGradient(
            Gradient(colors: [.white, MercGold.light, MercGold.base]), center: p, startRadius: 0, endRadius: size / 2))
    }

    /// Falls off like light, so it has no edge.
    private func light(at p: CGPoint, radius: Double, in context: inout GraphicsContext) {
        context.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)),
                     with: .radialGradient(Gradient(stops: [
                        .init(color: MercGold.light.opacity(0.6), location: 0), .init(color: MercGold.light.opacity(0.27), location: 0.22),
                        .init(color: MercGold.light.opacity(0.09), location: 0.5), .init(color: MercGold.light.opacity(0.02), location: 0.78),
                        .init(color: MercGold.light.opacity(0), location: 1)]),
                                           center: p, startRadius: 0, endRadius: radius))
    }

    /// Narrow and clear at its end. Drawn as one shape, so it has no beads.
    private func taper(_ spark: FirstLightFrame.Spark, in context: inout GraphicsContext) {
        let points = spark.trail
        guard points.count > 2, let head = points.first, let tail = points.last,
              hypot(head.x - tail.x, head.y - tail.y) > 3 else { return }
        var left: [CGPoint] = [], right: [CGPoint] = []
        for (i, p) in points.enumerated() {
            let a = points[max(i - 1, 0)], b = points[min(i + 1, points.count - 1)]
            let dx = b.x - a.x, dy = b.y - a.y, far = max(hypot(dx, dy), 0.001)
            let half = spark.size * 0.15 * (1 - Double(i) / Double(points.count - 1))
            left.append(CGPoint(x: p.x - dy / far * half, y: p.y + dx / far * half))
            right.append(CGPoint(x: p.x + dy / far * half, y: p.y - dx / far * half))
        }
        let shape = Path { path in
            path.addLines(left + right.reversed())
            path.closeSubpath()
        }
        context.fill(shape, with: .linearGradient(Gradient(colors: [MercGold.light.opacity(0.9), MercGold.base.opacity(0)]),
                                                  startPoint: head, endPoint: tail))
    }
}

/// Deep navy, a few far stars and the violet planet. Never redrawn.
private struct FirstLightSky: View, Equatable {
    let stage: FirstLightStage

    /// Across, down, and radius; none where the words will be.
    private static let stars: [(Double, Double, Double)] = [
        (0.12, 0.10, 1.1), (0.31, 0.055, 0.8), (0.47, 0.135, 1.0), (0.66, 0.085, 0.8), (0.88, 0.17, 1.2), (0.07, 0.27, 0.8),
        (0.93, 0.33, 0.9), (0.20, 0.36, 0.7), (0.05, 0.47, 1.0), (0.95, 0.52, 0.8), (0.79, 0.24, 0.7), (0.09, 0.66, 0.8),
        (0.92, 0.72, 1.0), (0.55, 0.045, 0.7),
    ]

    var body: some View {
        Canvas { context, size in
            let all = Path(CGRect(origin: .zero, size: size))
            context.fill(all, with: .color(BrandColor.background))
            let planet = stage.planet, sun = stage.sunrise
            context.fill(all, with: .linearGradient(
                Gradient(colors: [Color(hex: 0x4A2A9E).opacity(0), Color(hex: 0x4A2A9E).opacity(0.34)]),
                startPoint: CGPoint(x: 0, y: size.height * 0.5), endPoint: CGPoint(x: 0, y: size.height * 0.95)))
            for star in Self.stars {
                let r = star.2 * stage.scale
                context.fill(Path(ellipseIn: CGRect(x: star.0 * size.width - r, y: star.1 * size.height - r, width: r * 2, height: r * 2)),
                             with: .color(.white.opacity(0.3 + 0.3 * (star.2 - 0.7))))
            }
            let globe = Path(ellipseIn: CGRect(x: planet.center.x - planet.radius, y: planet.center.y - planet.radius,
                                               width: planet.radius * 2, height: planet.radius * 2))
            context.fill(globe, with: .radialGradient(
                Gradient(colors: [Color(hex: 0x5B2BB8), Color(hex: 0x32196F), Color(hex: 0x1A1046)]),
                center: sun, startRadius: 0, endRadius: size.width * 0.95))
            context.stroke(globe, with: .radialGradient(
                Gradient(colors: [Color(hex: 0xB07CFF).opacity(0.9), Color(hex: 0x7C3AED).opacity(0.45), Color(hex: 0x7C3AED).opacity(0.12)]),
                center: sun, startRadius: 0, endRadius: size.width * 1.0), lineWidth: 1.5 * stage.scale)
        }
        .accessibilityHidden(true)
    }
}

/// The sliver of sun on the planet's edge.
private struct FirstLightSunrise: View, Equatable {
    let stage: FirstLightStage

    var body: some View {
        Canvas { context, size in
            let planet = stage.planet, sun = stage.sunrise, s = stage.scale
            let globe = Path(ellipseIn: CGRect(x: planet.center.x - planet.radius, y: planet.center.y - planet.radius,
                                               width: planet.radius * 2, height: planet.radius * 2))
            // Over the edge, never on the ground in front of it.
            var above = context
            above.clip(to: globe, options: .inverse)
            above.translateBy(x: sun.x, y: sun.y)
            above.scaleBy(x: 1.35, y: 0.8)
            above.fill(Path(ellipseIn: CGRect(x: -120 * s, y: -120 * s, width: 240 * s, height: 240 * s)), with: .radialGradient(
                Gradient(stops: [
                    .init(color: Color(hex: 0xFFB37A).opacity(0.36), location: 0), .init(color: Color(hex: 0xE07CB8).opacity(0.2), location: 0.25),
                    .init(color: Color(hex: 0xA94FD8).opacity(0.08), location: 0.55), .init(color: Color(hex: 0x7C3AED).opacity(0), location: 1)]),
                center: .zero, startRadius: 0, endRadius: 120 * s))
            context.stroke(globe, with: .radialGradient(
                Gradient(colors: [Color(hex: 0xFFE3B0), Color(hex: 0xFFAF7A).opacity(0.85), Color(hex: 0xD66BE0).opacity(0.35), .clear]),
                center: sun, startRadius: 0, endRadius: 104 * s), lineWidth: 2.6 * s)
        }
        .accessibilityHidden(true)
    }
}
