import SwiftUI
import DesignSystem

/// The Duolingo-style branded launch moment shown while `RootView` bootstraps
/// (session resolve + SwiftData spin-up): Merc hovers mid-screen under the
/// wordmark while an indeterminate bar sweeps and a rotating AI-literacy tip
/// gives the wait a purpose. `RootView` holds this screen for a minimum beat
/// even when bootstrap is instant, so it reads as an intentional welcome
/// rather than a flash.
///
/// Motion (the hover, the sweep) is fully disabled under Reduce Motion — the
/// screen renders settled with a static track. VoiceOver reads one combined
/// "Loading Mercurius" element plus the tip.
///
/// In the white look nothing on it moves: most launches have the opening
/// instead (`OpeningView`), and this is for the others.
struct MercLaunchScreen: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    /// Drives the gentle hover float (autoreversing).
    @State private var float = false
    /// Drives the indeterminate sweep across the progress track.
    @State private var sweep = false
    /// One tip per launch, there from the first layout: it came in on appear,
    /// and at the large text sizes Merc slid up through the title after it.
    @State private var tip: String

    /// `tip`: the one the opening showed, where this page takes over from it.
    init(tip: String? = nil) {
        _tip = State(initialValue: tip ?? Self.randomTip())
    }

    static func randomTip() -> String { tips.randomElement() ?? "" }

    static let tips = [
        "AI can sound confident and still be wrong. Check big claims.",
        "The better your question, the better the answer.",
        "LLMs predict words. Understanding them is your job.",
        "Ask AI to show its reasoning, not just its answer.",
        "Merc is named for Mercury, the messenger god.",
    ]

    /// What VoiceOver says for the whole page.
    static func label(_ tip: String) -> String { "Loading Mercurius. \(tip)" }

    var body: some View {
        page
        // .combine: one focusable element whose label VoiceOver reliably
        // reads (a .contain container's label is only unreliable group
        // context, and would double-speak the tip).
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.label(tip))
    }

    @ViewBuilder private var page: some View {
        #if os(iOS)
        if look == .white { whitePage } else { classicPage }
        #else
        classicPage
        #endif
    }

    #if os(iOS)
    private var whitePage: some View {
        ZStack {
            BrandColor.background.ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                MercMascot(.idle, size: 170, emphasis: .softGlow, idleLife: false)
                    .accessibilityHidden(true)

                Text("Mercurius AI")
                    .brandType(.screenTitle)
                    .foregroundStyle(BrandColor.text)
                    .padding(.top, BrandSpacing.lg)

                Spacer()

                VStack(spacing: BrandSpacing.md) {
                    // Part filled: it says that something is being done.
                    Capsule().fill(BrandColor.surfaceElevated)
                        .overlay(alignment: .leading) { Capsule().fill(BrandColor.accent).frame(width: 70) }
                        .frame(width: 200, height: 6)
                        .accessibilityHidden(true)

                    Text(tip)
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.label)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, BrandSpacing.xl)
                }
                .padding(.bottom, BrandSpacing.xxl)
            }
        }
    }
    #endif

    private var classicPage: some View {
        ZStack {
            BrandColor.background.ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                // Merc hovers on his wings — the launch mascot beat. Under
                // Reduce Motion the offset is 0 (a neutral rest pose), never
                // the +8 bottom extreme of the (disabled) hover arc.
                MercMascot(.idle, size: 170, emphasis: .softGlow)
                    .offset(y: reduceMotion ? 0 : (float ? -10 : 8))
                    .geometryGroup()
                    .accessibilityHidden(true)

                Text("Mercurius AI")
                    .font(.system(.title, design: .rounded).weight(.heavy))
                    .foregroundStyle(BrandColor.text)
                    .padding(.top, BrandSpacing.lg)

                Spacer()

                VStack(spacing: BrandSpacing.md) {
                    progressTrack

                    Text(tip)
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, BrandSpacing.xl)
                }
                .padding(.bottom, BrandSpacing.xxl)
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.35).repeatForever(autoreverses: true)) { float = true }
            // Scope the repeatForever to THIS state change. A persistent
            // `.animation(value:)` modifier on the capsule lets ancestor
            // layout shifts (the launch zoom settling, the crossfade to
            // Home) ride the repeat curve too — the capsule visibly tears
            // out of the track and glides back ("spills out of the bar").
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                sweep = true
            }
        }
    }

    /// A thin indeterminate loader: a gradient segment sweeping across a
    /// muted track. Static (partial fill) under Reduce Motion so the screen
    /// still reads as "loading" without the motion.
    private var progressTrack: some View {
        GeometryReader { geo in
            let segment = geo.size.width * 0.35
            ZStack(alignment: .leading) {
                Capsule().fill(BrandColor.surfaceElevated)
                Capsule()
                    .fill(BrandGradient.mercHorizontal)
                    .frame(width: segment)
                    .offset(x: sweep ? geo.size.width - segment : 0)
                    // Animated via `withAnimation` at onAppear — see there
                    // for why a persistent .animation modifier is wrong.
            }
        }
        .frame(width: 200, height: 6)
        .clipShape(Capsule())
        // Isolate the subtree's geometry: outer movement is applied to the
        // finished track as a unit, so in-flight sweep frames can never be
        // composed against a moved ancestor.
        .geometryGroup()
        .accessibilityHidden(true)
    }
}

#if os(iOS)
/// The opening of every launch that isn't the first (`OpeningPolicy`): violet
/// floods the white page, Merc drops into it, the title comes letter by letter,
/// and the violet goes back into him with the page already there. Over the
/// loading page and then over the app; a tap goes through it.
struct OpeningView: View {
    let run: OpeningRun
    let tip: String

    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 44

    var body: some View {
        GeometryReader { geo in
            let bars = geo.safeAreaInsets
            let stage = OpeningStage(size: CGSize(width: geo.size.width + bars.leading + bars.trailing,
                                                  height: geo.size.height + bars.top + bars.bottom))
            let title = OpeningTitle("Mercurius AI", size: titleSize, width: stage.size.width - 2 * BrandSpacing.xl)
            TimelineView(.animation(paused: run.isAtRest)) { _ in
                let moment = run.moment()
                picture(OpeningFrame(moment, stage), stage, title, bottom: bars.bottom)
                    .onChange(of: moment, initial: true) { _, moment in run.note(moment) }
            }
            .frame(width: stage.size.width, height: stage.size.height)
            .offset(x: -bars.leading, y: -bars.top)
        }
        // The page that comes up under it brings its own animation.
        .transaction { $0.animation = nil }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MercLaunchScreen.label(tip))
        .accessibilityHidden(run.isLeaving)
        .task { await run.watch() }
    }

    private func picture(_ frame: OpeningFrame, _ stage: OpeningStage, _ title: OpeningTitle, bottom: CGFloat) -> some View {
        let flood = BrandFlood(.merc, increasedContrast: contrast == .increased)
        return ZStack {
            BrandColor.background.opacity(frame.page)
            words(BrandColor.text, stage, bottom).opacity(frame.tip)
            Circle()
                .fill(flood.style(center: .center, radius: stage.radius(flood)))
                .frame(width: frame.flood * 2, height: frame.flood * 2)
                .position(frame.floodAt)
            words(flood.text, stage, bottom)
                .opacity(frame.tipOnFlood)
                .mask { Circle().frame(width: frame.flood * 2, height: frame.flood * 2).position(frame.floodAt) }
            merc(frame, stage)
            OpeningTitleView(title, color: flood.text, letter: frame.letter)
                .position(x: stage.middle.x, y: stage.titleTop + title.size.height / 2 + 6)
        }
    }

    private func words(_ color: Color, _ stage: OpeningStage, _ bottom: CGFloat) -> some View {
        Text(tip)
            .font(BrandFont.caption)
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, BrandSpacing.xl)
            .padding(.bottom, bottom + BrandSpacing.xxl)
            .frame(width: stage.size.width, height: stage.size.height, alignment: .bottom)
    }

    @ViewBuilder private func merc(_ frame: OpeningFrame, _ stage: OpeningStage) -> some View {
        if frame.mercTime >= OpeningFrame.Cue.drops, frame.shown > 0 {
            // His shadow is on the floor before he is.
            let floor = stage.merc * 0.59
            let near = 1 - min(frame.mercRise / stage.merc, 1)
            Ellipse()
                .fill(RadialGradient(colors: [.black.opacity(0.3), .black.opacity(0)], center: .center, startRadius: 0, endRadius: 0.5 * floor))
                .frame(width: floor, height: floor)
                .scaleEffect(y: 0.14)
                .opacity(near * frame.shown)
                .position(x: stage.middle.x, y: stage.soles)
            OpeningMerc(size: stage.merc, time: frame.mercTime, lands: OpeningFrame.Cue.touches,
                        waves: run.waves ? OpeningFrame.Cue.waves : nil, tall: frame.mercTall)
                .opacity(frame.shown)
                .position(x: stage.middle.x, y: stage.middle.y - frame.mercRise)
        }
    }
}
#endif

#if DEBUG
#Preview("Launch — light") {
    MercLaunchScreen().preferredColorScheme(.light)
}

#Preview("Launch — dark") {
    MercLaunchScreen().preferredColorScheme(.dark)
}
#endif
