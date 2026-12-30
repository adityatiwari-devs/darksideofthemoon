import Cocoa
import WebKit

// MARK: - Native GPU-Accelerated WKWebView Hosting "Prism in the Storm" + Liquid Glass Raindrop Lyrics

final class StormPrismWebView: NSView, WKNavigationDelegate {
    let webView: WKWebView
    private var isLoaded = false
    private var pendingScripts: [String] = []
    private var safeInsets = NSEdgeInsets(top: 44, left: 24, bottom: 112, right: 24)
    private let webDirURL: URL
    private let recordMode: Bool

    init(frame: NSRect, webDirURL: URL, recordMode: Bool = false) {
        self.webDirURL = webDirURL
        self.recordMode = recordMode

        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        config.suppressesIncrementalRendering = false

        self.webView = WKWebView(frame: NSRect(origin: .zero, size: frame.size), configuration: config)
        super.init(frame: frame)

        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        addSubview(webView)

        loadScene()
    }

    private func loadScene() {
        isLoaded = false
        let htmlURL = webDirURL.appendingPathComponent("prism_storm.html")
        var comps = URLComponents(url: htmlURL, resolvingAgainstBaseURL: false)!
        comps.query = recordMode ? "wallpaper=1&record=1" : "wallpaper=1"
        if let finalURL = comps.url {
            webView.loadFileURL(finalURL, allowingReadAccessTo: webDirURL)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
        applyInsetsJS()
        for js in pendingScripts {
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
        pendingScripts.removeAll()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.loadScene()
        }
    }

    private func runJS(_ js: String) {
        if isLoaded {
            webView.evaluateJavaScript(js, completionHandler: nil)
        } else {
            if pendingScripts.count > 12 { pendingScripts.removeFirst() }
            pendingScripts.append(js)
        }
    }

    func setSafeInsets(_ insets: NSEdgeInsets) {
        safeInsets = insets
        applyInsetsJS()
    }

    private func applyInsetsJS() {
        let js = String(format: "window.setSafeInsets && window.setSafeInsets(%.1f, %.1f, %.1f, %.1f);",
                        safeInsets.top, safeInsets.bottom, safeInsets.left, safeInsets.right)
        runJS(js)
    }

    func setPaused(_ paused: Bool) {
        runJS("window.setPaused && window.setPaused(\(paused ? "true" : "false"));")
    }

    func setLyricsEnabled(_ enabled: Bool) {
        runJS("window.setLyricsEnabled && window.setLyricsEnabled(\(enabled ? "true" : "false"));")
    }

    func replayIntro() {
        runJS("window.replayIntro && window.replayIntro();")
    }

    func triggerLightning() {
        runJS("window.triggerStormLightning && window.triggerStormLightning();")
    }

    func updateLyrics(jsonPayload: String) {
        runJS("window.updateLyricState && window.updateLyricState(\(jsonPayload));")
    }
}
