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
        self.webDirURL = webDirURL.standardizedFileURL
        self.recordMode = recordMode

        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        config.suppressesIncrementalRendering = false

        // Inject wallpaper/record flags cleanly at document start (avoids query strings on file:// URLs)
        let flagJS = "window.__WALLPAPER_MODE = true; window.__RECORD_MODE = \(recordMode ? "true" : "false");"
        let flagScript = WKUserScript(source: flagJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        config.userContentController.addUserScript(flagScript)

        self.webView = WKWebView(frame: NSRect(origin: .zero, size: frame.size), configuration: config)
        super.init(frame: frame)

        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        addSubview(webView)
    }

    func loadScene() {
        isLoaded = false
        let htmlURL = webDirURL.appendingPathComponent("prism_storm.html").standardizedFileURL
        guard htmlURL.isFileURL, webDirURL.isFileURL,
              FileManager.default.fileExists(atPath: htmlURL.path) else {
            NSLog("StormPrismWebView: missing htmlURL at %@", htmlURL.path)
            return
        }
        webView.loadFileURL(htmlURL, allowingReadAccessTo: webDirURL)
    }

    required init?(coder: NSCoder) { fatalError() }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
        applyInsetsJS()
        for js in pendingScripts {
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
        pendingScripts.removeAll()

        // Verify live WebGL rendering health after startup
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak webView] in
            webView?.evaluateJavaScript("(window.__frameCount || 0) + '|' + window.innerWidth + 'x' + window.innerHeight + '|paused=' + isPaused") { res, err in
                let msg = "StormPrismWebView didFinish health: res=\(String(describing: res)) err=\(String(describing: err))\n"
                if let data = msg.data(using: .utf8) {
                    try? data.write(to: URL(fileURLWithPath: "/tmp/livevideowallpaper_health.log"))
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        NSLog("StormPrismWebView didFail: %@", error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        NSLog("StormPrismWebView didFailProvisionalNavigation: %@", error.localizedDescription)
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

    func triggerBeatShake(intensity: CGFloat) {
        let clamped = min(max(intensity, 0.0), 1.0)
        runJS(String(format: "window.triggerBeatShake && window.triggerBeatShake(%.3f);", clamped))
    }

    func triggerWaterRipple(intensity: CGFloat) {
        let clamped = min(max(intensity, 0.0), 1.0)
        runJS(String(format: "window.triggerWaterRipple && window.triggerWaterRipple(%.3f);", clamped))
    }

    func updateWaterSizzle(_ level: CGFloat) {
        let clamped = min(max(level, 0.0), 1.0)
        runJS(String(format: "window.updateWaterSizzle && window.updateWaterSizzle(%.3f);", clamped))
    }

    func updateSeaTide(_ level: CGFloat) {
        let clamped = min(max(level, 0.0), 1.0)
        runJS(String(format: "window.updateSeaTide && window.updateSeaTide(%.3f);", clamped))
    }

    func triggerSeaVortex(intensity: CGFloat) {
        let clamped = min(max(intensity, 0.0), 1.0)
        runJS(String(format: "window.triggerSeaVortex && window.triggerSeaVortex(%.3f);", clamped))
    }

    func triggerGlassShimmer(_ intensity: CGFloat) {
        let clamped = min(max(intensity, 0.0), 1.0)
        runJS(String(format: "window.triggerGlassShimmer && window.triggerGlassShimmer(%.3f);", clamped))
    }

    func updateAudioEnergy(_ energy: CGFloat) {
        let clamped = min(max(energy, 0.0), 1.0)
        runJS(String(format: "window.updateAudioEnergy && window.updateAudioEnergy(%.3f);", clamped))
    }

    func setStormMood(_ mood: String) {
        runJS("window.setStormMood && window.setStormMood('\(mood)');")
    }

    func setStormSound(_ enabled: Bool) {
        runJS("window.setStormSound && window.setStormSound(\(enabled ? "true" : "false"));")
    }

    func updateLyrics(jsonPayload: String) {
        runJS("window.updateLyricState && window.updateLyricState(\(jsonPayload));")
    }

    func updateTrackInfo(_ text: String, visible: Bool) {
        if let data = try? JSONEncoder().encode(text),
           let quoted = String(data: data, encoding: .utf8) {
            runJS("window.setTrackInfo && window.setTrackInfo(\(quoted), \(visible ? "true" : "false"));")
        }
    }
}
