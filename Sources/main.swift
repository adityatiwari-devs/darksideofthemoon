import Cocoa
import AVFoundation
import CoreGraphics
import CoreMedia
import CryptoKit
import ScreenCaptureKit
import UniformTypeIdentifiers

// MARK: - Neon Theme Palette

enum NeonTheme: String, CaseIterable {
    case cyan = "Cyan Electric"
    case magenta = "Magenta Pulse"
    case gold = "Warm Gold"
    case white = "Pure White"

    var primaryColor: NSColor {
        switch self {
        case .cyan:    return NSColor(calibratedRed: 0.30, green: 0.96, blue: 1.00, alpha: 1.0)
        case .magenta: return NSColor(calibratedRed: 1.00, green: 0.28, blue: 0.88, alpha: 1.0)
        case .gold:    return NSColor(calibratedRed: 1.00, green: 0.84, blue: 0.32, alpha: 1.0)
        case .white:   return NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.00, alpha: 1.0)
        }
    }

    var glowColor: NSColor {
        switch self {
        case .cyan:    return NSColor(calibratedRed: 0.00, green: 0.78, blue: 1.00, alpha: 1.0)
        case .magenta: return NSColor(calibratedRed: 0.95, green: 0.08, blue: 0.78, alpha: 1.0)
        case .gold:    return NSColor(calibratedRed: 1.00, green: 0.52, blue: 0.06, alpha: 1.0)
        case .white:   return NSColor(calibratedRed: 0.65, green: 0.85, blue: 1.00, alpha: 1.0)
        }
    }
}

// MARK: - Real-Time System Audio Beat-Drop Detector (ScreenCaptureKit Audio)

final class AudioBeatDetector: NSObject, SCStreamOutput, SCStreamDelegate {
    var onBeatDrop: ((_ intensity: CGFloat) -> Void)?

    private var stream: SCStream?
    private let audioQueue = DispatchQueue(label: "com.livevideowallpaper.audio", qos: .userInteractive)
    private var isRunning = false
    private(set) var hasLiveAudio = false

    private var lowPassState: Float = 0
    private var avgEnergy: Float = 0.002
    private var lastBeatTime: CFTimeInterval = 0

    func start() {
        guard !isRunning else { return }
        isRunning = true
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first else { return }

                let filter = SCContentFilter(display: display, excludingWindows: [])
                let config = SCStreamConfiguration()
                config.capturesAudio = true
                config.excludesCurrentProcessAudio = true
                config.sampleRate = 48000
                config.channelCount = 2
                config.width = 2
                config.height = 2
                config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

                let s = SCStream(filter: filter, configuration: config, delegate: self)
                try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
                try await s.startCapture()
                self.stream = s
                self.hasLiveAudio = true
            } catch {
                self.hasLiveAudio = false
                self.isRunning = false
            }
        }
    }

    func stop() {
        isRunning = false
        hasLiveAudio = false
        let s = stream
        stream = nil
        if let s = s {
            Task { try? await s.stopCapture() }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }

        var length = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(blockBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPointer)
        guard status == kCMBlockBufferNoErr, let ptr = dataPointer, length >= 4 else { return }

        let floatCount = length / MemoryLayout<Float>.size
        let samples = ptr.withMemoryRebound(to: Float.self, capacity: floatCount) {
            UnsafeBufferPointer(start: $0, count: floatCount)
        }

        // Low-pass filter (~140 Hz) to lock tightly onto bass kicks & beat drops
        let alpha: Float = 0.018
        var bassSumSq: Float = 0
        var count = 0
        for i in stride(from: 0, to: floatCount, by: 2) {
            let s = samples[i]
            lowPassState += alpha * (s - lowPassState)
            bassSumSq += lowPassState * lowPassState
            count += 1
        }
        guard count > 0 else { return }

        let bassRMS = sqrt(bassSumSq / Float(count))
        avgEnergy = avgEnergy * 0.94 + bassRMS * 0.06

        let now = CACurrentMediaTime()
        let threshold = max(avgEnergy * 1.48, 0.016)
        if bassRMS > threshold && (now - lastBeatTime) > 0.22 {
            lastBeatTime = now
            let ratio = min(max((bassRMS - avgEnergy) / max(avgEnergy, 0.01), 0.35), 2.0)
            let intensity = CGFloat(min(max(ratio * 0.65, 0.35), 1.0))
            DispatchQueue.main.async { [weak self] in
                self?.onBeatDrop?(intensity)
            }
        }
    }
}

// MARK: - Procedural Electric Lightning Overlay (Triggers on Fast Lyrics!)

final class LightningOverlayView: NSView {
    var theme: NeonTheme = .cyan

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func strike(toward target: CGPoint) {
        guard let rootLayer = layer else { return }

        // Subtle brief electric sky flash
        let flash = CALayer()
        flash.frame = bounds
        flash.backgroundColor = theme.primaryColor.withAlphaComponent(0.11).cgColor
        flash.opacity = 0
        rootLayer.addSublayer(flash)

        let flashAnim = CAKeyframeAnimation(keyPath: "opacity")
        flashAnim.values = [0.0, 1.0, 0.2, 0.85, 0.0]
        flashAnim.keyTimes = [0.0, 0.08, 0.22, 0.35, 1.0]
        flashAnim.duration = 0.28
        flashAnim.fillMode = .forwards
        flashAnim.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { flash.removeFromSuperlayer() }
        flash.add(flashAnim, forKey: "flash")
        CATransaction.commit()

        // Start bolt from top edge above/offset from the lyric target
        let startX = min(max(target.x + CGFloat.random(in: -220...220), 40), bounds.width - 40)
        let startPt = CGPoint(x: startX, y: bounds.height + 10)

        let mainPath = buildBoltPath(from: startPt, to: target, segments: 11, jitter: 52, addBranches: true)

        // Outer neon glow bolt
        let glowBolt = CAShapeLayer()
        glowBolt.frame = bounds
        glowBolt.path = mainPath
        glowBolt.fillColor = NSColor.clear.cgColor
        glowBolt.strokeColor = theme.primaryColor.cgColor
        glowBolt.lineWidth = 5.0
        glowBolt.lineCap = .round
        glowBolt.lineJoin = .round
        glowBolt.shadowColor = theme.glowColor.cgColor
        glowBolt.shadowRadius = 22
        glowBolt.shadowOpacity = 1.0
        glowBolt.shadowOffset = .zero

        // Razor-sharp white-hot electric core bolt
        let coreBolt = CAShapeLayer()
        coreBolt.frame = bounds
        coreBolt.path = mainPath
        coreBolt.fillColor = NSColor.clear.cgColor
        coreBolt.strokeColor = NSColor.white.cgColor
        coreBolt.lineWidth = 1.9
        coreBolt.lineCap = .round
        coreBolt.lineJoin = .round

        rootLayer.addSublayer(glowBolt)
        rootLayer.addSublayer(coreBolt)

        // Electric flicker & fade animation
        let flicker = CAKeyframeAnimation(keyPath: "opacity")
        flicker.values = [0.0, 1.0, 0.25, 1.0, 0.45, 0.0]
        flicker.keyTimes = [0.0, 0.06, 0.18, 0.30, 0.58, 1.0]
        flicker.duration = 0.36
        flicker.fillMode = .forwards
        flicker.isRemovedOnCompletion = false

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            glowBolt.removeFromSuperlayer()
            coreBolt.removeFromSuperlayer()
        }
        glowBolt.add(flicker, forKey: "strikeGlow")
        coreBolt.add(flicker, forKey: "strikeCore")
        CATransaction.commit()
    }

    private func buildBoltPath(from start: CGPoint, to end: CGPoint, segments: Int, jitter: CGFloat, addBranches: Bool) -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)

        var points: [CGPoint] = [start]
        for i in 1..<segments {
            let t = CGFloat(i) / CGFloat(segments)
            let baseX = start.x + (end.x - start.x) * t
            let baseY = start.y + (end.y - start.y) * t
            let spread = jitter * (1.0 - abs(t - 0.5) * 0.6)
            let pt = CGPoint(
                x: baseX + CGFloat.random(in: -spread...spread),
                y: baseY + CGFloat.random(in: -spread * 0.35...spread * 0.35)
            )
            points.append(pt)
            path.addLine(to: pt)
        }
        path.addLine(to: end)
        points.append(end)

        // Add 2-3 forked side branches for authentic lightning energy
        if addBranches {
            for idx in stride(from: 2, to: points.count - 2, by: 3) {
                let origin = points[idx]
                let dirX: CGFloat = Bool.random() ? 1 : -1
                let branchEnd = CGPoint(
                    x: origin.x + dirX * CGFloat.random(in: 75...175),
                    y: origin.y - CGFloat.random(in: 65...150)
                )
                let branch = buildBoltPath(from: origin, to: branchEnd, segments: 4, jitter: 22, addBranches: false)
                path.addPath(branch)
            }
        }
        return path
    }
}

// MARK: - Adaptive Dynamic Floating Neon Lyrics View (Lightning for Fast · Soft Ethereal for Slow)

final class DynamicNeonLyricsView: NSView {
    var onFastLyricStrike: ((CGPoint) -> Void)?

    private var theme: NeonTheme = .cyan
    private var activeContainer: NSView?
    private var lastLineText: String = ""
    private var lastWasFast: Bool = false
    private var slotIndex: Int = 0
    private(set) var lastAnchorPoint: CGPoint = .zero

    private let trackPill = NSTextField(labelWithString: "")

    private let slots: [(x: CGFloat, y: CGFloat, tilt: CGFloat)] = [
        (0.50, 0.32,  0.0),
        (0.32, 0.64, -2.4),
        (0.68, 0.56,  2.2),
        (0.46, 0.72, -1.4),
        (0.64, 0.35,  1.9),
        (0.35, 0.39, -1.9)
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setupTrackPill()
        alphaValue = 0.0
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupTrackPill() {
        trackPill.alignment = .center
        trackPill.isBezeled = false
        trackPill.drawsBackground = false
        trackPill.isEditable = false
        trackPill.isSelectable = false
        trackPill.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        trackPill.textColor = NSColor.white.withAlphaComponent(0.76)
        trackPill.wantsLayer = true
        addSubview(trackPill)
        applyTheme(.cyan)
    }

    override func layout() {
        super.layout()
        let w = min(bounds.width * 0.80, 960)
        trackPill.frame = NSRect(x: (bounds.width - w) * 0.5, y: max(bounds.height * 0.06, 56), width: w, height: 24)
    }

    func applyTheme(_ newTheme: NeonTheme) {
        theme = newTheme
        let glow = NSShadow()
        glow.shadowColor = theme.glowColor.withAlphaComponent(0.85)
        glow.shadowBlurRadius = 12
        glow.shadowOffset = .zero
        trackPill.shadow = glow

        if !lastLineText.isEmpty {
            let text = lastLineText
            let wasFast = lastWasFast
            lastLineText = ""
            showDynamicLine(text, isFast: wasFast)
        }
    }

    func pulseOnBeat(intensity: CGFloat) {
        guard let container = activeContainer, let layer = container.layer else { return }
        let scaleAmt = 1.0 + 0.055 * intensity
        let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
        pulse.values = [1.0, scaleAmt, 1.0]
        pulse.keyTimes = [0.0, 0.20, 1.0]
        pulse.duration = 0.28
        pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(pulse, forKey: "beatPulse")
    }

    func update(current: String, trackInfo: String, visible: Bool, isFast: Bool) {
        if !visible {
            if alphaValue > 0.01 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.55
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

        trackPill.stringValue = trackInfo

        if current != lastLineText && !current.isEmpty {
            showDynamicLine(current, isFast: isFast)
        }
    }

    private func showDynamicLine(_ text: String, isFast: Bool) {
        lastLineText = text
        lastWasFast = isFast

        // Exit previous lyric line: crisp snap for fast songs, dreamy float-away for slow songs
        if let old = activeContainer {
            activeContainer = nil
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = isFast ? 0.28 : 1.05
                ctx.timingFunction = CAMediaTimingFunction(name: isFast ? .easeOut : .easeInEaseOut)
                old.animator().alphaValue = 0.0
                var f = old.frame
                f.origin.y += isFast ? 18 : 48
                old.animator().frame = f
            }, completionHandler: {
                old.removeFromSuperview()
            })
        }

        let slot = slots[slotIndex % slots.count]
        slotIndex += 1

        let boxW = min(bounds.width * 0.58, 840)
        let boxH: CGFloat = 135
        let cx = min(max(bounds.width * slot.x, boxW * 0.5 + 36), bounds.width - boxW * 0.5 - 36)
        let cy = min(max(bounds.height * slot.y, boxH * 0.5 + 95), bounds.height - boxH * 0.5 - 60)
        lastAnchorPoint = CGPoint(x: cx, y: cy)

        let startOffsetY: CGFloat = isFast ? 0 : -30
        let container = NSView(frame: NSRect(x: cx - boxW * 0.5, y: cy - boxH * 0.5 + startOffsetY, width: boxW, height: boxH))
        container.wantsLayer = true
        container.alphaValue = 0.0

        let font = NSFont.systemFont(ofSize: isFast ? 42 : 38, weight: isFast ? .black : .bold)

        // Outer neon bloom layer
        let glowLabel = NSTextField(wrappingLabelWithString: text)
        glowLabel.alignment = .center
        glowLabel.font = font
        glowLabel.textColor = theme.primaryColor
        glowLabel.maximumNumberOfLines = 3
        glowLabel.frame = container.bounds
        let outerGlow = NSShadow()
        outerGlow.shadowColor = theme.glowColor
        outerGlow.shadowBlurRadius = isFast ? 30 : 22
        outerGlow.shadowOffset = .zero
        glowLabel.shadow = outerGlow
        container.addSubview(glowLabel)

        // Crisp white-hot core layer
        let coreLabel = NSTextField(wrappingLabelWithString: text)
        coreLabel.alignment = .center
        coreLabel.font = font
        coreLabel.textColor = NSColor.white
        coreLabel.maximumNumberOfLines = 3
        coreLabel.frame = container.bounds
        let innerGlow = NSShadow()
        innerGlow.shadowColor = theme.primaryColor.withAlphaComponent(0.95)
        innerGlow.shadowBlurRadius = isFast ? 14 : 9
        innerGlow.shadowOffset = .zero
        coreLabel.shadow = innerGlow
        container.addSubview(coreLabel)

        addSubview(container)
        activeContainer = container

        if let l = container.layer {
            let rad = (isFast ? slot.tilt * 1.45 : slot.tilt * 0.8) * .pi / 180.0
            l.setAffineTransform(CGAffineTransform(rotationAngle: rad))

            if isFast {
                // FAST LYRICS: Electric snap-in + lightning strike!
                container.alphaValue = 1.0
                let electricFlash = CAKeyframeAnimation(keyPath: "opacity")
                electricFlash.values = [0.0, 1.0, 0.35, 1.0]
                electricFlash.keyTimes = [0.0, 0.25, 0.55, 1.0]
                electricFlash.duration = 0.20
                l.add(electricFlash, forKey: "electricSnap")

                let pop = CAKeyframeAnimation(keyPath: "transform.scale")
                pop.values = [0.84, 1.08, 1.0]
                pop.keyTimes = [0.0, 0.45, 1.0]
                pop.duration = 0.22
                pop.timingFunction = CAMediaTimingFunction(name: .easeOut)
                l.add(pop, forKey: "electricPop")

                onFastLyricStrike?(lastAnchorPoint)
            } else {
                // SLOW SONG: Ultra-soft, ethereal floating entrance
                let floatAnim = CABasicAnimation(keyPath: "position.y")
                floatAnim.byValue = 14.0
                floatAnim.duration = 3.6
                floatAnim.autoreverses = true
                floatAnim.repeatCount = .infinity
                floatAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                l.add(floatAnim, forKey: "gentleFloat")

                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 1.15
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    container.animator().alphaValue = 1.0
                    var targetFrame = container.frame
                    targetFrame.origin.y += 30
                    container.animator().frame = targetFrame
                }
            }
        }
    }
}

// MARK: - Synced Lyrics Engine (with Automatic Fast vs. Slow Pace Detection)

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
    var onUpdate: ((_ current: String, _ trackInfo: String, _ visible: Bool, _ lineChanged: Bool, _ isFast: Bool) -> Void)?

    private var timer: Timer?
    private var lyricsCache: [String: [LyricLine]] = [:]
    private var inFlightKeys: Set<String> = []
    private var isEnabled: Bool = true
    private var lastEmittedLine: String = ""

    func start() {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            self?.pollNowPlaying()
        }
        pollNowPlaying()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        onUpdate?("", "", false, false, false)
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if enabled { start() } else { stop() }
    }

    private func isAppRunning(_ bundleID: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    private func pollNowPlaying() {
        guard isEnabled else { return }

        let spotifyRunning = isAppRunning("com.spotify.client")
        let musicRunning = isAppRunning("com.apple.Music")

        if !spotifyRunning && !musicRunning {
            DispatchQueue.main.async { self.onUpdate?("", "", false, false, false) }
            return
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            var track: NowPlayingTrack?

            if spotifyRunning {
                track = self.queryApp(name: "Spotify", label: "Spotify")
            }
            if (track == nil || track?.isPlaying == false), musicRunning {
                if let appleTrack = self.queryApp(name: "Music", label: "Apple Music"), appleTrack.isPlaying {
                    track = appleTrack
                }
            }

            guard let active = track, active.isPlaying, !active.title.isEmpty else {
                DispatchQueue.main.async { self.onUpdate?("", "", false, false, false) }
                return
            }

            let key = "\(active.artist.lowercased())|\(active.title.lowercased())"
            let trackInfo = "♪  \(active.title) — \(active.artist)  (\(active.sourceApp))"

            if let lines = self.lyricsCache[key] {
                self.emitLine(for: active.position, lines: lines, trackInfo: trackInfo, fallbackTitle: active.title)
            } else {
                self.fetchSyncedLyrics(artist: active.artist, title: active.title, cacheKey: key)
                let changed = (active.title != self.lastEmittedLine)
                self.lastEmittedLine = active.title
                DispatchQueue.main.async {
                    self.onUpdate?(active.title, trackInfo, true, changed, false)
                }
            }
        }
    }

    private func queryApp(name: String, label: String) -> NowPlayingTrack? {
        let script = """
        tell application "\(name)"
            if player state is playing then
                return (name of current track) & "|||" & (artist of current track) & "|||" & (player position as string)
            end if
        end tell
        """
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
            guard let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !out.isEmpty else { return nil }
            let parts = out.components(separatedBy: "|||")
            guard parts.count == 3, let pos = Double(parts[2].replacingOccurrences(of: ",", with: ".")) else { return nil }
            return NowPlayingTrack(title: parts[0], artist: parts[1], position: pos, isPlaying: true, sourceApp: label)
        } catch {
            return nil
        }
    }

    private func fetchSyncedLyrics(artist: String, title: String, cacheKey: String) {
        if inFlightKeys.contains(cacheKey) { return }
        inFlightKeys.insert(cacheKey)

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
        req.setValue("LiveVideoWallpaper/1.3 (macOS)", forHTTPHeaderField: "User-Agent")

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
            let changed = (fallbackTitle != lastEmittedLine)
            lastEmittedLine = fallbackTitle
            DispatchQueue.main.async {
                self.onUpdate?(fallbackTitle, trackInfo, true, changed, false)
            }
            return
        }

        let t = position + 0.28
        var activeIdx = -1
        for (i, line) in lines.enumerated() {
            if line.time <= t { activeIdx = i } else { break }
        }

        let currText = activeIdx >= 0 ? lines[activeIdx].text : "♪  \(fallbackTitle)"
        let changed = (currText != lastEmittedLine)
        lastEmittedLine = currText

        // Measure lyric speed: short interval (< 2.3s) or fast word rate (> 3.0 words/sec) -> FAST LIGHTNING VIBE!
        var isFast = false
        if activeIdx >= 0 {
            let durationToNext: Double
            if activeIdx + 1 < lines.count {
                durationToNext = max(lines[activeIdx + 1].time - lines[activeIdx].time, 0.4)
            } else if activeIdx > 0 {
                durationToNext = max(lines[activeIdx].time - lines[activeIdx - 1].time, 0.4)
            } else {
                durationToNext = 4.0
            }
            let wordCount = Double(currText.split(separator: " ").count)
            let wordsPerSec = wordCount / durationToNext
            isFast = (durationToNext < 2.25) || (wordsPerSec > 3.0)
        }

        DispatchQueue.main.async {
            self.onUpdate?(currText, trackInfo, true, changed, isFast)
        }
    }
}

// MARK: - Seamless 4K Video Wallpaper View (with 3% Overscan for Glitch-Free Screen Shake)

final class VideoWallpaperView: NSView {
    let playerLayer: AVPlayerLayer

    init(frame: NSRect, player: AVQueuePlayer) {
        self.playerLayer = AVPlayerLayer(player: player)
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        playerLayer.videoGravity = .resizeAspectFill
        layer?.addSublayer(playerLayer)
        layoutPlayerOverscan()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func layoutPlayerOverscan() {
        // 3% overscan around all edges ensures shaking the screen NEVER exposes black borders!
        let padX = bounds.width * 0.03
        let padY = bounds.height * 0.03
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds.insetBy(dx: -padX, dy: -padY)
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        layoutPlayerOverscan()
    }
}

// MARK: - Shakeable Root Container View

final class ShakeableDesktopView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Subtle, punchy damped camera shake synced to music beat drops
    func shakeOnBeat(intensity: CGFloat) {
        guard let l = layer else { return }

        // Keep shake subtle & stylish (±3px to ±9px)
        let amp = 3.0 + intensity * 6.5
        let dirX: CGFloat = Bool.random() ? 1 : -1
        let dirY: CGFloat = Bool.random() ? 1 : -1

        let shakeX = CAKeyframeAnimation(keyPath: "transform.translation.x")
        shakeX.values = [0, dirX * amp, -dirX * amp * 0.65, dirX * amp * 0.35, -dirX * amp * 0.12, 0]
        shakeX.keyTimes = [0.0, 0.16, 0.36, 0.58, 0.80, 1.0]

        let shakeY = CAKeyframeAnimation(keyPath: "transform.translation.y")
        shakeY.values = [0, dirY * amp * 0.75, -dirY * amp * 0.5, dirY * amp * 0.25, 0]
        shakeY.keyTimes = [0.0, 0.20, 0.45, 0.72, 1.0]

        let group = CAAnimationGroup()
        group.animations = [shakeX, shakeY]
        group.duration = 0.24 + Double(intensity) * 0.06
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)

        l.add(group, forKey: "beatScreenShake")
    }
}

// MARK: - Desktop Wallpaper Window

final class DesktopWallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Automatic Codec Compatibility Helper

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
            if allowedVideo.contains(fourCC) { hasAllowedVideo = true } else { return false }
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
    private var rootViews: [ShakeableDesktopView] = []
    private var lightningViews: [LightningOverlayView] = []
    private var lyricsViews: [DynamicNeonLyricsView] = []
    private var queuePlayer: AVQueuePlayer?
    private var playerLooper: AVPlayerLooper?
    private var statusItem: NSStatusItem?

    private let lyricsEngine = MusicLyricsEngine()
    private let beatDetector = AudioBeatDetector()

    private var sourceVideoURL: URL?
    private var playableVideoURL: URL?
    private var isConverting: Bool = false
    private var isPaused: Bool = false
    private var isMuted: Bool = true
    private var beatShakeEnabled: Bool = true
    private var lyricsEnabled: Bool = true
    private var neonTheme: NeonTheme = .cyan

    private var currentVideoItem: NSMenuItem?
    private var pauseMenuItem: NSMenuItem?
    private var muteMenuItem: NSMenuItem?
    private var shakeMenuItem: NSMenuItem?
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
        if defaults.object(forKey: "beatShakeEnabled") != nil {
            beatShakeEnabled = defaults.bool(forKey: "beatShakeEnabled")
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

        beatDetector.onBeatDrop = { [weak self] intensity in
            guard let self = self, !self.isPaused else { return }
            if self.beatShakeEnabled {
                for root in self.rootViews {
                    root.shakeOnBeat(intensity: intensity)
                }
            }
            if self.lyricsEnabled {
                for l in self.lyricsViews {
                    l.pulseOnBeat(intensity: intensity)
                }
            }
        }
        if beatShakeEnabled {
            beatDetector.start()
        }

        lyricsEngine.onUpdate = { [weak self] curr, trackInfo, visible, lineChanged, isFast in
            guard let self = self else { return }
            for (idx, view) in self.lyricsViews.enumerated() {
                view.update(current: curr, trackInfo: trackInfo, visible: visible && self.lyricsEnabled, isFast: isFast)
                // If live system audio capture permission isn't granted yet, still give a subtle bass shake on fast lyric drops
                if lineChanged && visible && self.beatShakeEnabled && !self.beatDetector.hasLiveAudio && idx < self.rootViews.count {
                    self.rootViews[idx].shakeOnBeat(intensity: isFast ? 0.80 : 0.32)
                }
            }
        }
        lyricsEngine.setEnabled(lyricsEnabled)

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
        rootViews.removeAll()
        lightningViews.removeAll()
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

            let root = ShakeableDesktopView(frame: NSRect(origin: .zero, size: frame.size))
            root.autoresizingMask = [.width, .height]

            let videoView = VideoWallpaperView(frame: root.bounds, player: player)
            videoView.autoresizingMask = [.width, .height]
            root.addSubview(videoView)

            let lightningView = LightningOverlayView(frame: root.bounds)
            lightningView.autoresizingMask = [.width, .height]
            lightningView.theme = neonTheme
            root.addSubview(lightningView)

            let lyricsView = DynamicNeonLyricsView(frame: root.bounds)
            lyricsView.autoresizingMask = [.width, .height]
            lyricsView.applyTheme(neonTheme)
            lyricsView.onFastLyricStrike = { [weak lightningView, weak root, weak self] targetPt in
                lightningView?.strike(toward: targetPt)
                if self?.beatShakeEnabled == true {
                    root?.shakeOnBeat(intensity: 0.72)
                }
            }
            root.addSubview(lyricsView)

            window.contentView = root
            window.orderFrontRegardless()

            windows.append(window)
            rootViews.append(root)
            lightningViews.append(lightningView)
            lyricsViews.append(lyricsView)
        }

        if !isPaused { player.play() }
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
        beatDetector.stop()
    }

    @objc private func handleWake() {
        if !isPaused { queuePlayer?.play() }
        if lyricsEnabled { lyricsEngine.start() }
        if beatShakeEnabled { beatDetector.start() }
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

        let shakeItem = NSMenuItem(title: "Beat-Drop Screen Shake", action: #selector(toggleShake), keyEquivalent: "r")
        shakeItem.target = self
        menu.addItem(shakeItem)
        self.shakeMenuItem = shakeItem

        let lyrItem = NSMenuItem(title: "Dynamic Neon Lyrics", action: #selector(toggleLyrics), keyEquivalent: "l")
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
        shakeMenuItem?.state = beatShakeEnabled ? .on : .off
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

    @objc private func toggleShake() {
        beatShakeEnabled.toggle()
        defaults.set(beatShakeEnabled, forKey: "beatShakeEnabled")
        if beatShakeEnabled { beatDetector.start() } else { beatDetector.stop() }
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
        for l in lightningViews { l.theme = theme }
        for ly in lyricsViews { ly.applyTheme(theme) }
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
        beatDetector.stop()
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
