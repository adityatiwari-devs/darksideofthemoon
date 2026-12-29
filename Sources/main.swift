import Cocoa
import AVFoundation
import CoreGraphics
import CryptoKit
import UniformTypeIdentifiers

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
        let candidates = [
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
            "/usr/bin/ffmpeg"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    /// Strict allowlist check: only H.264 / HEVC / ProRes + native audio pass without conversion.
    /// Everything else (VP9, AV1, Opus, MKV, WebM, etc.) is automatically converted to 4K HEVC.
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
                if !allowedAudio.contains(fourCC) {
                    return false
                }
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

    /// Transcodes any incompatible video (VP9/AV1/MKV/WebM/Opus) into hardware-accelerated 4K HEVC MP4.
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

        DispatchQueue.main.async {
            onStatus("Converting to Mac-native 4K…")
        }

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
    private var queuePlayer: AVQueuePlayer?
    private var playerLooper: AVPlayerLooper?
    private var statusItem: NSStatusItem?

    private var sourceVideoURL: URL?
    private var playableVideoURL: URL?
    private var isConverting: Bool = false
    private var isPaused: Bool = false
    private var isMuted: Bool = true

    private var currentVideoItem: NSMenuItem?
    private var pauseMenuItem: NSMenuItem?
    private var muteMenuItem: NSMenuItem?
    private var launchAtLoginItem: NSMenuItem?

    private let launchAgentLabel = "com.livevideowallpaper.app"
    private let defaults = UserDefaults.standard

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    init(initialVideoPath: String?) {
        super.init()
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

        if let src = sourceVideoURL {
            loadAndApplyVideo(src)
        } else {
            chooseVideoFile()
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

            let videoView = VideoWallpaperView(frame: NSRect(origin: .zero, size: frame.size), player: player)
            videoView.autoresizingMask = [.width, .height]
            window.contentView = videoView
            window.orderFrontRegardless()
            windows.append(window)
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
    }

    @objc private func handleWake() {
        if !isPaused {
            queuePlayer?.play()
        }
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

    @objc private func quitApp() { NSApp.terminate(nil) }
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
