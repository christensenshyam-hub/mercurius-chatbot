#if os(iOS)
import DesignSystem
import SwiftUI

/// The Arcade on white: the menu is the app's own, and a game plays in a
/// frame on its own colour. One web view for the visit.
struct WhiteArcade: View {
    private let doneLabel: String
    private let onDone: () -> Void
    @State private var session: ArcadeSession
    @State private var page: ArcadePageHost
    /// The student's sound choices, kept for the next visit.
    @AppStorage(ArcadeScreen.mutedKey) private var isMuted = false
    @AppStorage(ArcadeScreen.musicOffKey) private var isMusicOff = false
    @Environment(\.dynamicTypeSize) private var textSize

    init(startingAt game: ArcadeGame?, sections: ArcadeSections?, doneLabel: String,
         onFinish: @escaping (ArcadeResult) -> Void, onDone: @escaping () -> Void) {
        self.doneLabel = doneLabel
        self.onDone = onDone
        let defaults = UserDefaults.standard
        let session = ArcadeSession(start: game, sections: sections, menu: .native,
                                    isMuted: defaults.bool(forKey: ArcadeScreen.mutedKey),
                                    playsMusic: !defaults.bool(forKey: ArcadeScreen.musicOffKey))
        _session = State(initialValue: session)
        _page = State(initialValue: ArcadePageHost(session: session, onFinish: onFinish))
    }

    var body: some View {
        ArcadeVisit(session: session, page: page, doneLabel: doneLabel, menuTextSize: textSize, onDone: onDone)
            // The game's page itself never grows with the text, and its
            // frame needs the room. The menu does.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .onChange(of: session.isMuted) { _, muted in isMuted = muted }
            .onChange(of: session.playsMusic) { _, music in isMusicOff = !music }
            .accessibilityAction(.escape, onDone)
            .brandLook(.white)
            .preferredColorScheme(.light)
            // Merc's place, whichever chat it was opened over.
            .brandScreen(.merc)
    }
}

/// The menu and the game in the same place, and the way between them: the
/// card's picture grows into the frame, and the live game comes in over it.
private struct ArcadeVisit: View {
    enum Phase { case menu, leaving, game, returning }

    let session: ArcadeSession
    let page: ArcadePageHost
    let doneLabel: String
    let menuTextSize: DynamicTypeSize
    let onDone: () -> Void

    @State private var phase: Phase
    /// The game whose frame is on the screen.
    @State private var shown: ArcadeGame?
    /// The one clock of the way there and back: 0 on the card, 1 in the frame.
    @State private var growth: Double
    @State private var hasWords: Bool
    /// The picture is in its place, so the game may start behind it.
    @State private var hasLanded: Bool
    /// The page cuts to nothing on the way back, so the picture fades in.
    @State private var hasPicture = true
    @State private var isMenuFaded = false
    /// For the plain fade that stands in for the growing.
    @State private var frameOpacity = 1.0
    /// Tapped while the last game was still on its way back.
    @State private var next: ArcadeGame?
    @State private var last: ArcadeGame?
    /// One for every frame, and one for every way there or back.
    @State private var frameID = 0
    @State private var trip = 0
    /// It has been loading for a second.
    @State private var isSlow = false
    @State private var merc = MercMotion(isOffstage: true)
    @AccessibilityFocusState private var focus: ArcadeFocus?

    @ScaledMetric(relativeTo: .title2) private var nameLine: CGFloat = 24 * 1.25
    @ScaledMetric(relativeTo: .callout) private var line: CGFloat = 16 * 1.25
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    init(session: ArcadeSession, page: ArcadePageHost, doneLabel: String, menuTextSize: DynamicTypeSize, onDone: @escaping () -> Void) {
        self.session = session
        self.page = page
        self.doneLabel = doneLabel
        self.menuTextSize = menuTextSize
        self.onDone = onDone
        // From a lesson the picture is in the frame already, and the system's
        // cover brings both.
        let start = session.start
        _phase = State(initialValue: start == nil ? .menu : .game)
        _shown = State(initialValue: start)
        _growth = State(initialValue: start == nil ? 0 : 1)
        _hasWords = State(initialValue: start != nil)
        _hasLanded = State(initialValue: start != nil)
    }

    private var header: CGFloat { max(44, nameLine.rounded(.up)) }
    /// No growing: for Reduce Motion, and for VoiceOver, which would wait for
    /// a picture it can't see.
    private var isCalm: Bool { reduceMotion || voiceOver }

    var body: some View {
        GeometryReader { window in
            let size = window.size
            let isWide = size.width > size.height && size.width >= 700
            let fit = ArcadeFrameLayout.fit(in: size, header: header, line: line, pixel: 1 / max(displayScale, 1))
            let gameColumn = size.width > 500 ? max(fit.stage.width, 360) : size.width - 32
            let menuColumn = min(size.width, ArcadeMenuView.width(isWide: isWide)) - 32
            ZStack(alignment: .top) {
                BrandColor.background.ignoresSafeArea()
                menu(isWide: isWide)
                    .overlayPreferenceValue(ArcadeCardFrames.self) { cards in
                        GeometryReader { space in
                            if let shown {
                                frame(of: shown, fit: fit, column: gameColumn, card: isCalm ? nil : cards[shown].map { space[$0] })
                                    .id(frameID)
                                    // As one picture, or the dark stage would
                                    // show through what is on it.
                                    .compositingGroup()
                                    .opacity(frameOpacity)
                                    // Not `accessibilityHidden` as well: around a
                                    // web view, even its `false` takes the page's
                                    // buttons from VoiceOver.
                                    .allowsHitTesting(phase != .returning)
                            }
                        }
                    }
                done(isAtGame: growth > 0.5 && frameOpacity > 0.5)
                    .padding(.trailing, 2)
                    .frame(width: growth > 0.5 && frameOpacity > 0.5 ? gameColumn : menuColumn, alignment: .trailing)
                    .padding(.top, ArcadeFrameLayout.top)
                    // Above both, so by its place it would be read last.
                    .accessibilitySortPriority(1)
            }
        }
        .accessibilityElement(children: .contain)
        .onAppear {
            page.prepare()
            if hasLanded { page.open() }
        }
        .onDisappear { page.close() }
        .onChange(of: session.place) { _, place in
            if place == .menu, shown != nil { comeBack() }
        }
        .task(id: trip) {
            switch phase {
            case .leaving: await leave()
            case .returning: await land()
            case .menu, .game: break
            }
        }
        .task(id: isWaiting) {
            isSlow = false
            guard isWaiting else { return }
            try? await Task.sleep(for: .seconds(1))
            isSlow = !Task.isCancelled
        }
    }

    private func menu(isWide: Bool) -> some View {
        ZStack {
            // Out of the tree under a game, so that nothing in it moves.
            if phase != .game {
                ArcadeMenuView(merc: merc, best: session.best, away: isCalm ? nil : shown, last: last, isWide: isWide,
                               doneHeight: header, arrives: last == nil, focus: $focus, choose: choose)
                    .dynamicTypeSize(menuTextSize)
                    .opacity(isMenuFaded ? 0 : 1)
                    .allowsHitTesting(phase != .leaving)
                    .accessibilityHidden(phase == .leaving)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func frame(of game: ArcadeGame, fit: (stage: CGRect, showsLine: Bool), column: CGFloat, card: CGRect?) -> some View {
        ArcadeGameFrame(game: game, showing: showing, stage: fit.stage, showsLine: fit.showsLine, header: header, column: column,
                        growth: growth, card: card,
                        cardCrop: menuTextSize.isAccessibilitySize ? game.squareCrop : game.cardCrop,
                        hasPicture: hasPicture, hasWords: hasWords, focus: $focus, retry: page.retry) {
            ArcadeStage(page: page)
        }
    }

    private var isWaiting: Bool { phase == .game && session.load != .failed && !session.isGameOpen }

    private var showing: ArcadeShowing {
        guard hasLanded, phase != .returning else { return .picture }
        if session.load == .failed { return .failure }
        if session.isGameOpen { return .game }
        return isSlow ? .spinner : .picture
    }

    private func done(isAtGame: Bool) -> some View {
        Button(action: onDone) {
            ArcadeDoneLabel(edge: isAtGame ? shown?.look.ink(increasedContrast: contrast == .increased) : nil)
        }
        .buttonStyle(BrandPressStyle())
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel(doneLabel)
        .accessibilityIdentifier("arcade.done")
    }

    // MARK: There and back

    private func choose(_ game: ArcadeGame) {
        switch phase {
        case .menu: start(game)
        case .returning: next = game
        case .leaving, .game: break
        }
    }

    private func start(_ game: ArcadeGame) {
        session.choose(game)
        guard session.place == .game(game) else { return }
        shown = game
        phase = .leaving
        hasLanded = false
        hasPicture = true
        growth = isCalm ? 1 : 0
        hasWords = isCalm
        frameOpacity = isCalm ? 0 : 1
        frameID += 1
        trip += 1
    }

    /// Once the frame is in the window, with the picture still on its card.
    private func leave() async {
        if isCalm {
            withAnimation(Motion.fade) { frameOpacity = 1 }
            try? await Task.sleep(for: .seconds(0.2))
        } else {
            withAnimation(.spring(response: 0.605, dampingFraction: 0.82)) { growth = 1 }
            withAnimation(.easeOut(duration: 0.3)) { isMenuFaded = true }
            withAnimation(.easeInOut(duration: 0.25).delay(0.2)) { hasWords = true }
            try? await Task.sleep(for: .seconds(0.6))
        }
        guard !Task.isCancelled, phase == .leaving else { return }
        hasLanded = true
        // Not before: a game's clock must not run behind the picture.
        page.open()
        phase = .game
        last = shown
        if voiceOver { focus = .name }
    }

    /// The page has already hidden itself.
    private func comeBack() {
        last = shown
        next = nil
        isMenuFaded = false
        hasPicture = false
        phase = .returning
        trip += 1
    }

    private func land() async {
        if isCalm {
            withAnimation(Motion.fade) { frameOpacity = 0 }
            try? await Task.sleep(for: .seconds(0.2))
        } else {
            withAnimation(.easeOut(duration: 0.12)) { hasPicture = true }
            withAnimation(Motion.gentle) { growth = 0 }
            withAnimation(.easeOut(duration: 0.15)) { hasWords = false }
            // Until the spring is still, or the picture would jump the rest.
            try? await Task.sleep(for: .seconds(0.46))
        }
        guard !Task.isCancelled, phase == .returning else { return }
        shown = nil
        hasLanded = false
        phase = .menu
        if voiceOver, let last { focus = .card(last) }
        if let game = next {
            next = nil
            start(game)
        }
    }
}

/// The way out, in the menu and in a game. `edge`: the game's ink, since the
/// grey one is too faint on its colour.
struct ArcadeDoneLabel: View {
    let edge: Color?

    var body: some View {
        Text("Done")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(BrandColor.text)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(BrandColor.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(edge ?? BrandColor.controlEdge, lineWidth: 1))
            .contentShape(Capsule())
    }
}
#endif
