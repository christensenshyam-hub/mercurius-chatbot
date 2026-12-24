#if os(iOS)
import SwiftUI
import WebKit

/// The Arcade's page, from the app's bundle. It can read itself and nothing
/// else: no other page, no window, no network, nothing kept.
struct ArcadeWebView: UIViewRepresentable {
    let session: ArcadeSession
    /// Room for the app's own bar, above the page's stage.
    let barHeight: CGFloat
    let onFinish: (ArcadeResult) -> Void

    static let channel = "arcade"

    func makeCoordinator() -> Coordinator { Coordinator(session: session, onFinish: onFinish) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.dataDetectorTypes = []
        configuration.userContentController.add(WeakMessageHandler(context.coordinator), name: Self.channel)

        let view = PageView(frame: .zero, configuration: configuration)
        view.barHeight = barHeight
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = ArcadeScreen.margin
        view.underPageBackgroundColor = ArcadeScreen.margin
        view.allowsLinkPreview = false
        view.allowsBackForwardNavigationGestures = false
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.scrollView.backgroundColor = ArcadeScreen.margin
        view.accessibilityIdentifier = "arcade.page"
        context.coordinator.attach(view)
        return view
    }

    /// Nothing on the page follows the app's state, so a redraw never
    /// reloads it.
    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onFinish = onFinish
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.detach(view)
    }

    /// The page fits its stage in the safe area by itself (CSS `env()`), so
    /// the bar is simply part of that: the page's own background still runs
    /// behind it.
    private final class PageView: WKWebView {
        var barHeight: CGFloat = 0
        override var safeAreaInsets: UIEdgeInsets {
            var insets = super.safeAreaInsets
            insets.top += barHeight
            return insets
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private let session: ArcadeSession
        var onFinish: (ArcadeResult) -> Void
        private weak var view: WKWebView?

        init(session: ArcadeSession, onFinish: @escaping (ArcadeResult) -> Void) {
            self.session = session
            self.onFinish = onFinish
        }

        func attach(_ view: WKWebView) {
            self.view = view
            NotificationCenter.default.addObserver(self, selector: #selector(pause),
                                                   name: UIApplication.willResignActiveNotification, object: nil)
            load()
        }

        func detach(_ view: WKWebView) {
            NotificationCenter.default.removeObserver(self)
            view.configuration.userContentController.removeAllScriptMessageHandlers()
            view.navigationDelegate = nil
            pause()
            view.stopLoading()
        }

        private func load() {
            guard let view, let page = ArcadePage.url, let start = ArcadePage.url(at: session.start) else { return session.fail() }
            // Set for every load: a page iOS reclaimed comes back with the
            // sound as the student left it, not as it was on the way in.
            let content = view.configuration.userContentController
            content.removeAllUserScripts()
            content.addUserScript(WKUserScript(source: session.startScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            // The stage already fits, and nothing scrolls: a pinch would only
            // push the controls off the screen.
            content.addUserScript(WKUserScript(source: "document.querySelector('meta[name=viewport]').content+=',maximum-scale=1,user-scalable=no'",
                                               injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            view.loadFileURL(start, allowingReadAccessTo: page)
        }

        /// A call, Control Center, another app: the run waits for Resume.
        @objc private func pause() {
            view?.evaluateJavaScript("window.MercuriusArcade&&window.MercuriusArcade.pause()")
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == ArcadeWebView.channel, message.frameInfo.isMainFrame, ArcadePage.isPage(message.frameInfo.request.url),
                  let event = ArcadeEvent(body: message.body), let result = session.receive(event) else { return }
            onFinish(result)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.targetFrame?.isMainFrame == true && ArcadePage.isPage(action.request.url) ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
            // A hardware keyboard plays from the start, not after a first tap.
            webView.becomeFirstResponder()
            Task { [weak session] in
                try? await Task.sleep(for: .seconds(3))
                session?.giveUpIfStillLoading()
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) { session.fail() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) {
            session.fail()
        }

        /// iOS took the page's memory back while the app was away.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            session.restart()
            load()
        }
    }
}

/// The user content controller keeps its handler, and the web view keeps the
/// controller: this link is the weak one.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
#endif
