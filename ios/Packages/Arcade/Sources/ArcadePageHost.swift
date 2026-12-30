#if os(iOS)
import SwiftUI
import WebKit

/// The one web view of a visit in the white look, whichever games it opens.
/// It is in the window only around a game: a page out of the window counts as
/// hidden and stops drawing, which nothing else on iOS makes it do.
@MainActor
final class ArcadePageHost {
    private let session: ArcadeSession
    private let onFinish: (ArcadeResult) -> Void
    private var web: WKWebView?
    private var link: ArcadeWebView.Coordinator?
    private weak var slot: ArcadeSlot?

    /// Makes nothing yet: SwiftUI runs this again whenever it builds the screen.
    init(session: ArcadeSession, onFinish: @escaping (ArcadeResult) -> Void) {
        self.session = session
        self.onFinish = onFinish
    }

    /// Makes the page and loads it: at the menu out of sight, so that the
    /// first game opens fast.
    func prepare() {
        guard web == nil else { return }
        // Back after `close`: this is a new page.
        if !session.needsLoad { session.restart() }
        let link = ArcadeWebView.Coordinator(session: session, onFinish: onFinish)
        link.onEvent = { [weak self] in self?.follow($0) }
        let web = ArcadeWebView.makePage(for: link, margin: .clear) {
            FramedPageView(frame: CGRect(x: 0, y: 0, width: 360, height: 640), configuration: $0)
        }
        link.attach(web)
        self.link = link
        self.web = web
        slot?.hold(web)
        #if DEBUG
        // `-ArcadeState loading` and `failed`, for photographs.
        if let state = UserDefaults.standard.string(forKey: "ArcadeState") {
            _ = session.beginLoad()
            if state == "failed" { session.fail() }
            return
        }
        #endif
        link.load()
    }

    /// The game's picture has landed: its page may start.
    func open() {
        prepare()
        session.landed()
        if session.needsLoad { retry() } else { openIfAsked() }
    }

    /// Again, after it failed. In a new web view: to a page that is still
    /// there, its own file at another game is only a jump within the page.
    func retry() {
        close()
        prepare()
    }

    /// Lets go of the page. `prepare` may follow.
    func close() {
        guard let web else { return }
        link?.detach(web)
        web.removeFromSuperview()
        self.web = nil
        link = nil
    }

    private func follow(_ event: ArcadeEvent) {
        if case .opened(let game) = event {
            if game == nil {
                // Its hidden menu mustn't hear a hardware keyboard.
                web?.endEditing(true)
            } else {
                web?.becomeFirstResponder()
                // Opened under Control Center or a call: the run waits.
                if UIApplication.shared.applicationState != .active { link?.pause() }
            }
        }
        openIfAsked()
    }

    /// Only in the window: a page opened out of it would start hidden.
    private func openIfAsked() {
        guard let web, web.window != nil, let link, let game = session.gameToOpen() else { return }
        web.evaluateJavaScript(Self.opens(game)) { [weak self, weak link] _, error in
            // The page is gone. (Not if a new one is already on its way.)
            guard error != nil, let self, let link, link === self.link, self.session.load != .loading else { return }
            self.retry()
        }
    }

    /// A key from the app counts as the student's, so the page turns its sound
    /// on. At its menu `a` does nothing else; in a game it would be an answer.
    private static func opens(_ game: ArcadeGame) -> String {
        """
        if(document.documentElement.classList.contains('app-menu'))document.dispatchEvent(new KeyboardEvent('keydown',{key:'a'}));
        window.MercuriusArcade.open('\(game.rawValue)')
        """
    }

    // MARK: Lending the web view

    fileprivate func lend(to slot: ArcadeSlot) {
        self.slot = slot
        slot.onWindow = { [weak self] in self?.openIfAsked() }
        if let web { slot.hold(web) }
    }

    /// SwiftUI may make the next stage before it drops this one, so only if
    /// the page is still here.
    fileprivate func takeBack(from slot: ArcadeSlot) {
        if self.slot === slot { self.slot = nil }
        if let web, web.superview === slot { web.removeFromSuperview() }
    }
}

/// Where a game plays: the host's web view, for as long as this is on screen.
struct ArcadeStage: View {
    let page: ArcadePageHost

    var body: some View {
        // As one picture: SwiftUI fades a web view layer by layer, and the
        // dark ones under the game would show on its way in.
        ArcadeLoan(page: page).compositingGroup()
    }
}

private struct ArcadeLoan: UIViewRepresentable {
    let page: ArcadePageHost

    func makeCoordinator() -> ArcadePageHost { page }

    func makeUIView(context: Context) -> ArcadeSlot {
        let slot = ArcadeSlot()
        page.lend(to: slot)
        return slot
    }

    func updateUIView(_ slot: ArcadeSlot, context: Context) {}

    static func dismantleUIView(_ slot: ArcadeSlot, coordinator: ArcadePageHost) { coordinator.takeBack(from: slot) }
}

fileprivate final class ArcadeSlot: UIView {
    var onWindow: () -> Void = {}

    func hold(_ page: UIView) {
        page.frame = bounds
        addSubview(page)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for page in subviews { page.frame = bounds }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onWindow() }
    }
}

/// Its frame lies inside the safe area already: an inset would shrink the
/// page's stage a second time (CSS `env()`).
private final class FramedPageView: WKWebView {
    override var safeAreaInsets: UIEdgeInsets { .zero }
}
#endif
