import SwiftUI
import WebKit

/// Shows one message's HTML in a locked-down WKWebView:
///   - JavaScript off for the page (post can still measure its height from its own content world)
///   - a non-persistent data store: no cookies, no cache, no local storage that outlives the view
///   - when remote content isn't allowed, a content blocker refuses every http(s) load, on top of the
///     page's Content-Security-Policy and the sanitizer having removed the URLs already
///   - every navigation is cancelled; clicks on `post-link:N` are handed to the app
struct EmailWebView: NSViewRepresentable {
    let html: String
    let allowRemote: Bool
    /// Shown on a dark background: black logos are made light.
    let dark: Bool
    @Binding var height: CGFloat
    let onLink: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// One in-memory data store and process pool for every message view. A store per view meant a
    /// fresh networking process and memory for each card; JS is off and nothing is ever loaded from
    /// the network without consent, so there's nothing to keep apart.
    @MainActor static let store = WKWebsiteDataStore.nonPersistent()

    func makeNSView(context: Context) -> PassthroughWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.store
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.suppressesIncrementalRendering = true
        if !allowRemote, let rules = BlockRules.shared.list {
            config.userContentController.add(rules)
        }
        let web = PassthroughWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = false
        web.allowsMagnification = true
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        context.coordinator.remote = allowRemote
        context.coordinator.load(web, html: html)
        return web
    }

    func updateNSView(_ web: PassthroughWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.remote != allowRemote {
            let rules = web.configuration.userContentController
            if allowRemote { rules.removeAllContentRuleLists() }
            else if let list = BlockRules.shared.list { rules.add(list) }
            context.coordinator.remote = allowRemote
        }
        if context.coordinator.loaded != html {
            context.coordinator.load(web, html: html)
        }
    }

    static func dismantleNSView(_ web: PassthroughWebView, coordinator: Coordinator) {
        coordinator.timers.forEach { $0.invalidate() }
        coordinator.logos?.cancel()
        web.navigationDelegate = nil
        web.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: EmailWebView
        var loaded: String?
        var remote = false
        var timers: [Timer] = []
        var logos: Task<Void, Never>?
        weak var web: WKWebView?

        init(_ parent: EmailWebView) { self.parent = parent }

        func load(_ web: WKWebView, html: String) {
            // Measurements still pending for the last email would size this one wrongly.
            timers.forEach { $0.invalidate() }
            timers = []
            logos?.cancel()
            self.web = web
            loaded = html
            web.loadHTMLString(html, baseURL: nil)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            if url?.scheme == "post-link" {
                decisionHandler(.cancel)
                if let n = Int(url?.absoluteString.replacingOccurrences(of: "post-link:", with: "") ?? "") { parent.onLink(n) }
                return
            }
            // Only the document post itself loaded (about:blank) may show; anything else is refused.
            if action.navigationType == .other, url?.absoluteString == "about:blank" || url == nil {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            measure(webView)
            if parent.dark {
                let doc = loaded, remote = remote
                logos?.cancel()
                logos = Task { [weak self] in
                    await LogoLightener.run(webView, allowRemote: remote) { self?.loaded == doc }
                }
            }
            timers.forEach { $0.invalidate() }
            // Images and fonts settle after the first layout.
            timers = [0.15, 0.5, 1.2, 3].map { delay in
                Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self, weak webView] _ in
                    Task { @MainActor in if let webView { self?.measure(webView) } }
                }
            }
        }

        func measure(_ web: WKWebView) {
            let js = "Math.ceil(Math.max(document.body.scrollHeight, document.body.getBoundingClientRect().height))"
            let doc = loaded
            web.evaluateJavaScript(js, in: nil, in: .defaultClient) { [weak self] result in
                guard let self, self.loaded == doc, case .success(let v) = result, let h = (v as? NSNumber)?.doubleValue, h > 0 else { return }
                let height = CGFloat(h) + 2
                if abs(self.parent.height - height) > 1 { self.parent.height = height }
            }
        }
    }
}

/// A web view that passes vertical scrolling to the conversation around it, so a thread scrolls as one page.
final class PassthroughWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }
}

/// A compiled content blocker that refuses all network loads. Compiled once at launch.
@MainActor
final class BlockRules {
    static let shared = BlockRules()
    private(set) var list: WKContentRuleList?

    func prepare() {
        let json = """
        [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
        """
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "post.block-remote", encodedContentRuleList: json) { list, _ in
            Task { @MainActor in self.list = list }
        }
    }
}
