import Cocoa
import AVFoundation
import CoreGraphics
import CryptoKit
import UniformTypeIdentifiers

// MARK: - Neon Theme Palette

enum NeonTheme: String, CaseIterable {
    case cyan = "Cyan Electric"
    case magenta = "Magenta Pulse"
    case gold = "Warm Gold"
    case white = "Pure White"

    var primaryColor: NSColor {
        switch self {
        case .cyan:    return NSColor(calibratedRed: 0.35, green: 0.95, blue: 1.00, alpha: 1.0)
        case .magenta: return NSColor(calibratedRed: 1.00, green: 0.32, blue: 0.88, alpha: 1.0)
        case .gold:    return NSColor(calibratedRed: 1.00, green: 0.82, blue: 0.36, alpha: 1.0)
        case .white:   return NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.00, alpha: 1.0)
        }
    }

    var glowColor: NSColor {
        switch self {
        case .cyan:    return NSColor(calibratedRed: 0.05, green: 0.78, blue: 1.00, alpha: 1.0)
        case .magenta: return NSColor(calibratedRed: 0.95, green: 0.12, blue: 0.78, alpha: 1.0)
        case .gold:    return NSColor(calibratedRed: 1.00, green: 0.55, blue: 0.10, alpha: 1.0)
        case .white:   return NSColor(calibratedRed: 0.70, green: 0.86, blue: 1.00, alpha: 1.0)
        }
    }
}

// MARK: - Interactive Water Ripple Overlay (GPU-composited CoreAnimation)

final class RippleOverlayView: NSView {
    var theme: NeonTheme = .cyan
    private var lastRippleTime: CFTimeInterval = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func spawnRipple(at localPoint: CGPoint, isClick: Bool) {
        let now = CACurrentMediaTime()
        if !isClick && (now - lastRippleTime) < 0.075 {
            return
        }
        lastRippleTime = now

        let ringCount = isClick ? 3 : 2
        for idx in 0..<ringCount {
            let delay = Double(idx) * (isClick ? 0.11 : 0.09)
            let startRadius: CGFloat = isClick ? 10 : 6
            let endRadius: CGFloat = (isClick ? 210 : 125) - CGFloat(idx) * 24
            let duration: CFTimeInterval = isClick ? 1.45 : 1.05
            let baseOpacity: Float = (isClick ? 0.62 : 0.36) - Float(idx) * 0.10

            let ring = CAShapeLayer()
            let rect = CGRect(x: localPoint.x - endRadius, y: localPoint.y - endRadius, width: endRadius * 2, height: endRadius * 2)
            ring.frame = rect
            ring.fillColor = NSColor.clear.cgColor
            ring.strokeColor = (idx == 0 ? NSColor.white.withAlphaComponent(0.9) : theme.primaryColor).cgColor
            ring.lineWidth = isClick ? (2.6 - CGFloat(idx) * 0.5) : (1.8 - CGFloat(idx) * 0.4)
            ring.opacity = 0

            // Soft neon water specular glow
            ring.shadowColor = theme.glowColor.cgColor
            ring.shadowRadius = isClick ? 14 : 9
            ring.shadowOpacity = 0.85
            ring.shadowOffset = .zero

            let center = CGPoint(x: endRadius, y: endRadius)
            let startPath = CGPath(ellipseIn: CGRect(x: center.x - startRadius, y: center.y - startRadius, width: startRadius * 2, height: startRadius * 2), transform: nil)
            let endPath = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: endRadius * 2, height: endRadius * 2), transform: nil)
            ring.path = startPath

            layer?.addSublayer(ring)

            let pathAnim = CABasicAnimation(keyPath: "path")
            pathAnim.fromValue = startPath
            pathAnim.toValue = endPath

            let opacityAnim = CAKeyframeAnimation(keyPath: "opacity")
            opacityAnim.values = [0.0, baseOpacity, baseOpacity * 0.45, 0.0]
            opacityAnim.keyTimes = [0.0, 0.12, 0.55, 1.0]

            let widthAnim = CABasicAnimation(keyPath: "lineWidth")
            widthAnim.fromValue = ring.lineWidth * 1.35
            widthAnim.toValue = 0.4

            let group = CAAnimationGroup()
            group.animations = [pathAnim, opacityAnim, widthAnim]
            group.duration = duration
            group.beginTime = CACurrentMediaTime() + delay
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false

            CATransaction.begin()
            CATransaction.setCompletionBlock {
                ring.removeFromSuperlayer()
            }
            ring.add(group, forKey: "waterRipple")
            CATransaction.commit()
        }
    }
}

// MARK: - Synced Neon Lyrics Overlay View

final class NeonLyricsOverlayView: NSView {
    private let containerLayer = CALayer()
    private let prevLabel = NSTextField(labelWithString: "")
    private let currentLabel = NSTextField(labelWithString: "")
    private let nextLabel = NSTextField(labelWithString: "")
    private let trackLabel = NSTextField(labelWithString: "")

    private var lastRenderedMain: String = ""
    private var currentTheme: NeonTheme = .cyan

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setupLabels()
        applyTheme(.cyan)
        alphaValue = 0.0
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupLabels() {
        for lbl in [prevLabel, currentLabel, nextLabel, trackLabel] {
            lbl.alignment = .center
            lbl.isBezeled = false
            lbl.drawsBackground = false
            lbl.isEditable = false
            lbl.isSelectable = false
            lbl.lineBreakMode = .byWordWrapping
            lbl.maximumNumberOfLines = 2
            lbl.wantsLayer = true
            addSubview(lbl)
        }

        prevLabel.font = NSFont.systemFont(ofSize: 20, weight: .medium)
        currentLabel.font = NSFont.systemFont(ofSize: 38, weight: .heavy)
        nextLabel.font = NSFont.systemFont(ofSize: 20, weight: .medium)
        trackLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    }

    override func layout() {
        super.layout()
        let w = min(bounds.width * 0.82, 1180)
        let x = (bounds.width - w) * 0.5
        let baseY = max(bounds.height * 0.13, 110)

        trackLabel.frame   = NSRect(x: x, y: baseY,        width: w, height: 24)
        nextLabel.frame    = NSRect(x: x, y: baseY + 32,   width: w, height: 34)
        currentLabel.frame = NSRect(x: x, y: baseY + 72,   width: w, height: 96)
        prevLabel.frame    = NSRect(x: x, y: baseY + 172,  width: w, height: 34)
    }

    func applyTheme(_ theme: NeonTheme) {
        currentTheme = theme
        prevLabel.textColor = theme.primaryColor.withAlphaComponent(0.36)
        nextLabel.textColor = theme.primaryColor.withAlphaComponent(0.42)
        trackLabel.textColor = NSColor.white.withAlphaComponent(0.68)

        // Multi-layer glowing neon text effect on the active lyric line
        let neonShadow = NSShadow()
        neonShadow.shadowColor = theme.glowColor.withAlphaComponent(0.95)
        neonShadow.shadowBlurRadius = 22
        neonShadow.shadowOffset = .zero

        currentLabel.textColor = NSColor.white
        currentLabel.shadow = neonShadow
        currentLabel.layer?.shadowColor = theme.glowColor.cgColor
        currentLabel.layer?.shadowRadius = 18
        currentLabel.layer?.shadowOpacity = 0.95
        currentLabel.layer?.shadowOffset = .zero

        let subtleGlow = NSShadow()
        subtleGlow.shadowColor = theme.glowColor.withAlphaComponent(0.65)
        subtleGlow.shadowBlurRadius = 10
        subtleGlow.shadowOffset = .zero
        prevLabel.shadow = subtleGlow
        nextLabel.shadow = subtleGlow
        trackLabel.shadow = subtleGlow
    }

    func updateLyrics(prev: String, current: String, next: String, trackInfo: String, visible: Bool) {
        if !visible {
            if alphaValue > 0.01 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.45
                    self.animator().alphaValue = 0.0
                }
            }
            return
        }

        if alphaValue < 0.99 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.45
                self.animator().alphaValue = 1.0
            }
        }

        trackLabel.stringValue = trackInfo
        prevLabel.stringValue = prev
        nextLabel.stringValue = next

        if current != lastRenderedMain {
            lastRenderedMain = current
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.28
            currentLabel.layer?.add(transition, forKey: "lyricFade")

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 38, weight: .heavy),
                .foregroundColor: NSColor.white,
                .strokeColor: currentTheme.primaryColor.withAlphaComponent(0.55),
                .strokeWidth: -1.5
            ]
            currentLabel.attributedStringValue = NSAttributedString(string: current, attributes: attrs)
        }
    }
}

// MARK: - Synced Lyrics Data & LRCLIB Fetcher

struct LyricLine {
    let time: Double
    let text: String
}

struct NowPlayingTrack: Equatable {
    let title: String
    let artist: String
    let position: Double
    let isPlaying: Bool
    let sourceApp: String
}

final class MusicLyricsEngine {
    var onUpdate: ((_ prev: String, _ current: String, _ next: String, _ trackInfo: String, _ visible: Bool) -> Void)?

    private var timer: Timer?
    private var lyricsCache: [String: [LyricLine]] = [:]
    private var inFlightKeys: Set<String> = []
    private var isEnabled: Bool = true

    func start() {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            self?.pollNowPlaying()
        }
        pollNowPlaying()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        onUpdate?("", "", "", "", false)
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if enabled {
            start()
        } else {
            stop()
        }
    }

    private func isAppRunning(_ bundleID: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    private func pollNowPlaying() {
        guard isEnabled else { return }

        let spotifyRunning = isAppRunning("com.spotify.client")
        let musicRunning = isAppRunning("com.apple.Music")

        if !spotifyRunning && !musicRunning {
            DispatchQueue.main.async { self.onUpdate?("", "", "", "", false) }
            return
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            var track: NowPlayingTrack?

            if spotifyRunning {
                track = self.querySpotify()
            }
            if (track == nil || track?.isPlaying == false), musicRunning {
                if let appleTrack = self.queryAppleMusic(), appleTrack.isPlaying {
                    track = appleTrack
                }
            }

            guard let active = track, active.isPlaying, !active.title.isEmpty else {
                DispatchQueue.main.async { self.onUpdate?("", "", "", "", false) }
                return
            }

            let key = "\(active.artist.lowercased())|\(active.title.lowercased())"
            let trackInfo = "♪  \(active.title) — \(active.artist)  (\(active.sourceApp))"

            if let lines = self.lyricsCache[key] {
                self.emitLine(for: active.position, lines: lines, trackInfo: trackInfo, fallbackTitle: active.title)
            } else {
                self.fetchSyncedLyrics(artist: active.artist, title: active.title, cacheKey: key)
                DispatchQueue.main.async {
                    self.onUpdate?("", active.title, active.artist, trackInfo, true)
                }
            }
        }
    }

    private func runAppleScript(_ script: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private func querySpotify() -> NowPlayingTrack? {
        let script = """
        tell application "Spotify"
            if player state is playing then
                return (name of current track) & "|||" & (artist of current track) & "|||" & (player position as string)
            end if
        end tell
        """
        guard let out = runAppleScript(script), !out.isEmpty else { return nil }
        let parts = out.components(separatedBy: "|||")
        guard parts.count == 3, let pos = Double(parts[2].replacingOccurrences(of: ",", with: ".")) else { return nil }
        return NowPlayingTrack(title: parts[0], artist: parts[1], position: pos, isPlaying: true, sourceApp: "Spotify")
    }

    private func queryAppleMusic() -> NowPlayingTrack? {
        let script = """
        tell application "Music"
            if player state is playing then
                return (name of current track) & "|||" & (artist of current track) & "|||" & (player position as string)
            end if
        end tell
        """
        guard let out = runAppleScript(script), !out.isEmpty else { return nil }
        let parts = out.components(separatedBy: "|||")
        guard parts.count == 3, let pos = Double(parts[2].replacingOccurrences(of: ",", with: ".")) else { return nil }
        return NowPlayingTrack(title: parts[0], artist: parts[1], position: pos, isPlaying: true, sourceApp: "Apple Music")
    }

    private func fetchSyncedLyrics(artist: String, title: String, cacheKey: String) {
        if inFlightKeys.contains(cacheKey) { return }
        inFlightKeys.insert(cacheKey)

        // Clean common remaster / feat suffixes for better lyric matches
        let cleanTitle = title.replacingOccurrences(of: #"\s*[\(\[].*?[\)\]]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var comps = URLComponents(string: "https://lrclib.net/api/get")!
        comps.queryItems = [
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "track_name", value: cleanTitle.isEmpty ? title : cleanTitle)
        ]

        guard let url = comps.url else {
            inFlightKeys.remove(cacheKey)
            return
        }

        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("LiveVideoWallpaper/1.1 (macOS)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self = self else { return }
            defer { self.inFlightKeys.remove(cacheKey) }

            var parsed: [LyricLine] = []
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let synced = json["syncedLyrics"] as? String {
                parsed = self.parseLRC(synced)
            }
            self.lyricsCache[cacheKey] = parsed
        }.resume()
    }

    private func parseLRC(_ lrc: String) -> [LyricLine] {
        var result: [LyricLine] = []
        let regex = try? NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]\s*(.*)"#)
        for rawLine in lrc.components(separatedBy: .newlines) {
            let ns = rawLine as NSString
            guard let match = regex?.firstMatch(in: rawLine, range: NSRange(location: 0, length: ns.length)),
                  match.numberOfRanges == 4,
                  let mins = Double(ns.substring(with: match.range(at: 1))),
                  let secs = Double(ns.substring(with: match.range(at: 2))) else { continue }
            let text = ns.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                result.append(LyricLine(time: mins * 60.0 + secs, text: text))
            }
        }
        return result.sorted { $0.time < $1.time }
    }

    private func emitLine(for position: Double, lines: [LyricLine], trackInfo: String, fallbackTitle: String) {
        if lines.isEmpty {
            DispatchQueue.main.async {
                self.onUpdate?("", fallbackTitle, "", trackInfo, true)
            }
            return
        }

        // Slight +0.25s lead feels super snappy with vocals
        let t = position + 0.25
        var activeIdx = -1
        for (i, line) in lines.enumerated() {
            if line.time <= t {
                activeIdx = i
            } else {
                break
            }
        }

        let prevText = activeIdx > 0 ? lines[activeIdx - 1].text : ""
        let currText = activeIdx >= 0 ? lines[activeIdx].text : "•••"
        let nextText = (activeIdx + 1) < lines.count ? lines[activeIdx + 1].text : ""

        DispatchQueue.main.async {
            self.onUpdate?(prevText, currText, nextText, trackInfo, true)
        }
    }
}

// MARK: - Seamless 4K Video Wallpaper View

final class VideoWallpaperView: NSView {
    let playerLayer: AVPlayerLayer

    init(frame: NSRect, player: AVQueuePlayer) {
        self.playerLayer = AVPlayerLayer(player: player)
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.frame = bounds
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

// MARK: - Desktop Wallpaper Window

final class DesktopWallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Automatic Codec Compatibility Helper (VP9 / AV1 / MKV / WebM -> Native HEVC)

enum VideoCompatibility {
    static var cacheDir: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LiveVideoWallpaper/cache")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func findFFmpeg() -> String? {
        for path in ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"] {
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    static func isNativelyPlayable(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard ext == "mp4" || ext == "mov" || ext == "m4v" else { return false }

        let asset = AVURLAsset(url: url)
        guard asset.isPlayable else { return false }

        let videoTracks = asset.tracks(withMediaType: .video)
        guard let track = videoTracks.first, track.isPlayable else { return false }

        let allowedVideo: Set<String> = ["avc1", "avc3", "hvc1", "hev1", "ap4h", "apch", "apcn", "apcs", "apco"]
        var hasAllowedVideo = false
        for descObj in track.formatDescriptions {
            let desc = descObj as! CMFormatDescription
            let fourCC = fourCCString(CMFormatDescriptionGetMediaSubType(desc)).lowercased()
            if allowedVideo.contains(fourCC) {
                hasAllowedVideo = true
            } else {
                return false
            }
        }
        guard hasAllowedVideo else { return false }

        let allowedAudio: Set<String> = ["aac ", "mp4a", "lpcm", "alac", "ac-3", "ec-3"]
        for audioTrack in asset.tracks(withMediaType: .audio) {
            for descObj in audioTrack.formatDescriptions {
                let desc = descObj as! CMFormatDescription
                let fourCC = fourCCString(CMFormatDescriptionGetMediaSubType(desc)).lowercased()
                if !allowedAudio.contains(fourCC) { return false }
            }
        }
        return true
    }

    private static func fourCCString(_ code: FourCharCode) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    static func cachedOutputURL(for source: URL) -> URL {
        let attrs = (try? FileManager.default.attributesOfItem(atPath: source.path)) ?? [:]
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(source.path)|\(size)|\(Int64(mtime))"
        let digest = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return cacheDir.appendingPathComponent("wallpaper_\(digest).mp4")
    }

    static func ensurePlayableURL(
        for source: URL,
        onStatus: @escaping (String) -> Void,
        completion: @escaping (URL?) -> Void
    ) {
        if isNativelyPlayable(source) {
            DispatchQueue.main.async { completion(source) }
            return
        }

        let cached = cachedOutputURL(for: source)
        if FileManager.default.fileExists(atPath: cached.path), isNativelyPlayable(cached) {
            DispatchQueue.main.async { completion(cached) }
            return
        }

        guard let ffmpegPath = findFFmpeg() else {
            DispatchQueue.main.async {
                onStatus("Install ffmpeg (`brew install ffmpeg`) to auto-convert VP9/AV1")
                completion(nil)
            }
            return
        }

        DispatchQueue.main.async { onStatus("Converting to Mac-native 4K…") }

        DispatchQueue.global(qos: .userInitiated).async {
            let tempOut = cached.deletingPathExtension().appendingPathExtension("tmp.mp4")
            try? FileManager.default.removeItem(at: tempOut)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: ffmpegPath)
            process.arguments = [
                "-y", "-v", "error",
                "-i", source.path,
                "-c:v", "hevc_videotoolbox",
                "-q:v", "72",
                "-tag:v", "hvc1",
                "-pix_fmt", "yuv420p",
                "-c:a", "aac",
                "-b:a", "192k",
                "-movflags", "+faststart",
                tempOut.path
            ]

            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0, FileManager.default.fileExists(atPath: tempOut.path) {
                    try? FileManager.default.removeItem(at: cached)
                    try FileManager.default.moveItem(at: tempOut, to: cached)
                    DispatchQueue.main.async { completion(cached) }
                    return
                }
            } catch {
                fputs("ffmpeg transcode error: \(error)\n", stderr)
            }

            try? FileManager.default.removeItem(at: tempOut)
            DispatchQueue.main.async { completion(nil) }
        }
    }
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windows: [DesktopWallpaperWindow] = []
    private var rippleViews: [RippleOverlayView] = []
    private var lyricsViews: [NeonLyricsOverlayView] = []
    private var queuePlayer: AVQueuePlayer?
    private var playerLooper: AVPlayerLooper?
    private var statusItem: NSStatusItem?

    private let lyricsEngine = MusicLyricsEngine()
    private var mouseMonitor: Any?

    private var sourceVideoURL: URL?
    private var playableVideoURL: URL?
    private var isConverting: Bool = false
    private var isPaused: Bool = false
    private var isMuted: Bool = true
    private var ripplesEnabled: Bool = true
    private var lyricsEnabled: Bool = true
    private var neonTheme: NeonTheme = .cyan

    private var currentVideoItem: NSMenuItem?
    private var pauseMenuItem: NSMenuItem?
    private var muteMenuItem: NSMenuItem?
    private var ripplesMenuItem: NSMenuItem?
    private var lyricsMenuItem: NSMenuItem?
    private var themeMenuItems: [NeonTheme: NSMenuItem] = [:]
    private var launchAtLoginItem: NSMenuItem?

    private let launchAgentLabel = "com.livevideowallpaper.app"
    private let defaults = UserDefaults.standard

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    init(initialVideoPath: String?) {
        super.init()
        if defaults.object(forKey: "ripplesEnabled") != nil {
            ripplesEnabled = defaults.bool(forKey: "ripplesEnabled")
        }
        if defaults.object(forKey: "lyricsEnabled") != nil {
            lyricsEnabled = defaults.bool(forKey: "lyricsEnabled")
        }
        if let savedTheme = defaults.string(forKey: "neonTheme"),
           let parsed = NeonTheme(rawValue: savedTheme) {
            neonTheme = parsed
        }

        if let path = initialVideoPath, FileManager.default.fileExists(atPath: path) {
            self.sourceVideoURL = URL(fileURLWithPath: path)
            defaults.set(path, forKey: "videoPath")
        } else if let savedPath = defaults.string(forKey: "videoPath"),
                  FileManager.default.fileExists(atPath: savedPath) {
            self.sourceVideoURL = URL(fileURLWithPath: savedPath)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusBar()
        registerSystemObservers()
        setupMouseRippleMonitor()

        lyricsEngine.onUpdate = { [weak self] prev, curr, next, trackInfo, visible in
            guard let self = self else { return }
            for view in self.lyricsViews {
                view.updateLyrics(prev: prev, current: curr, next: next, trackInfo: trackInfo, visible: visible && self.lyricsEnabled)
            }
        }
        lyricsEngine.setEnabled(lyricsEnabled)

        if let src = sourceVideoURL {
            loadAndApplyVideo(src)
        } else {
            chooseVideoFile()
        }
    }

    private func setupMouseRippleMonitor() {
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown]) { [weak self] event in
            guard let self = self, self.ripplesEnabled, !self.isPaused else { return }
            let screenLoc = NSEvent.mouseLocation
            let isClick = (event.type == .leftMouseDown)
            for (idx, win) in self.windows.enumerated() where idx < self.rippleViews.count {
                if win.frame.contains(screenLoc) {
                    let localPt = CGPoint(x: screenLoc.x - win.frame.origin.x, y: screenLoc.y - win.frame.origin.y)
                    self.rippleViews[idx].spawnRipple(at: localPt, isClick: isClick)
                    break
                }
            }
        }
    }

    private func loadAndApplyVideo(_ url: URL) {
        sourceVideoURL = url
        defaults.set(url.path, forKey: "videoPath")
        isConverting = true
        updateMenuStates()

        VideoCompatibility.ensurePlayableURL(
            for: url,
            onStatus: { [weak self] status in
                self?.currentVideoItem?.title = status
            },
            completion: { [weak self] readyURL in
                guard let self = self else { return }
                self.isConverting = false
                if let ready = readyURL {
                    self.playableVideoURL = ready
                    self.rebuildWallpaperWindows()
                } else {
                    self.currentVideoItem?.title = "Unsupported codec (install ffmpeg)"
                    self.updateMenuStates(keepTitle: true)
                }
            }
        )
    }

    private func teardownCurrentWallpaper() {
        queuePlayer?.pause()
        playerLooper?.disableLooping()
        playerLooper = nil
        queuePlayer = nil

        for win in windows {
            win.orderOut(nil)
            win.close()
        }
        windows.removeAll()
        rippleViews.removeAll()
        lyricsViews.removeAll()
    }

    private func rebuildWallpaperWindows() {
        teardownCurrentWallpaper()

        guard let url = playableVideoURL, FileManager.default.fileExists(atPath: url.path) else {
            updateMenuStates()
            return
        }

        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        let player = AVQueuePlayer(playerItem: item)
        player.isMuted = isMuted
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = false
        let looper = AVPlayerLooper(player: player, templateItem: item)
        self.queuePlayer = player
        self.playerLooper = looper

        for screen in NSScreen.screens {
            let frame = screen.frame
            let window = DesktopWallpaperWindow(
                contentRect: frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.ignoresMouseEvents = true
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false
            window.animationBehavior = .none
            window.isReleasedWhenClosed = false
            window.setFrame(frame, display: false)

            let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
            root.autoresizingMask = [.width, .height]

            let videoView = VideoWallpaperView(frame: root.bounds, player: player)
            videoView.autoresizingMask = [.width, .height]
            root.addSubview(videoView)

            let rippleView = RippleOverlayView(frame: root.bounds)
            rippleView.autoresizingMask = [.width, .height]
            rippleView.theme = neonTheme
            root.addSubview(rippleView)

            let lyricsView = NeonLyricsOverlayView(frame: root.bounds)
            lyricsView.autoresizingMask = [.width, .height]
            lyricsView.applyTheme(neonTheme)
            root.addSubview(lyricsView)

            window.contentView = root
            window.orderFrontRegardless()

            windows.append(window)
            rippleViews.append(rippleView)
            lyricsViews.append(lyricsView)
        }

        if !isPaused {
            player.play()
        }

        updateMenuStates()
    }

    private func registerSystemObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(self, selector: #selector(handleSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wsCenter.addObserver(self, selector: #selector(handleSleep), name: NSWorkspace.willSleepNotification, object: nil)
        wsCenter.addObserver(self, selector: #selector(handleWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wsCenter.addObserver(self, selector: #selector(handleWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func handleScreenChange() { rebuildWallpaperWindows() }

    @objc private func handleSleep() {
        queuePlayer?.pause()
        lyricsEngine.stop()
    }

    @objc private func handleWake() {
        if !isPaused { queuePlayer?.play() }
        if lyricsEnabled { lyricsEngine.start() }
    }

    // MARK: - Menu Bar

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            if let img = NSImage(systemSymbolName: "play.rectangle.fill", accessibilityDescription: "Live Video Wallpaper") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "▶︎"
            }
            button.toolTip = "Live Video Wallpaper"
        }

        let menu = NSMenu()

        let currentItem = NSMenuItem(title: "No video selected", action: nil, keyEquivalent: "")
        currentItem.isEnabled = false
        menu.addItem(currentItem)
        self.currentVideoItem = currentItem

        menu.addItem(NSMenuItem.separator())

        let chooseVideoItem = NSMenuItem(title: "Choose Video File…", action: #selector(chooseVideoFile), keyEquivalent: "o")
        chooseVideoItem.target = self
        menu.addItem(chooseVideoItem)

        let pauseItem = NSMenuItem(title: "Pause Wallpaper", action: #selector(togglePause), keyEquivalent: "p")
        pauseItem.target = self
        menu.addItem(pauseItem)
        self.pauseMenuItem = pauseItem

        let muteItem = NSMenuItem(title: "Unmute Video Audio", action: #selector(toggleMute), keyEquivalent: "m")
        muteItem.target = self
        menu.addItem(muteItem)
        self.muteMenuItem = muteItem

        menu.addItem(NSMenuItem.separator())

        let ripItem = NSMenuItem(title: "Water Ripples Effect", action: #selector(toggleRipples), keyEquivalent: "r")
        ripItem.target = self
        menu.addItem(ripItem)
        self.ripplesMenuItem = ripItem

        let lyrItem = NSMenuItem(title: "Neon Lyrics (Spotify / Apple Music)", action: #selector(toggleLyrics), keyEquivalent: "l")
        lyrItem.target = self
        menu.addItem(lyrItem)
        self.lyricsMenuItem = lyrItem

        let themeMenuParent = NSMenuItem(title: "Neon Color", action: nil, keyEquivalent: "")
        let themeSub = NSMenu()
        for t in NeonTheme.allCases {
            let tItem = NSMenuItem(title: t.rawValue, action: #selector(selectNeonTheme(_:)), keyEquivalent: "")
            tItem.target = self
            tItem.representedObject = t.rawValue
            themeSub.addItem(tItem)
            themeMenuItems[t] = tItem
        }
        themeMenuParent.submenu = themeSub
        menu.addItem(themeMenuParent)

        menu.addItem(NSMenuItem.separator())

        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = FileManager.default.fileExists(atPath: launchAgentURL.path) ? .on : .off
        menu.addItem(loginItem)
        self.launchAtLoginItem = loginItem

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit Live Wallpaper", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
        updateMenuStates()
    }

    private func updateMenuStates(keepTitle: Bool = false) {
        if !keepTitle {
            if isConverting {
                currentVideoItem?.title = "Converting to Mac-native 4K…"
            } else if let url = sourceVideoURL {
                currentVideoItem?.title = "Playing: \(url.lastPathComponent)"
            } else {
                currentVideoItem?.title = "No video selected"
            }
        }
        let hasVideo = (playableVideoURL != nil && !isConverting)
        pauseMenuItem?.isEnabled = hasVideo
        muteMenuItem?.isEnabled = hasVideo
        muteMenuItem?.title = isMuted ? "Unmute Video Audio" : "Mute Video Audio"
        pauseMenuItem?.title = isPaused ? "Resume Wallpaper" : "Pause Wallpaper"
        ripplesMenuItem?.state = ripplesEnabled ? .on : .off
        lyricsMenuItem?.state = lyricsEnabled ? .on : .off
        for (theme, item) in themeMenuItems {
            item.state = (theme == neonTheme) ? .on : .off
        }
    }

    @objc private func chooseVideoFile() {
        let panel = NSOpenPanel()
        var types: [UTType] = [.mpeg4Movie, .quickTimeMovie, .movie]
        if let mkv = UTType(filenameExtension: "mkv") { types.append(mkv) }
        if let webm = UTType(filenameExtension: "webm") { types.append(webm) }
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            loadAndApplyVideo(url)
        }
    }

    @objc private func togglePause() {
        isPaused.toggle()
        if isPaused { queuePlayer?.pause() } else { queuePlayer?.play() }
        updateMenuStates()
    }

    @objc private func toggleMute() {
        isMuted.toggle()
        queuePlayer?.isMuted = isMuted
        updateMenuStates()
    }

    @objc private func toggleRipples() {
        ripplesEnabled.toggle()
        defaults.set(ripplesEnabled, forKey: "ripplesEnabled")
        updateMenuStates()
    }

    @objc private func toggleLyrics() {
        lyricsEnabled.toggle()
        defaults.set(lyricsEnabled, forKey: "lyricsEnabled")
        lyricsEngine.setEnabled(lyricsEnabled)
        updateMenuStates()
    }

    @objc private func selectNeonTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let theme = NeonTheme(rawValue: raw) else { return }
        neonTheme = theme
        defaults.set(theme.rawValue, forKey: "neonTheme")
        for r in rippleViews { r.theme = theme }
        for l in lyricsViews { l.applyTheme(theme) }
        updateMenuStates()
    }

    @objc private func toggleLaunchAtLogin() {
        let fm = FileManager.default
        if fm.fileExists(atPath: launchAgentURL.path) {
            try? fm.removeItem(at: launchAgentURL)
            launchAtLoginItem?.state = .off
        } else {
            let execPath = Bundle.main.executablePath ?? CommandLine.arguments[0]
            let plist: [String: Any] = [
                "Label": launchAgentLabel,
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            try? fm.createDirectory(at: launchAgentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: launchAgentURL)
                launchAtLoginItem?.state = .on
            }
        }
    }

    @objc private func quitApp() {
        if let m = mouseMonitor { NSEvent.removeMonitor(m) }
        lyricsEngine.stop()
        NSApp.terminate(nil)
    }
}

// MARK: - Entry Point

let args = CommandLine.arguments
var initialVideo: String? = nil
if let idx = args.firstIndex(of: "--video"), idx + 1 < args.count {
    initialVideo = args[idx + 1]
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate(initialVideoPath: initialVideo)
app.delegate = delegate
app.run()
