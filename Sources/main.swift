import Cocoa
import AVFoundation
import CoreAudio
import AudioToolbox
import CoreGraphics
import CoreMedia
import CryptoKit
import Metal
import SceneKit
import ScreenCaptureKit
import WebKit
import UniformTypeIdentifiers

enum ThunderSensitivity: String, CaseIterable {
    case subtle = "Subtle"
    case balanced = "Balanced"
    case intense = "Intense"

    var bassMult: Float {
        switch self {
        case .subtle:   return 3.10
        case .balanced: return 2.65
        case .intense:  return 2.25
        }
    }
    var bassFloor: Float {
        switch self {
        case .subtle:   return 0.25
        case .balanced: return 0.21
        case .intense:  return 0.16
        }
    }
    var pitchMult: Float {
        switch self {
        case .subtle:   return 3.25
        case .balanced: return 2.85
        case .intense:  return 2.35
        }
    }
    var pitchFloor: Float {
        switch self {
        case .subtle:   return 0.24
        case .balanced: return 0.20
        case .intense:  return 0.15
        }
    }
    var minSongEnergy: Float {
        switch self {
        case .subtle:   return 0.075
        case .balanced: return 0.055
        case .intense:  return 0.038
        }
    }
    var cooldown: CFTimeInterval {
        switch self {
        case .subtle:   return 9.00
        case .balanced: return 6.00
        case .intense:  return 3.20
        }
    }
}

enum StormMood: String, CaseIterable {
    case auto = "Auto (Audio-Reactive)"
    case calm = "Calm Drizzle"
    case heavy = "Heavy Thunderstorm"

    var jsValue: String {
        switch self {
        case .auto:  return "auto"
        case .calm:  return "calm"
        case .heavy: return "heavy"
        }
    }
}

// MARK: - Neon Theme Palette

enum NeonTheme: String, CaseIterable {
    case cyan = "Cyan Electric"
    case magenta = "Magenta Pulse"
    case gold = "Warm Gold"
    case white = "Pure White"

    var primaryColor: NSColor {
        switch self {
        case .cyan:    return NSColor(calibratedRed: 0.25, green: 0.96, blue: 1.00, alpha: 1.0)
        case .magenta: return NSColor(calibratedRed: 1.00, green: 0.24, blue: 0.88, alpha: 1.0)
        case .gold:    return NSColor(calibratedRed: 1.00, green: 0.84, blue: 0.30, alpha: 1.0)
        case .white:   return NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.00, alpha: 1.0)
        }
    }

    var glowColor: NSColor {
        switch self {
        case .cyan:    return NSColor(calibratedRed: 0.00, green: 0.80, blue: 1.00, alpha: 1.0)
        case .magenta: return NSColor(calibratedRed: 0.98, green: 0.06, blue: 0.80, alpha: 1.0)
        case .gold:    return NSColor(calibratedRed: 1.00, green: 0.50, blue: 0.05, alpha: 1.0)
        case .white:   return NSColor(calibratedRed: 0.65, green: 0.86, blue: 1.00, alpha: 1.0)
        }
    }
}

// MARK: - Real-Time Audio-Only System Tap Detector (CoreAudio Process Tap — NO Screen Recording Required!)

final class AudioBeatDetector: NSObject {
    var onBeatDrop: ((_ intensity: CGFloat) -> Void)?
    var onWaterBeat: ((_ intensity: CGFloat) -> Void)?
    var onWaterSizzle: ((_ level: CGFloat) -> Void)?
    var onSeaTide: ((_ level: CGFloat) -> Void)?
    var onSeaVortex: ((_ intensity: CGFloat) -> Void)?
    var onThunderPeak: ((_ intensity: CGFloat) -> Void)?
    var onGlassShimmer: ((_ intensity: CGFloat) -> Void)?
    var onEnergyUpdate: ((_ energy: CGFloat) -> Void)?
    var onStatusChange: ((_ active: Bool, _ detail: String) -> Void)?

    var sensitivity: ThunderSensitivity = .balanced

    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateDeviceID: AudioObjectID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?
    private let audioQueue = DispatchQueue(label: "com.livevideowallpaper.coreaudio", qos: .utility)
    private var isRunning = false
    private var wantRunning = false
    private(set) var hasLiveAudio = false

    private var lowPassState: Float = 0
    private var midPassState: Float = 0
    private var highPassLPState: Float = 0
    private var avgEnergy: Float = 0.002
    private var waterAvgEnergy: Float = 0.002
    private var avgBass: Float = 0.002
    private var avgHighPitch: Float = 0.002
    private var slowBassAvg: Float = 0.002
    private var slowPunchAvg: Float = 0.002
    private var recentBeatActivity: Float = 0.0
    private var smoothStormLevel: Float = 0.0
    private var smoothSizzle: Float = 0.0
    private var lastEmittedSizzle: Float = 0.0
    private var smoothTide: Float = 0.0
    private var lastEmittedTide: Float = 0.0
    private var vocalBreathCharge: Float = 0.0
    private var lastBeatTime: CFTimeInterval = 0
    private var lastWaterBeatTime: CFTimeInterval = 0
    private var lastSoundTime: CFTimeInterval = 0
    private var lastSizzleEmitTime: CFTimeInterval = 0
    private var lastTideEmitTime: CFTimeInterval = 0
    private var lastVortexTime: CFTimeInterval = 0
    private var lastThunderTime: CFTimeInterval = 0
    private var lastShimmerTime: CFTimeInterval = 0
    private var lastEnergyEmitTime: CFTimeInterval = 0
    private var beatsFiredCount = 0
    private var receivedNonZeroAudio = false

    private func writeAudioLog(_ msg: String) {
        let line = "\(Date()): \(msg)\n"
        try? line.data(using: .utf8)?.write(to: URL(fileURLWithPath: "/tmp/livevideowallpaper_audio.log"))
    }

    private func notifyStatus(_ active: Bool, _ detail: String) {
        hasLiveAudio = active
        DispatchQueue.main.async { [weak self] in
            self?.onStatusChange?(active, detail)
        }
    }

    func start(allowPrompt: Bool = false) {
        guard #available(macOS 14.2, *) else {
            writeAudioLog("CoreAudio Process Tap requires macOS 14.2+")
            notifyStatus(false, "Requires macOS 14.2+")
            return
        }

        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.wantRunning = true
            guard !self.isRunning else { return }
            self.isRunning = true
            self.receivedNonZeroAudio = false
            // Reset envelopes cleanly on start/resume so initial beats trigger immediately!
            self.avgEnergy = 0.002
            self.waterAvgEnergy = 0.002
            self.avgBass = 0.002
            self.avgHighPitch = 0.002
            self.smoothSizzle = 0.0
            self.smoothTide = 0.0
            self.vocalBreathCharge = 0.0
            self.lastBeatTime = 0
            self.lastWaterBeatTime = 0
            self.lastVortexTime = 0
            self.startCoreAudioTap()
        }
    }

    @available(macOS 14.2, *)
    private func startCoreAudioTap() {
        guard wantRunning else {
            isRunning = false
            return
        }
        // 1. Create global stereo audio-only tap (unmuted, private — NEVER asks for Screen Recording!)
        let tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        tapDesc.name = "LiveVideoWallpaper Audio Tap"
        tapDesc.muteBehavior = .unmuted
        tapDesc.isPrivate = true

        var newTapID: AudioObjectID = kAudioObjectUnknown
        let tapStatus = AudioHardwareCreateProcessTap(tapDesc, &newTapID)
        guard tapStatus == noErr, newTapID != kAudioObjectUnknown else {
            isRunning = false
            writeAudioLog("AudioHardwareCreateProcessTap failed: OSStatus=\(tapStatus)")
            notifyStatus(false, "Permission needed (Audio-Only)")
            return
        }
        self.tapID = newTapID

        // 2. Read the tap's UID string to attach it to a private aggregate device
        var tapUIDAddr = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var tapUIDCF: Unmanaged<CFString>?
        var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let uidStatus = AudioObjectGetPropertyData(newTapID, &tapUIDAddr, 0, nil, &uidSize, &tapUIDCF)
        guard uidStatus == noErr, let tapUID = tapUIDCF?.takeRetainedValue() as String? else {
            writeAudioLog("Failed reading tap UID: OSStatus=\(uidStatus)")
            teardownCoreAudioTapOnQueue()
            notifyStatus(false, "Tap UID error")
            return
        }

        // 3. Create a private, hidden aggregate device hosting ONLY our audio tap
        let aggUID = "com.livevideowallpaper.tap.\(UUID().uuidString)"
        let aggDict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "LiveVideoWallpaper Tap Device",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true
                ]
            ]
        ]

        var aggID: AudioObjectID = kAudioObjectUnknown
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDict as CFDictionary, &aggID)
        guard aggStatus == noErr, aggID != kAudioObjectUnknown else {
            writeAudioLog("AudioHardwareCreateAggregateDevice failed: OSStatus=\(aggStatus)")
            teardownCoreAudioTapOnQueue()
            notifyStatus(false, "Aggregate device error")
            return
        }
        self.aggregateDeviceID = aggID

        // 4. Attach real-time IOProc block & start streaming system audio samples!
        var procID: AudioDeviceIOProcID?
        let ioStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, audioQueue) { [weak self] _, inInputData, _, _, _ in
            self?.processAudioBufferList(inInputData)
        }
        guard ioStatus == noErr, let validProcID = procID else {
            writeAudioLog("AudioDeviceCreateIOProcIDWithBlock failed: OSStatus=\(ioStatus)")
            teardownCoreAudioTapOnQueue()
            notifyStatus(false, "IOProc attach error")
            return
        }
        self.ioProcID = validProcID

        let startStatus = AudioDeviceStart(aggID, validProcID)
        guard startStatus == noErr else {
            writeAudioLog("AudioDeviceStart failed: OSStatus=\(startStatus)")
            teardownCoreAudioTapOnQueue()
            notifyStatus(false, "Audio start failed")
            return
        }

        if !wantRunning {
            teardownCoreAudioTapOnQueue()
            return
        }

        writeAudioLog("CoreAudio Process Tap ACTIVE (audio-only, zero Screen Recording required!)")
        notifyStatus(true, "Active ✓ (Audio-Only Tap)")
    }

    private func teardownCoreAudioTapOnQueue() {
        isRunning = false
        hasLiveAudio = false
        let aggID = aggregateDeviceID
        let procID = ioProcID
        let tID = tapID
        aggregateDeviceID = kAudioObjectUnknown
        ioProcID = nil
        tapID = kAudioObjectUnknown

        if aggID != kAudioObjectUnknown {
            if let procID = procID {
                AudioDeviceStop(aggID, procID)
                AudioDeviceDestroyIOProcID(aggID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggID)
        }
        if #available(macOS 14.2, *), tID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tID)
        }
    }

    func stop() {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.wantRunning = false
            guard self.isRunning || self.aggregateDeviceID != kAudioObjectUnknown || self.tapID != kAudioObjectUnknown else { return }
            self.teardownCoreAudioTapOnQueue()
            self.notifyStatus(false, "Paused (Idle)")
        }
    }

    private func processAudioBufferList(_ listPtr: UnsafePointer<AudioBufferList>) {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: listPtr))
        guard let firstBuf = abl.first, let rawData = firstBuf.mData, firstBuf.mDataByteSize >= 4 else { return }

        let floatCount = Int(firstBuf.mDataByteSize) / MemoryLayout<Float>.size
        // Decimate by 2x (24 kHz effective rate, 12 kHz Nyquist) -> cuts real-time DSP CPU in HALF with identical beat/high-pitch tracking!
        let strideStep = max(1, Int(firstBuf.mNumberChannels)) * 2
        let samples = rawData.assumingMemoryBound(to: Float.self)

        // Tri-band real-time analyzer (alpha adjusted for 2x decimation):
        // 1. Sub-bass heavy drops (~160 Hz)
        // 2. Mid-kick punch (~200-700 Hz)
        // 3. High-pitch surges (> 1.5 kHz: soaring vocals, high guitar/synth peaks!)
        let bassAlpha: Float = 0.043
        let midAlpha: Float = 0.180
        let hiCutAlpha: Float = 0.330
        var bassSumSq: Float = 0
        var punchSumSq: Float = 0
        var highSumSq: Float = 0
        var count = 0

        var i = 0
        while i < floatCount {
            let s = samples[i]
            lowPassState += bassAlpha * (s - lowPassState)
            midPassState += midAlpha * (s - midPassState)
            highPassLPState += hiCutAlpha * (s - highPassLPState)
            let punch = midPassState - lowPassState
            let highPitch = s - highPassLPState
            bassSumSq += lowPassState * lowPassState
            punchSumSq += punch * punch
            highSumSq += highPitch * highPitch
            count += 1
            i += strideStep
        }
        guard count > 0 else { return }

        let bassRMS = sqrt(bassSumSq / Float(count))
        let punchRMS = sqrt(punchSumSq / Float(count))
        let highPitchRMS = sqrt(highSumSq / Float(count))
        let combinedRMS = bassRMS * 1.15 + punchRMS * 0.58

        if !receivedNonZeroAudio && combinedRMS > 0.0005 {
            receivedNonZeroAudio = true
            writeAudioLog(String(format: "CoreAudio Tap receiving LIVE audio signal! rms=%.4f", combinedRMS))
        }

        avgEnergy = avgEnergy * 0.94 + combinedRMS * 0.06
        avgBass = avgBass * 0.96 + bassRMS * 0.04
        avgHighPitch = avgHighPitch * 0.95 + highPitchRMS * 0.05

        // Slow musical heaviness trackers (distinguishes soft acoustic ballads from heavy bass/drum tracks!)
        slowBassAvg = slowBassAvg * 0.992 + bassRMS * 0.008
        slowPunchAvg = slowPunchAvg * 0.990 + punchRMS * 0.010
        recentBeatActivity *= 0.992

        let now = CACurrentMediaTime()

        // Detect fresh musical onset after silence (> 1.0s quiet) so initial opening beats NEVER get missed!
        let wasSilent = (now - lastSoundTime) > 1.0
        if combinedRMS > 0.010 || highPitchRMS > 0.008 {
            lastSoundTime = now
        }
        if wasSilent && combinedRMS > 0.014 {
            avgEnergy = min(avgEnergy, 0.008)
            waterAvgEnergy = min(waterAvgEnergy, 0.008)
            avgBass = min(avgBass, 0.006)
        }

        // 0. EVERY BEAT counts on the ocean water! (Fast 0.16s cooldown + low floor catches intro kicks, snares & every beat without shaking lyrics!)
        let waterBeatThreshold = max(waterAvgEnergy * 1.24, 0.018)
        let bassWaterHit = bassRMS > max(avgBass * 1.28, 0.013)
        let freshOnsetHit = wasSilent && combinedRMS > 0.015
        if (freshOnsetHit || combinedRMS > waterBeatThreshold || bassWaterHit) && (now - lastWaterBeatTime) > 0.16 {
            lastWaterBeatTime = now
            let ratio = (combinedRMS - waterAvgEnergy) / max(waterAvgEnergy, 0.016)
            let baseStrength = min(max(ratio * 0.48 + combinedRMS * 2.1, 0.0), 1.0)
            let waterIntensity = CGFloat(min(1.0, max(freshOnsetHit ? 0.48 : 0.24, baseStrength)))
            DispatchQueue.main.async { [weak self] in
                self?.onWaterBeat?(waterIntensity)
            }
        }
        waterAvgEnergy = waterAvgEnergy * 0.86 + combinedRMS * 0.14

        // 1. Selective punchy beats -> damped 3D camera & lyric shake (kept calm so lyrics stay easy to read!)
        let dropThreshold = max(avgEnergy * 1.78, 0.068)
        if combinedRMS > dropThreshold && (now - lastBeatTime) > 0.46 {
            lastBeatTime = now
            let spikeRatio = (combinedRMS - avgEnergy) / max(avgEnergy, 0.032)
            let loudnessScale = min(max((combinedRMS - 0.055) / 0.18, 0.0), 1.0)
            let raw = min(max(spikeRatio * 0.52 * loudnessScale, 0.0), 1.0)
            let intensity = CGFloat(min(1.0, pow(raw, 1.65) * 0.82))
            if intensity >= 0.18 {
                recentBeatActivity = min(1.0, recentBeatActivity + Float(intensity) * 0.42)
                beatsFiredCount += 1
                if beatsFiredCount <= 5 || beatsFiredCount % 30 == 0 {
                    writeAudioLog(String(format: "BEAT #%d intensity=%.2f storm=%.2f bass=%.4f punch=%.4f", beatsFiredCount, intensity, smoothStormLevel, slowBassAvg, slowPunchAvg))
                }
                DispatchQueue.main.async { [weak self] in
                    self?.onBeatDrop?(intensity)
                }
            }
        }

        // 1b. High notes & guitar harmonics -> sizzle the ocean water up! (~18 Hz responsive feed)
        let hiFloor: Float = 0.012
        let hiSustained = min(max((highPitchRMS - hiFloor) / 0.075, 0.0), 1.0)
        let hiSurge = highPitchRMS > max(avgHighPitch * 1.15, 0.014)
            ? min(max((highPitchRMS - avgHighPitch) / max(avgHighPitch, 0.015) * 0.72, 0.0), 1.0)
            : 0.0
        // Bright ratio boost: when high notes / electric guitar solos dominate relative to sub-bass!
        let brightnessBoost = min(max((highPitchRMS / max(bassRMS + 0.018, 0.018) - 0.55) * 0.65, 0.0), 0.55)
        let rawSizzle = min(1.0, max(hiSustained * (0.75 + brightnessBoost), hiSurge))
        if rawSizzle > smoothSizzle {
            smoothSizzle = smoothSizzle * 0.55 + rawSizzle * 0.45
        } else {
            smoothSizzle = smoothSizzle * 0.84 + rawSizzle * 0.16
        }
        if smoothSizzle < 0.012 { smoothSizzle = 0.0 }
        if (now - lastSizzleEmitTime) > 0.055 && (smoothSizzle > 0.012 || lastEmittedSizzle > 0.0) {
            lastSizzleEmitTime = now
            lastEmittedSizzle = smoothSizzle
            let szLevel = CGFloat(smoothSizzle)
            DispatchQueue.main.async { [weak self] in
                self?.onWaterSizzle?(szLevel)
            }
        }

        // 1c. Rolling Ocean Tides -> responsive deep-sea swells during musical grooves, builds & choruses! (~10 Hz)
        let fastBody = min(max((bassRMS * 1.15 + punchRMS * 0.85 - 0.014) / 0.095, 0.0), 1.0)
        let slowBody = min(max((slowBassAvg * 1.2 + slowPunchAvg * 0.9 - 0.016) / 0.085, 0.0), 1.0)
        let rawTide: Float = avgEnergy < 0.008 ? 0.0 : pow(max(fastBody * 0.55 + slowBody * 0.45, slowBody), 0.92)
        smoothTide = smoothTide * 0.88 + rawTide * 0.12
        if smoothTide < 0.01 { smoothTide = 0.0 }
        if (now - lastTideEmitTime) > 0.10 && (abs(smoothTide - lastEmittedTide) > 0.012 || (smoothTide == 0.0 && lastEmittedTide > 0.0)) {
            lastTideEmitTime = now
            lastEmittedTide = smoothTide
            let td = CGFloat(smoothTide)
            DispatchQueue.main.async { [weak self] in
                self?.onSeaTide?(td)
            }
        }

        // 1d. Swirling Sea Cyclone / Whirlpool Hole -> triggers when a soaring high-pitch vocal holds on top of their breath!
        // Requires BOTH strong vocal mid presence AND sustained elevated high-pitch harmonics (distinguishes soaring vocals from brief cymbal ticks!)
        let vocalHighPeak = highPitchRMS > max(avgHighPitch * 1.42, 0.028) && punchRMS > max(slowPunchAvg * 1.05, 0.018)
        let soaringBelt = highPitchRMS > max(avgHighPitch * 1.78, 0.042) && avgEnergy > 0.020
        if vocalHighPeak || soaringBelt {
            let boost: Float = soaringBelt ? 0.14 : 0.085
            vocalBreathCharge = min(1.0, vocalBreathCharge + boost)
        } else {
            vocalBreathCharge = max(0.0, vocalBreathCharge - 0.035)
        }
        if vocalBreathCharge >= 0.62 && (now - lastVortexTime) > 4.8 {
            lastVortexTime = now
            let vStrength = CGFloat(min(1.0, max(0.55, (highPitchRMS / max(avgHighPitch, 0.022)) * 0.48)))
            vocalBreathCharge = 0.0
            writeAudioLog(String(format: "SEA_VORTEX (HIGH_VOCAL_BREATH) str=%.2f hi=%.4f/avg=%.4f punch=%.4f", vStrength, highPitchRMS, avgHighPitch, punchRMS))
            DispatchQueue.main.async { [weak self] in
                self?.onSeaVortex?(vStrength)
            }
        }

        // Continuous song-type storm intensity feed (~4 Hz):
        // Soft/quiet/acoustic songs -> 0.0..0.22 (stopped or mild mist)
        // Mid-tempo groove          -> 0.35..0.65 (steady rain)
        // Heavy bass/rock/EDM drops -> 0.72..1.00 (intense driving thunderstorm)
        if (now - lastEnergyEmitTime) > 0.25 {
            lastEnergyEmitTime = now
            let bassScore = min(max((slowBassAvg - 0.032) / 0.135, 0.0), 1.0)
            let punchScore = min(max((slowPunchAvg - 0.022) / 0.085, 0.0), 1.0)
            let rawHeavy: Float
            if avgEnergy < 0.012 {
                // Silent / paused -> completely stop rain
                rawHeavy = 0.0
            } else {
                rawHeavy = min(1.0, bassScore * 0.45 + punchScore * 0.30 + recentBeatActivity * 0.45)
            }
            // Smooth curve: keeps soft songs very mild/stopped, ramps dramatically on heavy songs
            let shaped = pow(rawHeavy, 1.45)
            smoothStormLevel = smoothStormLevel * 0.82 + shaped * 0.18
            let level = CGFloat(smoothStormLevel)
            DispatchQueue.main.async { [weak self] in
                self?.onEnergyUpdate?(level)
            }
        }

        // 3. Snare / Hi-hat micro-shimmer along Liquid Glass edges (subtle crystalline glint, no lightning!)
        if highPitchRMS > max(avgHighPitch * 1.38, 0.028) && (now - lastShimmerTime) > 0.14 {
            lastShimmerTime = now
            let sh = CGFloat(min(1.0, max(0.25, (highPitchRMS - avgHighPitch) / max(avgHighPitch, 0.02) * 0.75)))
            DispatchQueue.main.async { [weak self] in
                self?.onGlassShimmer?(sh)
            }
        }

        // 2. Selective Thunderstruck Lightning -> ONLY during loud/heavy sections on genuine massive bass drops or soaring vocal/lead climaxes!
        let sens = sensitivity
        let songIsHeavyEnough = avgEnergy >= sens.minSongEnergy && combinedRMS >= sens.minSongEnergy * 2.2
        let heavyBassDrop = songIsHeavyEnough && bassRMS > max(avgBass * sens.bassMult, sens.bassFloor)
        let highPitchSurge = songIsHeavyEnough && highPitchRMS > max(avgHighPitch * sens.pitchMult, sens.pitchFloor)
        if (heavyBassDrop || highPitchSurge) && (now - lastThunderTime) > sens.cooldown {
            lastThunderTime = now
            let peakStrength: CGFloat = heavyBassDrop ? 1.0 : 0.88
            writeAudioLog(String(format: "THUNDERSTRUCK (%@) bass=%.4f/avg=%.4f hiPitch=%.4f/avg=%.4f",
                                 heavyBassDrop ? "HEAVY_DROP" : "HIGH_PITCH", bassRMS, avgBass, highPitchRMS, avgHighPitch))
            DispatchQueue.main.async { [weak self] in
                self?.onThunderPeak?(peakStrength)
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

        // Brief electric flash
        let flash = CALayer()
        flash.frame = bounds
        flash.backgroundColor = theme.primaryColor.withAlphaComponent(0.14).cgColor
        flash.opacity = 0
        rootLayer.addSublayer(flash)

        let flashAnim = CAKeyframeAnimation(keyPath: "opacity")
        flashAnim.values = [0.0, 1.0, 0.2, 0.9, 0.0]
        flashAnim.keyTimes = [0.0, 0.08, 0.22, 0.36, 1.0]
        flashAnim.duration = 0.30
        flashAnim.fillMode = .forwards
        flashAnim.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { flash.removeFromSuperlayer() }
        flash.add(flashAnim, forKey: "flash")
        CATransaction.commit()

        let startX = min(max(target.x + CGFloat.random(in: -240...240), 40), bounds.width - 40)
        let startPt = CGPoint(x: startX, y: bounds.height + 10)
        let mainPath = buildBoltPath(from: startPt, to: target, segments: 11, jitter: 56, addBranches: true)

        let glowBolt = CAShapeLayer()
        glowBolt.frame = bounds
        glowBolt.path = mainPath
        glowBolt.fillColor = NSColor.clear.cgColor
        glowBolt.strokeColor = theme.primaryColor.cgColor
        glowBolt.lineWidth = 5.5
        glowBolt.lineCap = .round
        glowBolt.lineJoin = .round
        glowBolt.shadowColor = theme.glowColor.cgColor
        glowBolt.shadowRadius = 24
        glowBolt.shadowOpacity = 1.0
        glowBolt.shadowOffset = .zero

        let coreBolt = CAShapeLayer()
        coreBolt.frame = bounds
        coreBolt.path = mainPath
        coreBolt.fillColor = NSColor.clear.cgColor
        coreBolt.strokeColor = NSColor.white.cgColor
        coreBolt.lineWidth = 2.0
        coreBolt.lineCap = .round
        coreBolt.lineJoin = .round

        rootLayer.addSublayer(glowBolt)
        rootLayer.addSublayer(coreBolt)

        let flicker = CAKeyframeAnimation(keyPath: "opacity")
        flicker.values = [0.0, 1.0, 0.25, 1.0, 0.5, 0.0]
        flicker.keyTimes = [0.0, 0.06, 0.18, 0.32, 0.60, 1.0]
        flicker.duration = 0.38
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

        if addBranches {
            for idx in stride(from: 2, to: points.count - 2, by: 3) {
                let origin = points[idx]
                let dirX: CGFloat = Bool.random() ? 1 : -1
                let branchEnd = CGPoint(
                    x: origin.x + dirX * CGFloat.random(in: 80...180),
                    y: origin.y - CGFloat.random(in: 65...150)
                )
                path.addPath(buildBoltPath(from: origin, to: branchEnd, segments: 4, jitter: 22, addBranches: false))
            }
        }
        return path
    }
}

// MARK: - Pure CoreAnimation Retina Neon Lyrics Overlay (100% Reliable & Crisp!)

final class DynamicNeonLyricsView: NSView {
    var onFastLyricStrike: ((CGPoint) -> Void)?

    private var theme: NeonTheme = .cyan
    private var activeGroupLayer: CALayer?
    private let trackLayer = CATextLayer()
    private var lastLineText: String = ""
    private var lastWasFast: Bool = false
    private var slotIndex: Int = 0
    private(set) var lastAnchorPoint: CGPoint = .zero

    private let slots: [(x: CGFloat, y: CGFloat, tilt: CGFloat)] = [
        (0.50, 0.34,  0.0),
        (0.32, 0.64, -2.5),
        (0.68, 0.58,  2.2),
        (0.47, 0.72, -1.3),
        (0.64, 0.36,  1.8),
        (0.35, 0.40, -1.8)
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setupTrackLayer()
        layer?.opacity = 0.0
    }

    required init?(coder: NSCoder) { fatalError() }

    private var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
    }

    private func setupTrackLayer() {
        trackLayer.alignmentMode = .center
        trackLayer.isWrapped = false
        trackLayer.truncationMode = .end
        trackLayer.contentsScale = backingScale
        trackLayer.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        trackLayer.fontSize = 14
        trackLayer.foregroundColor = NSColor.white.withAlphaComponent(0.82).cgColor
        trackLayer.shadowColor = theme.glowColor.cgColor
        trackLayer.shadowRadius = 10
        trackLayer.shadowOpacity = 0.9
        trackLayer.shadowOffset = .zero
        layer?.addSublayer(trackLayer)
    }

    override func layout() {
        super.layout()
        let w = min(bounds.width * 0.80, 960)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.contentsScale = backingScale
        trackLayer.frame = CGRect(x: (bounds.width - w) * 0.5, y: max(bounds.height * 0.065, 58), width: w, height: 26)
        CATransaction.commit()
    }

    func applyTheme(_ newTheme: NeonTheme) {
        theme = newTheme
        trackLayer.shadowColor = theme.glowColor.cgColor
        if !lastLineText.isEmpty {
            let text = lastLineText
            let wasFast = lastWasFast
            lastLineText = ""
            showDynamicLine(text, isFast: wasFast)
        }
    }

    func pulseOnBeat(intensity: CGFloat) {
        guard let g = activeGroupLayer else { return }
        let scaleAmt = 1.0 + 0.06 * intensity
        let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
        pulse.values = [1.0, scaleAmt, 1.0]
        pulse.keyTimes = [0.0, 0.22, 1.0]
        pulse.duration = 0.28
        pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
        g.add(pulse, forKey: "beatPulse")
    }

    func update(current: String, trackInfo: String, visible: Bool, isFast: Bool) {
        guard let root = layer else { return }

        if !visible {
            if root.opacity > 0.01 {
                let fadeOut = CABasicAnimation(keyPath: "opacity")
                fadeOut.fromValue = root.opacity
                fadeOut.toValue = 0.0
                fadeOut.duration = 0.5
                root.opacity = 0.0
                root.add(fadeOut, forKey: "visFade")
            }
            return
        }

        if root.opacity < 0.99 {
            let fadeIn = CABasicAnimation(keyPath: "opacity")
            fadeIn.fromValue = root.opacity
            fadeIn.toValue = 1.0
            fadeIn.duration = 0.4
            root.opacity = 1.0
            root.add(fadeIn, forKey: "visFade")
        }

        trackLayer.string = trackInfo

        if current != lastLineText && !current.isEmpty {
            showDynamicLine(current, isFast: isFast)
        }
    }

    private func showDynamicLine(_ text: String, isFast: Bool) {
        guard let root = layer else { return }
        lastLineText = text
        lastWasFast = isFast

        // Smoothly exit the previous lyric
        if let old = activeGroupLayer {
            activeGroupLayer = nil
            let dur = isFast ? 0.26 : 0.95
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = old.presentation()?.opacity ?? 1.0
            fade.toValue = 0.0
            fade.duration = dur

            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = 0.0
            rise.toValue = isFast ? 22.0 : 52.0
            rise.duration = dur

            let exitGroup = CAAnimationGroup()
            exitGroup.animations = [fade, rise]
            exitGroup.duration = dur
            exitGroup.timingFunction = CAMediaTimingFunction(name: .easeOut)
            exitGroup.fillMode = .forwards
            exitGroup.isRemovedOnCompletion = false

            CATransaction.begin()
            CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
            old.add(exitGroup, forKey: "exitLyric")
            CATransaction.commit()
        }

        let slot = slots[slotIndex % slots.count]
        slotIndex += 1

        let boxW = min(bounds.width * 0.60, 860)
        let boxH: CGFloat = 150
        let cx = min(max(bounds.width * slot.x, boxW * 0.5 + 40), bounds.width - boxW * 0.5 - 40)
        let cy = min(max(bounds.height * slot.y, boxH * 0.5 + 100), bounds.height - boxH * 0.5 - 65)
        lastAnchorPoint = CGPoint(x: cx, y: cy)

        let group = CALayer()
        group.bounds = CGRect(x: 0, y: 0, width: boxW, height: boxH)
        group.position = CGPoint(x: cx, y: cy)
        group.contentsScale = backingScale

        let fontSize: CGFloat = isFast ? 44 : 38
        let font = NSFont.systemFont(ofSize: fontSize, weight: isFast ? .black : .bold)
        let scale = backingScale

        // Outer neon bloom text layer
        let glowText = CATextLayer()
        glowText.frame = group.bounds
        glowText.contentsScale = scale
        glowText.alignmentMode = .center
        glowText.isWrapped = true
        glowText.font = font
        glowText.fontSize = fontSize
        glowText.string = text
        glowText.foregroundColor = theme.primaryColor.cgColor
        glowText.shadowColor = theme.glowColor.cgColor
        glowText.shadowRadius = isFast ? 28 : 20
        glowText.shadowOpacity = 1.0
        glowText.shadowOffset = .zero
        group.addSublayer(glowText)

        // Blazing white-hot core text layer
        let coreText = CATextLayer()
        coreText.frame = group.bounds
        coreText.contentsScale = scale
        coreText.alignmentMode = .center
        coreText.isWrapped = true
        coreText.font = font
        coreText.fontSize = fontSize
        coreText.string = text
        coreText.foregroundColor = NSColor.white.cgColor
        coreText.shadowColor = theme.primaryColor.cgColor
        coreText.shadowRadius = isFast ? 12 : 8
        coreText.shadowOpacity = 1.0
        coreText.shadowOffset = .zero
        group.addSublayer(coreText)

        // Apply subtle stylish rotation cleanly via CATransform3D
        let rad = (isFast ? slot.tilt * 1.4 : slot.tilt * 0.85) * .pi / 180.0
        group.transform = CATransform3DMakeRotation(rad, 0, 0, 1)

        root.addSublayer(group)
        activeGroupLayer = group

        if isFast {
            // FAST / HYPE LYRIC: Electric neon flash + lightning strike!
            let flash = CAKeyframeAnimation(keyPath: "opacity")
            flash.values = [0.0, 1.0, 0.3, 1.0]
            flash.keyTimes = [0.0, 0.25, 0.52, 1.0]
            flash.duration = 0.22
            group.opacity = 1.0
            group.add(flash, forKey: "fastFlash")

            let pop = CAKeyframeAnimation(keyPath: "transform.scale")
            pop.values = [0.84, 1.09, 1.0]
            pop.keyTimes = [0.0, 0.42, 1.0]
            pop.duration = 0.24
            pop.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.add(pop, forKey: "fastPop")

            onFastLyricStrike?(lastAnchorPoint)
        } else {
            // SLOW SONG: Ultra-soft dreamy ethereal entrance + calm float
            let fadeIn = CABasicAnimation(keyPath: "opacity")
            fadeIn.fromValue = 0.0
            fadeIn.toValue = 1.0
            fadeIn.duration = 1.15
            fadeIn.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.opacity = 1.0
            group.add(fadeIn, forKey: "softFade")

            let driftIn = CABasicAnimation(keyPath: "transform.translation.y")
            driftIn.fromValue = -28.0
            driftIn.toValue = 0.0
            driftIn.duration = 1.15
            driftIn.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.add(driftIn, forKey: "softDrift")

            let gentleFloat = CABasicAnimation(keyPath: "transform.translation.y")
            gentleFloat.fromValue = 0.0
            gentleFloat.toValue = 12.0
            gentleFloat.duration = 3.4
            gentleFloat.beginTime = CACurrentMediaTime() + 1.15
            gentleFloat.autoreverses = true
            gentleFloat.repeatCount = .infinity
            gentleFloat.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            group.add(gentleFloat, forKey: "gentleFloat")
        }
    }
}

// MARK: - Synced Lyrics Engine (Spotify & Apple Music + Whole-Word Timing for Hindi & English)

struct WordTiming: Codable {
    let text: String
    let startTime: Double
    let endTime: Double
}

struct LyricPhrasePayload: Codable {
    let trackKey: String
    let phraseId: Int
    let words: [WordTiming]
    let lineEnd: Double
    let songPos: Double
    let isPlaying: Bool
    let visible: Bool
}

struct LyricLine {
    let time: Double
    let text: String
    let wordTimings: [WordTiming]? // Populated if enhanced <mm:ss.xx> word timestamps exist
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
    var onPhraseUpdate: ((_ payloadJSON: String, _ trackInfo: String, _ visible: Bool) -> Void)?

    private var timer: Timer?
    private let cacheLock = NSLock()
    private var lyricsCache: [String: [LyricLine]] = [:]
    private var inFlightKeys: Set<String> = []
    private var trackFirstSeen: [String: CFTimeInterval] = [:]
    private var isEnabled: Bool = true
    private var isSuspended: Bool = false
    private var isPollInFlight: Bool = false
    private var hasEmittedHidden: Bool = false
    private var lastEmittedLine: String = ""
    private(set) var isPlayingMusic: Bool = false
    private(set) var currentTrackIsFast: Bool = false

    private static var diskCacheDir: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LiveVideoWallpaper/lyrics_cache")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func diskCacheURL(for cacheKey: String) -> URL {
        let digest = SHA256.hash(data: Data(cacheKey.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return diskCacheDir.appendingPathComponent("\(digest).lrc")
    }

    func start() {
        isSuspended = false
        timer?.invalidate()
        timer = nil
        guard isEnabled else { return }
        pollNowPlaying()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        isPlayingMusic = false
        isPollInFlight = false
        if !hasEmittedHidden {
            hasEmittedHidden = true
            DispatchQueue.main.async { self.onUpdate?("", "", false, false, false) }
            emitHiddenPayload()
        }
    }

    /// Suspends all osascript polling while desktop is covered or wallpaper is paused (0% CPU!)
    func suspend() {
        isSuspended = true
        timer?.invalidate()
        timer = nil
    }

    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        guard isEnabled else { return }
        timer?.invalidate()
        timer = nil
        pollNowPlaying()
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if enabled && !isSuspended { start() } else { stop() }
    }

    private func scheduleNextPoll(after interval: TimeInterval) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isEnabled, !self.isSuspended else { return }
            self.timer?.invalidate()
            let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
                self?.pollNowPlaying()
            }
            t.tolerance = min(interval * 0.25, 0.5)
            self.timer = t
        }
    }

    private func emitHiddenPayload() {
        let p = LyricPhrasePayload(trackKey: "", phraseId: -1, words: [], lineEnd: 0, songPos: 0, isPlaying: false, visible: false)
        if let data = try? JSONEncoder().encode(p), let json = String(data: data, encoding: .utf8) {
            DispatchQueue.main.async { self.onPhraseUpdate?(json, "", false) }
        }
    }

    private func isAppRunning(_ bundleID: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    private func pollNowPlaying() {
        guard isEnabled, !isSuspended, !isPollInFlight else { return }

        let spotifyRunning = isAppRunning("com.spotify.client")
        let musicRunning = isAppRunning("com.apple.Music")

        if !spotifyRunning && !musicRunning {
            isPlayingMusic = false
            if !hasEmittedHidden {
                hasEmittedHidden = true
                DispatchQueue.main.async { self.onUpdate?("", "", false, false, false) }
                emitHiddenPayload()
            }
            // Neither music app is open — check slowly (every 3.0s, zero osascript spawned!)
            scheduleNextPoll(after: 3.0)
            return
        }

        isPollInFlight = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            defer { self.isPollInFlight = false }
            guard self.isEnabled, !self.isSuspended else { return }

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
                self.isPlayingMusic = false
                if !self.hasEmittedHidden {
                    self.hasEmittedHidden = true
                    DispatchQueue.main.async { self.onUpdate?("", "", false, false, false) }
                    self.emitHiddenPayload()
                }
                // Music app is open but paused — back off to 2.0s to save battery!
                self.scheduleNextPoll(after: 2.0)
                return
            }

            self.isPlayingMusic = true
            self.hasEmittedHidden = false
            let key = "\(active.artist.lowercased())|\(active.title.lowercased())"
            let trackInfo = "♪  \(active.title) — \(active.artist)  (\(active.sourceApp))"

            self.cacheLock.lock()
            var cachedLines = self.lyricsCache[key]
            if self.trackFirstSeen[key] == nil {
                self.trackFirstSeen[key] = CACurrentMediaTime()
            }
            let seenSince = CACurrentMediaTime() - (self.trackFirstSeen[key] ?? CACurrentMediaTime())
            self.cacheLock.unlock()

            // Instant < 1ms on-disk LRC cache hit -> NEVER misses first initial lyrics!
            if cachedLines == nil {
                let diskURL = Self.diskCacheURL(for: key)
                if let rawLRC = try? String(contentsOf: diskURL, encoding: .utf8), !rawLRC.isEmpty {
                    let parsed = self.parseLRC(rawLRC)
                    self.cacheLock.lock()
                    self.lyricsCache[key] = parsed
                    self.cacheLock.unlock()
                    cachedLines = parsed
                }
            }

            if let lines = cachedLines {
                self.emitLine(trackKey: key, position: active.position, lines: lines, trackInfo: trackInfo, fallbackTitle: active.title)
            } else {
                self.fetchSyncedLyrics(artist: active.artist, title: active.title, cacheKey: key)
                // Brief 0.45s grace before showing song title fallback so fast fetches jump straight to lyric #0!
                if seenSince >= 0.45 {
                    let changed = (active.title != self.lastEmittedLine)
                    self.lastEmittedLine = active.title
                    DispatchQueue.main.async {
                        self.onUpdate?(active.title, trackInfo, true, changed, false)
                    }
                    let fallbackWords = Self.spreadWholeWords(text: active.title, start: max(0, active.position - 0.1), duration: 4.0)
                    let payload = LyricPhrasePayload(trackKey: key, phraseId: 999999, words: fallbackWords, lineEnd: active.position + 10.0, songPos: active.position, isPlaying: true, visible: true)
                    if let data = try? JSONEncoder().encode(payload), let json = String(data: data, encoding: .utf8) {
                        DispatchQueue.main.async { self.onPhraseUpdate?(json, trackInfo, true) }
                    }
                }
            }
            // Playing smoothly: poll at crisp 0.25s via fast in-process NSAppleScript (paused to 0% when desktop is covered!)
            self.scheduleNextPoll(after: 0.25)
        }
    }

    private let scriptQueue = DispatchQueue(label: "com.livevideowallpaper.applescript", qos: .utility)
    private var compiledScripts: [String: NSAppleScript] = [:]

    private func queryApp(name: String, label: String) -> NowPlayingTrack? {
        let src = """
        tell application "\(name)"
            if player state is playing then
                return (name of current track) & "|||" & (artist of current track) & "|||" & (player position as string)
            end if
        end tell
        """
        var hadError = false
        var out: String? = scriptQueue.sync {
            let script: NSAppleScript
            if let cached = compiledScripts[name] {
                script = cached
            } else {
                guard let created = NSAppleScript(source: src) else { hadError = true; return nil }
                created.compileAndReturnError(nil)
                compiledScripts[name] = created
                script = created
            }
            var err: NSDictionary?
            let res = script.executeAndReturnError(&err)
            if err != nil {
                hadError = true
                return nil
            }
            return res.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Fallback to /usr/bin/osascript if in-process NSAppleScript ever encounters a TCC/OSA error
        if hadError {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", src]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            if (try? proc.run()) != nil {
                proc.waitUntilExit()
                if proc.terminationStatus == 0 {
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        guard let str = out, !str.isEmpty else { return nil }
        let parts = str.components(separatedBy: "|||")
        guard parts.count == 3, let pos = Double(parts[2].replacingOccurrences(of: ",", with: ".")) else { return nil }
        return NowPlayingTrack(title: parts[0], artist: parts[1], position: pos, isPlaying: true, sourceApp: label)
    }

    private func fetchSyncedLyrics(artist: String, title: String, cacheKey: String) {
        cacheLock.lock()
        if inFlightKeys.contains(cacheKey) {
            cacheLock.unlock()
            return
        }
        inFlightKeys.insert(cacheKey)
        cacheLock.unlock()

        // Strip parentheticals, brackets, and "- From ..." / "- Remastered" suffixes for better matching
        let cleanTitle = title
            .replacingOccurrences(of: #"\s*[\(\[].*?[\)\]]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+-\s+(From|Remaster|Radio|Bonus|Deluxe|Live|Acoustic|Version).*$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = cleanTitle.isEmpty ? title : cleanTitle
        let primaryArtist = artist
            .components(separatedBy: CharacterSet(charactersIn: ",&"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? artist

        let finishFetch: ([LyricLine], String?) -> Void = { [weak self] parsed, rawLRC in
            guard let self = self else { return }
            if let lrc = rawLRC, !parsed.isEmpty {
                try? lrc.write(to: Self.diskCacheURL(for: cacheKey), atomically: true, encoding: .utf8)
            }
            self.cacheLock.lock()
            self.lyricsCache[cacheKey] = parsed
            self.inFlightKeys.remove(cacheKey)
            self.cacheLock.unlock()
            // Immediately emit synced lyrics on arrival instead of waiting for the next poll!
            DispatchQueue.main.async { [weak self] in
                self?.pollNowPlaying()
            }
        }

        let runSearchFallback: () -> Void = { [weak self] in
            guard let self = self else { return }
            var sComps = URLComponents(string: "https://lrclib.net/api/search")!
            sComps.queryItems = [
                URLQueryItem(name: "q", value: "\(effectiveTitle) \(primaryArtist)")
            ]
            guard let sURL = sComps.url else {
                finishFetch([], nil)
                return
            }
            var sReq = URLRequest(url: sURL, timeoutInterval: 6)
            sReq.setValue("LiveVideoWallpaper/2.0 (macOS)", forHTTPHeaderField: "User-Agent")
            URLSession.shared.dataTask(with: sReq) { data, _, _ in
                if let data = data,
                   let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                    for item in arr {
                        if let synced = item["syncedLyrics"] as? String, !synced.isEmpty {
                            let parsed = self.parseLRC(synced)
                            if !parsed.isEmpty {
                                finishFetch(parsed, synced)
                                return
                            }
                        }
                    }
                }
                finishFetch([], nil)
            }.resume()
        }

        var comps = URLComponents(string: "https://lrclib.net/api/get")!
        comps.queryItems = [
            URLQueryItem(name: "artist_name", value: primaryArtist),
            URLQueryItem(name: "track_name", value: effectiveTitle)
        ]

        guard let url = comps.url else {
            runSearchFallback()
            return
        }

        var req = URLRequest(url: url, timeoutInterval: 6)
        req.setValue("LiveVideoWallpaper/2.0 (macOS)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self = self else { return }
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let synced = json["syncedLyrics"] as? String, !synced.isEmpty {
                let parsed = self.parseLRC(synced)
                if !parsed.isEmpty {
                    finishFetch(parsed, synced)
                    return
                }
            }
            // /api/get missed (common for Hindi/Bollywood multi-artist tracks!) -> search fallback!
            runSearchFallback()
        }.resume()
    }

    private func parseLRC(_ lrc: String) -> [LyricLine] {
        var result: [LyricLine] = []
        let lineRegex = try? NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]\s*(.*)"#)
        let wordRegex = try? NSRegularExpression(pattern: #"<(\d+):(\d+(?:\.\d+)?)>\s*([^<]+)"#)

        for rawLine in lrc.components(separatedBy: .newlines) {
            let ns = rawLine as NSString
            guard let match = lineRegex?.firstMatch(in: rawLine, range: NSRange(location: 0, length: ns.length)),
                  match.numberOfRanges == 4,
                  let mins = Double(ns.substring(with: match.range(at: 1))),
                  let secs = Double(ns.substring(with: match.range(at: 2))) else { continue }

            let rawBody = ns.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
            if rawBody.isEmpty { continue }

            // Check for enhanced word-level LRC timestamps (<mm:ss.xx> word)
            let bodyNS = rawBody as NSString
            let wMatches = wordRegex?.matches(in: rawBody, range: NSRange(location: 0, length: bodyNS.length)) ?? []
            var explicitWords: [WordTiming]? = nil
            var cleanText = rawBody

            if !wMatches.isEmpty {
                var wt: [WordTiming] = []
                for (wi, wm) in wMatches.enumerated() where wm.numberOfRanges == 4 {
                    if let wMin = Double(bodyNS.substring(with: wm.range(at: 1))),
                       let wSec = Double(bodyNS.substring(with: wm.range(at: 2))) {
                        let wStart = wMin * 60.0 + wSec
                        let wStr = bodyNS.substring(with: wm.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !wStr.isEmpty {
                            let nextT: Double
                            if wi + 1 < wMatches.count,
                               let nMin = Double(bodyNS.substring(with: wMatches[wi + 1].range(at: 1))),
                               let nSec = Double(bodyNS.substring(with: wMatches[wi + 1].range(at: 2))) {
                                nextT = nMin * 60.0 + nSec
                            } else {
                                nextT = wStart + 0.5
                            }
                            wt.append(WordTiming(text: wStr, startTime: wStart, endTime: max(nextT, wStart + 0.15)))
                        }
                    }
                }
                if !wt.isEmpty {
                    explicitWords = wt
                    cleanText = wt.map { $0.text }.joined(separator: " ")
                }
            }

            result.append(LyricLine(time: mins * 60.0 + secs, text: cleanText, wordTimings: explicitWords))
        }
        return result.sorted { $0.time < $1.time }
    }

    /// Spreads WHOLE words (preserving Hindi/Devanagari vowel marks & conjuncts!) across a line's duration.
    static func spreadWholeWords(text: String, start: Double, duration: Double) -> [WordTiming] {
        // Split strictly on whitespace so grapheme clusters, matras, and Devanagari conjuncts stay 100% intact!
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return [] }

        // Reserve ~0.28s at the end for clean phrase fade-out before the next phrase arrives
        let activeSpan = max(min(duration - 0.28, duration * 0.85), 0.45)
        let weights = tokens.map { Double(max($0.count, 2)) + 1.5 }
        let totalWeight = weights.reduce(0, +)

        var out: [WordTiming] = []
        var cursor = start
        for (i, word) in tokens.enumerated() {
            let slice = activeSpan * (weights[i] / totalWeight)
            out.append(WordTiming(text: word, startTime: cursor, endTime: cursor + slice))
            cursor += slice
        }
        return out
    }

    private func emitLine(trackKey: String, position: Double, lines: [LyricLine], trackInfo: String, fallbackTitle: String) {
        if lines.isEmpty {
            let changed = (fallbackTitle != lastEmittedLine)
            lastEmittedLine = fallbackTitle
            currentTrackIsFast = false
            DispatchQueue.main.async {
                self.onUpdate?(fallbackTitle, trackInfo, true, changed, false)
            }
            let fw = Self.spreadWholeWords(text: fallbackTitle, start: max(0, position - 0.1), duration: 4.5)
            let p = LyricPhrasePayload(trackKey: trackKey, phraseId: 888888, words: fw, lineEnd: position + 12.0, songPos: position, isPlaying: true, visible: true)
            if let data = try? JSONEncoder().encode(p), let json = String(data: data, encoding: .utf8) {
                DispatchQueue.main.async { self.onPhraseUpdate?(json, trackInfo, true) }
            }
            return
        }

        // Slightly generous 0.26s lead-in so first initial lyrics start materializing right on the first syllable!
        let t = position + 0.26
        var activeIdx = -1
        for (i, line) in lines.enumerated() {
            if line.time <= t { activeIdx = i } else { break }
        }
        // If lyric #0 is about to start (< 1.2s away), skip flashing the song title so lyric #0 is NEVER clipped!
        if activeIdx == -1, let firstTime = lines.first?.time, (firstTime - position) < 1.2 {
            activeIdx = 0
        }

        let currText = activeIdx >= 0 ? lines[activeIdx].text : "♪  \(fallbackTitle)"
        let changed = (currText != lastEmittedLine)
        lastEmittedLine = currText

        var isFast = false
        var lineDuration = 3.8
        var lineStart = position
        // When showing song title during instrumental intro (activeIdx == -1), hold cleanly until right before lyric #0!
        var lineEnd = (lines.first?.time ?? (position + 4.5))
        if activeIdx >= 0 {
            lineStart = lines[activeIdx].time
            if activeIdx + 1 < lines.count {
                lineEnd = lines[activeIdx + 1].time
                lineDuration = max(lineEnd - lineStart, 0.7)
            } else {
                lineDuration = 4.2
                lineEnd = lineStart + lineDuration
            }
            let wordCount = Double(currText.split(separator: " ").count)
            let wordsPerSec = wordCount / max(lineDuration, 0.4)
            isFast = (lineDuration < 2.4) || (wordsPerSec > 2.8)
        }
        currentTrackIsFast = isFast

        let words: [WordTiming]
        if activeIdx >= 0, let explicit = lines[activeIdx].wordTimings {
            words = explicit
        } else if activeIdx >= 0 {
            words = Self.spreadWholeWords(text: currText, start: lineStart, duration: lineDuration)
        } else {
            // Show song name quickly & cleanly during instrumental intro, fading out right before lyric #0 starts
            let introSpan = min(max(lineEnd - position - 0.35, 0.8), 2.8)
            words = Self.spreadWholeWords(text: fallbackTitle, start: max(0, position - 0.15), duration: introSpan)
        }

        let payload = LyricPhrasePayload(
            trackKey: trackKey,
            phraseId: activeIdx >= 0 ? activeIdx : -2,
            words: words,
            lineEnd: lineEnd,
            songPos: position,
            isPlaying: true,
            visible: true
        )

        DispatchQueue.main.async {
            self.onUpdate?(currText, trackInfo, true, changed, isFast)
            if let data = try? JSONEncoder().encode(payload), let json = String(data: data, encoding: .utf8) {
                self.onPhraseUpdate?(json, trackInfo, true)
            }
        }
    }
}

// MARK: - Seamless 4K Video Wallpaper View (with 3.5% Overscan for Glitch-Free Screen Shake)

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
        let padX = bounds.width * 0.035
        let padY = bounds.height * 0.035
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

    /// Dynamic camera shake strictly proportional to drop intensity (whisper on soft kicks, punchy on heavy drops)
    func shakeOnBeat(intensity: CGFloat) {
        guard let l = layer, intensity >= 0.08 else { return }

        let amp = 1.5 + intensity * 12.5
        let dirX: CGFloat = Bool.random() ? 1 : -1
        let dirY: CGFloat = Bool.random() ? 1 : -1

        let shakeX = CAKeyframeAnimation(keyPath: "transform.translation.x")
        shakeX.values = [0, dirX * amp, -dirX * amp * 0.60, dirX * amp * 0.30, -dirX * amp * 0.10, 0]
        shakeX.keyTimes = [0.0, 0.16, 0.36, 0.58, 0.80, 1.0]

        let shakeY = CAKeyframeAnimation(keyPath: "transform.translation.y")
        shakeY.values = [0, dirY * amp * 0.70, -dirY * amp * 0.45, dirY * amp * 0.20, 0]
        shakeY.keyTimes = [0.0, 0.20, 0.45, 0.72, 1.0]

        let zoom = CAKeyframeAnimation(keyPath: "transform.scale")
        zoom.values = [1.0, 1.0 + 0.016 * intensity, 1.0]
        zoom.keyTimes = [0.0, 0.22, 1.0]

        let group = CAAnimationGroup()
        group.animations = [shakeX, shakeY, zoom]
        group.duration = 0.22 + Double(intensity) * 0.08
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
    private var stormViews: [StormPrismWebView] = []
    private var prismViews: [PrismSceneView] = []
    private var songInfoViews: [SongInfoOverlayView] = []
    private var lightningViews: [LightningOverlayView] = []
    private var lyricsViews: [DynamicNeonLyricsView] = []
    private var queuePlayer: AVQueuePlayer?
    private var playerLooper: AVPlayerLooper?
    private var statusItem: NSStatusItem?

    private let lyricsEngine = MusicLyricsEngine()
    private let beatDetector = AudioBeatDetector()
    private var occlusionTimer: Timer?
    private var isDesktopCovered: Bool = false
    private var lastScreenFrames: [NSRect] = []
    private var screenChangeWorkItem: DispatchWorkItem?

    private var useStormWebMode: Bool = true
    private var use3DPrismMode: Bool = false
    private var webDirURL: URL?
    private var prismGLBURL: URL?
    private var sourceVideoURL: URL?
    private var playableVideoURL: URL?
    private var isConverting: Bool = false
    private var isPaused: Bool = false
    private var isMuted: Bool = true
    private var beatShakeEnabled: Bool = true
    private var lyricsEnabled: Bool = true
    private var stormSoundEnabled: Bool = false
    private var stormMood: StormMood = .auto
    private var thunderSensitivity: ThunderSensitivity = .balanced
    private var audioStatusText: String = "Live Audio: Starting…"
    private var neonTheme: NeonTheme = .cyan

    private var currentVideoItem: NSMenuItem?
    private var powerStatusItem: NSMenuItem?
    private var audioStatusItem: NSMenuItem?
    private var stormModeMenuItem: NSMenuItem?
    private var prismModeMenuItem: NSMenuItem?
    private var videoModeMenuItem: NSMenuItem?
    private var pauseMenuItem: NSMenuItem?
    private var muteMenuItem: NSMenuItem?
    private var stormSoundMenuItem: NSMenuItem?
    private var shakeMenuItem: NSMenuItem?
    private var lyricsMenuItem: NSMenuItem?
    private var stormMoodMenuItems: [StormMood: NSMenuItem] = [:]
    private var thunderSensMenuItems: [ThunderSensitivity: NSMenuItem] = [:]
    private var themeMenuItems: [NeonTheme: NSMenuItem] = [:]
    private var launchAtLoginItem: NSMenuItem?

    private let launchAgentLabel = "com.livevideowallpaper.app"
    private let defaults = UserDefaults.standard

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    init(initialVideoPath: String?, initialPrismPath: String?, initialStormMode: Bool) {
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
        if let savedMood = defaults.string(forKey: "stormMood"),
           let parsedMood = StormMood(rawValue: savedMood) {
            stormMood = parsedMood
        }
        if let savedSens = defaults.string(forKey: "thunderSensitivity"),
           let parsedSens = ThunderSensitivity(rawValue: savedSens) {
            thunderSensitivity = parsedSens
        }
        beatDetector.sensitivity = thunderSensitivity

        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("web"),
           FileManager.default.fileExists(atPath: resURL.appendingPathComponent("prism_storm.html").path) {
            self.webDirURL = resURL
        }

        if let p = initialPrismPath, FileManager.default.fileExists(atPath: p) {
            self.prismGLBURL = URL(fileURLWithPath: p)
            self.use3DPrismMode = true
            self.useStormWebMode = false
            defaults.set(true, forKey: "use3DPrismMode")
            defaults.set(false, forKey: "useStormWebMode")
            defaults.set(p, forKey: "prismPath")
        } else if let bundled = Bundle.main.url(forResource: "glass-prism", withExtension: "glb") {
            self.prismGLBURL = bundled
            self.use3DPrismMode = defaults.bool(forKey: "use3DPrismMode")
        } else if let savedP = defaults.string(forKey: "prismPath"), FileManager.default.fileExists(atPath: savedP) {
            self.prismGLBURL = URL(fileURLWithPath: savedP)
            self.use3DPrismMode = defaults.bool(forKey: "use3DPrismMode")
        }

        if initialStormMode, self.webDirURL != nil {
            self.useStormWebMode = true
            self.use3DPrismMode = false
            defaults.set(true, forKey: "useStormWebMode")
            defaults.set(false, forKey: "use3DPrismMode")
        } else if let path = initialVideoPath, FileManager.default.fileExists(atPath: path) {
            self.sourceVideoURL = URL(fileURLWithPath: path)
            self.use3DPrismMode = false
            self.useStormWebMode = false
            defaults.set(false, forKey: "use3DPrismMode")
            defaults.set(false, forKey: "useStormWebMode")
            defaults.set(path, forKey: "videoPath")
        } else {
            if let savedPath = defaults.string(forKey: "videoPath"),
               FileManager.default.fileExists(atPath: savedPath) {
                self.sourceVideoURL = URL(fileURLWithPath: savedPath)
            }
            if defaults.object(forKey: "useStormWebMode") != nil {
                self.useStormWebMode = defaults.bool(forKey: "useStormWebMode") && (self.webDirURL != nil)
            } else {
                self.useStormWebMode = (self.webDirURL != nil)
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusBar()
        registerSystemObservers()
        startDesktopOcclusionMonitor()

        beatDetector.onBeatDrop = { [weak self] intensity in
            self?.triggerBeatShake(intensity: intensity)
        }
        beatDetector.onWaterBeat = { [weak self] intensity in
            guard let self = self, !self.isPaused, !self.isDesktopCovered, self.beatShakeEnabled else { return }
            for sv in self.stormViews {
                sv.triggerWaterRipple(intensity: intensity)
            }
        }
        beatDetector.onWaterSizzle = { [weak self] level in
            guard let self = self, !self.isPaused, !self.isDesktopCovered, self.beatShakeEnabled else { return }
            for sv in self.stormViews {
                sv.updateWaterSizzle(level)
            }
        }
        beatDetector.onSeaTide = { [weak self] level in
            guard let self = self, !self.isPaused, !self.isDesktopCovered, self.beatShakeEnabled else { return }
            for sv in self.stormViews {
                sv.updateSeaTide(level)
            }
        }
        beatDetector.onSeaVortex = { [weak self] intensity in
            guard let self = self, !self.isPaused, !self.isDesktopCovered, self.beatShakeEnabled else { return }
            for sv in self.stormViews {
                sv.triggerSeaVortex(intensity: intensity)
            }
        }
        beatDetector.onThunderPeak = { [weak self] intensity in
            guard let self = self, !self.isPaused else { return }
            self.triggerBeatShake(intensity: intensity)
            for sv in self.stormViews {
                sv.triggerLightning()
            }
        }
        beatDetector.onGlassShimmer = { [weak self] intensity in
            guard let self = self, !self.isPaused else { return }
            for sv in self.stormViews {
                sv.triggerGlassShimmer(intensity)
            }
        }
        beatDetector.onEnergyUpdate = { [weak self] energy in
            guard let self = self, !self.isPaused else { return }
            for sv in self.stormViews {
                sv.updateAudioEnergy(energy)
            }
        }
        beatDetector.onStatusChange = { [weak self] active, detail in
            guard let self = self else { return }
            self.audioStatusText = active ? "Live Audio: \(detail)" : "Live Audio: \(detail)"
            self.updateMenuStates()
        }
        if beatShakeEnabled {
            beatDetector.start()
        }

        lyricsEngine.onPhraseUpdate = { [weak self] json, trackInfo, visible in
            guard let self = self, self.useStormWebMode else { return }
            for sv in self.stormViews {
                sv.updateLyrics(jsonPayload: json)
                sv.updateTrackInfo(trackInfo, visible: visible && self.lyricsEnabled)
            }
            for info in self.songInfoViews {
                info.update(text: trackInfo, visible: visible && self.lyricsEnabled)
                info.updateLyric("", visible: false)
            }
        }

        lyricsEngine.onUpdate = { [weak self] curr, trackInfo, visible, lineChanged, isFast in
            guard let self = self else { return }
            if self.useStormWebMode {
                for view in self.lyricsViews {
                    view.update(current: "", trackInfo: "", visible: false, isFast: false)
                }
            } else if self.use3DPrismMode {
                for view in self.lyricsViews {
                    view.update(current: "", trackInfo: "", visible: false, isFast: false)
                }
                for info in self.songInfoViews {
                    info.update(text: trackInfo, visible: visible && self.lyricsEnabled)
                    info.updateLyric(curr, visible: visible && self.lyricsEnabled)
                }
            } else {
                for info in self.songInfoViews {
                    info.update(text: "", visible: false)
                }
                for view in self.lyricsViews {
                    view.update(current: curr, trackInfo: trackInfo, visible: visible && self.lyricsEnabled, isFast: isFast)
                }
            }
            if self.useStormWebMode && !self.beatDetector.hasLiveAudio {
                // Smooth fallback weather energy when live system audio capture isn't active
                let fallbackEnergy: CGFloat = !visible ? 0.0 : (isFast ? 0.88 : 0.24)
                for sv in self.stormViews { sv.updateAudioEnergy(fallbackEnergy) }
            }
            if lineChanged && visible {
                for p in self.prismViews {
                    p.pulseBeams(intensity: isFast ? 0.90 : 0.25)
                }
                // Fallback when live audio permission isn't enabled yet: NEVER on normal lines,
                // only fire a thunderstruck on rapid high-energy bursts (with >= 3.2s cooldown)!
                if isFast && self.beatShakeEnabled && !self.beatDetector.hasLiveAudio {
                    self.triggerBeatShake(intensity: 0.72)
                    let nowT = CACurrentMediaTime()
                    if (nowT - self.lastFallbackThunderTime) > 3.2 {
                        self.lastFallbackThunderTime = nowT
                        for sv in self.stormViews { sv.triggerLightning() }
                    }
                }
            }
        }
        lyricsEngine.setEnabled(lyricsEnabled)

        if useStormWebMode, webDirURL != nil {
            rebuildWallpaperWindows()
        } else if use3DPrismMode, prismGLBURL != nil {
            rebuildWallpaperWindows()
        } else if let src = sourceVideoURL {
            loadAndApplyVideo(src)
        } else if webDirURL != nil {
            useStormWebMode = true
            rebuildWallpaperWindows()
        } else {
            chooseVideoFile()
        }
    }

    /// Pauses WebGL, video, audio tap, AND lyrics polling automatically when foreground apps cover the desktop!
    private var launchDate = Date()

    private func startDesktopOcclusionMonitor() {
        launchDate = Date()
        occlusionTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.checkDesktopOcclusion()
        }
        t.tolerance = 0.5
        occlusionTimer = t
    }

    private func checkDesktopOcclusion() {
        // Brief 3.5s grace period right at launch so first frame & intro attach cleanly
        if Date().timeIntervalSince(launchDate) < 3.5 {
            if isDesktopCovered {
                isDesktopCovered = false
                applyEffectivePauseState()
            }
            return
        }

        guard let mainScreen = NSScreen.main else { return }
        let fullFrame = mainScreen.frame
        let visFrame = mainScreen.visibleFrame
        let visArea = max(visFrame.width * visFrame.height, 1.0)
        // Convert visibleFrame to top-left CGWindow coordinates for accurate multi-window Split-View coverage
        let cgVisTop = fullFrame.height - (visFrame.origin.y + visFrame.height)
        let cgVisRect = CGRect(x: visFrame.origin.x, y: cgVisTop, width: visFrame.width, height: visFrame.height)
        var covered = false
        var opaqueRects: [CGRect] = []

        if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            let myPID = ProcessInfo.processInfo.processIdentifier
            for w in list {
                guard let layer = w[kCGWindowLayer as String] as? Int, layer == 0,
                      let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != myPID,
                      let alpha = w[kCGWindowAlpha as String] as? Double, alpha > 0.95,
                      let boundsDict = w[kCGWindowBounds as String] as? [String: Any],
                      let bx = boundsDict["X"] as? CGFloat,
                      let by = boundsDict["Y"] as? CGFloat,
                      let bw = boundsDict["Width"] as? CGFloat,
                      let bh = boundsDict["Height"] as? CGFloat else { continue }
                if (bw * bh) / visArea >= 0.88 {
                    covered = true
                    break
                }
                if bw > 200 && bh > 200 {
                    opaqueRects.append(CGRect(x: bx, y: by, width: bw, height: bh))
                }
            }
        }

        // Also detect Split-View / tiled multiple windows covering >= 86% of the usable screen
        if !covered && opaqueRects.count >= 2 {
            let cols = 12, rows = 8
            var hitCount = 0
            for r in 0..<rows {
                let py = cgVisRect.minY + (CGFloat(r) + 0.5) / CGFloat(rows) * cgVisRect.height
                for c in 0..<cols {
                    let px = cgVisRect.minX + (CGFloat(c) + 0.5) / CGFloat(cols) * cgVisRect.width
                    let pt = CGPoint(x: px, y: py)
                    if opaqueRects.contains(where: { $0.contains(pt) }) {
                        hitCount += 1
                    }
                }
            }
            if Double(hitCount) / Double(cols * rows) >= 0.86 {
                covered = true
            }
        }

        if covered != isDesktopCovered {
            isDesktopCovered = covered
            applyEffectivePauseState()
        }
    }

    private func applyEffectivePauseState() {
        let shouldPause = isPaused || isDesktopCovered
        for sv in stormViews { sv.setPaused(shouldPause) }
        for p in prismViews { p.isPlaying = !shouldPause }
        if shouldPause {
            queuePlayer?.pause()
            lyricsEngine.suspend()
            beatDetector.stop()
        } else {
            queuePlayer?.play()
            if lyricsEnabled { lyricsEngine.resume() }
            if beatShakeEnabled { beatDetector.start() }
        }
        updateMenuStates()
    }

    private func triggerBeatShake(intensity: CGFloat) {
        guard !isPaused else { return }
        for p in prismViews {
            p.pulseBeams(intensity: intensity)
        }
        if beatShakeEnabled {
            for sv in stormViews {
                sv.triggerBeatShake(intensity: intensity)
            }
            for root in rootViews {
                root.shakeOnBeat(intensity: intensity)
            }
        }
        if lyricsEnabled {
            for l in lyricsViews {
                l.pulseOnBeat(intensity: intensity)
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

        for sv in stormViews {
            sv.setPaused(true)
        }
        stormViews.removeAll()

        for p in prismViews {
            p.isPlaying = false
        }
        prismViews.removeAll()

        for win in windows {
            win.orderOut(nil)
            win.contentView = nil
            win.close()
        }
        windows.removeAll()
        rootViews.removeAll()
        songInfoViews.removeAll()
        lightningViews.removeAll()
        lyricsViews.removeAll()
    }

    private func rebuildWallpaperWindows() {
        teardownCurrentWallpaper()

        var activePlayer: AVQueuePlayer?
        if !useStormWebMode && !use3DPrismMode {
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
            activePlayer = player
        } else if useStormWebMode && webDirURL == nil {
            updateMenuStates()
            return
        } else if use3DPrismMode && prismGLBURL == nil {
            updateMenuStates()
            return
        }

        lastScreenFrames = NSScreen.screens.map { $0.frame }

        for screen in NSScreen.screens {
            let frame = screen.frame
            let vis = screen.visibleFrame
            let insets = NSEdgeInsets(
                top: max(frame.maxY - vis.maxY, 32),
                left: max(vis.minX - frame.minX, 16),
                bottom: max(vis.minY - frame.minY, 72),
                right: max(frame.maxX - vis.maxX, 16)
            )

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

            if useStormWebMode, let webDir = webDirURL {
                // Direct non-layer-backed WKWebView contentView; briefly attach at .normal (alpha 0.01) so
                // macOS WebKit attaches its GPU WebGL IOSurface before dropping to .desktopWindow level!
                let stormView = StormPrismWebView(frame: NSRect(origin: .zero, size: frame.size), webDirURL: webDir)
                stormView.autoresizingMask = [.width, .height]
                stormView.setSafeInsets(insets)
                stormView.setLyricsEnabled(lyricsEnabled)
                stormView.setStormMood(stormMood.jsValue)
                stormView.setStormSound(stormSoundEnabled)
                stormView.setPaused(isPaused || isDesktopCovered)
                stormViews.append(stormView)

                window.alphaValue = 0.01
                window.level = .normal
                window.contentView = stormView
                window.orderFrontRegardless()
                stormView.loadScene()
                windows.append(window)

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak window] in
                    guard let win = window else { return }
                    win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
                    win.alphaValue = 1.0
                    win.orderFrontRegardless()
                }
                continue
            }

            let root = ShakeableDesktopView(frame: NSRect(origin: .zero, size: frame.size))
            root.autoresizingMask = [.width, .height]

            let lightningView = LightningOverlayView(frame: root.bounds)
            lightningView.autoresizingMask = [.width, .height]
            lightningView.theme = neonTheme

            if use3DPrismMode, let glb = prismGLBURL {
                let padX = root.bounds.width * 0.035
                let padY = root.bounds.height * 0.035
                let prismView = PrismSceneView(frame: root.bounds.insetBy(dx: -padX, dy: -padY), glbURL: glb)
                prismView.autoresizingMask = [.width, .height]
                prismView.isPlaying = !(isPaused || isDesktopCovered)
                prismView.onFastLyricStrike = { [weak lightningView, weak root, weak self] targetPt in
                    lightningView?.strike(toward: targetPt)
                    if self?.beatShakeEnabled == true {
                        root?.shakeOnBeat(intensity: 0.80)
                    }
                }
                root.addSubview(prismView)
                prismViews.append(prismView)
            } else if let player = activePlayer {
                let videoView = VideoWallpaperView(frame: root.bounds, player: player)
                videoView.autoresizingMask = [.width, .height]
                root.addSubview(videoView)
            }

            if !useStormWebMode {
                root.addSubview(lightningView)
            }

            let lyricsView = DynamicNeonLyricsView(frame: root.bounds)
            lyricsView.autoresizingMask = [.width, .height]
            lyricsView.applyTheme(neonTheme)
            lyricsView.onFastLyricStrike = { [weak lightningView, weak root, weak self] targetPt in
                lightningView?.strike(toward: targetPt)
                for p in self?.prismViews ?? [] {
                    p.pulseBeams(intensity: 1.0)
                }
                if self?.beatShakeEnabled == true {
                    root?.shakeOnBeat(intensity: 0.85)
                }
            }
            root.addSubview(lyricsView)

            let songInfo = SongInfoOverlayView(frame: root.bounds)
            songInfo.autoresizingMask = [.width, .height]
            songInfo.setVisibleFrameInsets(insets)
            root.addSubview(songInfo)

            window.contentView = root
            window.orderFrontRegardless()

            windows.append(window)
            rootViews.append(root)
            songInfoViews.append(songInfo)
            lightningViews.append(lightningView)
            lyricsViews.append(lyricsView)
        }

        if !(isPaused || isDesktopCovered) { activePlayer?.play() }
        updateMenuStates()
    }

    private var lastFallbackThunderTime: CFTimeInterval = 0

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
        wsCenter.addObserver(self, selector: #selector(handleSpaceChange), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        wsCenter.addObserver(self, selector: #selector(handleWindowActivityChange), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        wsCenter.addObserver(self, selector: #selector(handleWindowActivityChange), name: NSWorkspace.didHideApplicationNotification, object: nil)
        wsCenter.addObserver(self, selector: #selector(handleWindowActivityChange), name: NSWorkspace.didUnhideApplicationNotification, object: nil)
    }

    @objc private func handleWindowActivityChange() {
        // React immediately when user switches to/from a foreground app or reveals the desktop
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.checkDesktopOcclusion()
        }
    }

    private func updateSafeInsetsOnly() {
        let screens = NSScreen.screens
        for (idx, screen) in screens.enumerated() {
            let frame = screen.frame
            let vis = screen.visibleFrame
            let insets = NSEdgeInsets(
                top: max(frame.maxY - vis.maxY, 32),
                left: max(vis.minX - frame.minX, 16),
                bottom: max(vis.minY - frame.minY, 72),
                right: max(frame.maxX - vis.maxX, 16)
            )
            if idx < stormViews.count { stormViews[idx].setSafeInsets(insets) }
            if idx < songInfoViews.count { songInfoViews[idx].setVisibleFrameInsets(insets) }
        }
    }

    @objc private func handleScreenChange() {
        let currentFrames = NSScreen.screens.map { $0.frame }
        guard currentFrames != lastScreenFrames || windows.isEmpty else {
            // Same display geometry (e.g. Dock/menu bar/Space shift) — keep existing WebView alive!
            updateSafeInsetsOnly()
            return
        }
        screenChangeWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.rebuildWallpaperWindows()
        }
        screenChangeWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    @objc private func handleSpaceChange() {
        checkDesktopOcclusion()
        for win in windows {
            win.orderFrontRegardless()
        }
    }

    @objc private func handleSleep() {
        queuePlayer?.pause()
        for sv in stormViews { sv.setPaused(true) }
        for p in prismViews { p.isPlaying = false }
        lyricsEngine.suspend()
        beatDetector.stop()
    }

    @objc private func handleWake() {
        checkDesktopOcclusion()
        applyEffectivePauseState()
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

        let powerStatus = NSMenuItem(title: "Power: Checking…", action: nil, keyEquivalent: "")
        powerStatus.isEnabled = false
        menu.addItem(powerStatus)
        self.powerStatusItem = powerStatus

        let audioStatus = NSMenuItem(title: audioStatusText, action: nil, keyEquivalent: "")
        audioStatus.isEnabled = false
        menu.addItem(audioStatus)
        self.audioStatusItem = audioStatus

        menu.addItem(NSMenuItem.separator())

        let stormItem = NSMenuItem(title: "Prism in the Storm (Liquid Glass Lyrics)", action: #selector(selectStormMode), keyEquivalent: "1")
        stormItem.target = self
        menu.addItem(stormItem)
        self.stormModeMenuItem = stormItem

        let prismItem = NSMenuItem(title: "3D Moon Prism (SceneKit)", action: #selector(selectPrismMode), keyEquivalent: "3")
        prismItem.target = self
        menu.addItem(prismItem)
        self.prismModeMenuItem = prismItem

        let videoModeItem = NSMenuItem(title: "Custom Video Wallpaper", action: #selector(selectVideoMode), keyEquivalent: "")
        videoModeItem.target = self
        menu.addItem(videoModeItem)
        self.videoModeMenuItem = videoModeItem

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

        let shakeItem = NSMenuItem(title: "Beat-Drop Screen Shake & Shockwaves", action: #selector(toggleShake), keyEquivalent: "r")
        shakeItem.target = self
        menu.addItem(shakeItem)
        self.shakeMenuItem = shakeItem

        let audioPermItem = NSMenuItem(title: "Reconnect Live System Audio…", action: #selector(requestBassAudioPermission), keyEquivalent: "")
        audioPermItem.target = self
        menu.addItem(audioPermItem)

        let stormMoodParent = NSMenuItem(title: "Storm Mood", action: nil, keyEquivalent: "")
        let stormMoodSub = NSMenu()
        for mood in StormMood.allCases {
            let mItem = NSMenuItem(title: mood.rawValue, action: #selector(selectStormMood(_:)), keyEquivalent: "")
            mItem.target = self
            mItem.representedObject = mood.rawValue
            stormMoodSub.addItem(mItem)
            stormMoodMenuItems[mood] = mItem
        }
        stormMoodParent.submenu = stormMoodSub
        menu.addItem(stormMoodParent)

        let sensParent = NSMenuItem(title: "Thunder Sensitivity", action: nil, keyEquivalent: "")
        let sensSub = NSMenu()
        for sens in ThunderSensitivity.allCases {
            let sItem = NSMenuItem(title: sens.rawValue, action: #selector(selectThunderSensitivity(_:)), keyEquivalent: "")
            sItem.target = self
            sItem.representedObject = sens.rawValue
            sensSub.addItem(sItem)
            thunderSensMenuItems[sens] = sItem
        }
        sensParent.submenu = sensSub
        menu.addItem(sensParent)

        let stormSoundItem = NSMenuItem(title: "Ambient Rain & Thunder Sound", action: #selector(toggleStormSound), keyEquivalent: "s")
        stormSoundItem.target = self
        menu.addItem(stormSoundItem)
        self.stormSoundMenuItem = stormSoundItem

        let lyrItem = NSMenuItem(title: "Liquid Glass Lyrics", action: #selector(toggleLyrics), keyEquivalent: "l")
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
            } else if useStormWebMode {
                currentVideoItem?.title = "Active: Prism in the Storm"
            } else if use3DPrismMode {
                currentVideoItem?.title = "Active: 3D Moon Prism"
            } else if let url = sourceVideoURL {
                currentVideoItem?.title = "Playing: \(url.lastPathComponent)"
            } else {
                currentVideoItem?.title = "No video selected"
            }
        }
        let hasActive = useStormWebMode ? (webDirURL != nil) : (use3DPrismMode ? (prismGLBURL != nil) : (playableVideoURL != nil && !isConverting))
        stormModeMenuItem?.state = useStormWebMode ? .on : .off
        stormModeMenuItem?.isEnabled = (webDirURL != nil)
        prismModeMenuItem?.state = (!useStormWebMode && use3DPrismMode) ? .on : .off
        prismModeMenuItem?.isEnabled = (prismGLBURL != nil)
        videoModeMenuItem?.state = (!useStormWebMode && !use3DPrismMode) ? .on : .off
        pauseMenuItem?.isEnabled = hasActive
        muteMenuItem?.isEnabled = (!useStormWebMode && !use3DPrismMode && hasActive)
        muteMenuItem?.title = isMuted ? "Unmute Video Audio" : "Mute Video Audio"
        pauseMenuItem?.title = isPaused ? "Resume Wallpaper" : "Pause Wallpaper"
        if isPaused {
            powerStatusItem?.title = "Status: Paused (0% Background)"
        } else if isDesktopCovered {
            powerStatusItem?.title = "Status: Sleeping (Desktop Covered — 0%)"
        } else {
            powerStatusItem?.title = "Status: Live (Full 60 FPS Retina)"
        }
        audioStatusItem?.title = audioStatusText
        shakeMenuItem?.state = beatShakeEnabled ? .on : .off
        stormSoundMenuItem?.state = stormSoundEnabled ? .on : .off
        stormSoundMenuItem?.isEnabled = useStormWebMode
        lyricsMenuItem?.state = lyricsEnabled ? .on : .off
        for (mood, item) in stormMoodMenuItems {
            item.state = (mood == stormMood) ? .on : .off
        }
        for (sens, item) in thunderSensMenuItems {
            item.state = (sens == thunderSensitivity) ? .on : .off
        }
        for (theme, item) in themeMenuItems {
            item.state = (theme == neonTheme) ? .on : .off
        }
    }

    @objc private func selectStormMode() {
        guard webDirURL != nil else { return }
        useStormWebMode = true
        use3DPrismMode = false
        defaults.set(true, forKey: "useStormWebMode")
        defaults.set(false, forKey: "use3DPrismMode")
        rebuildWallpaperWindows()
    }

    @objc private func selectPrismMode() {
        guard prismGLBURL != nil else { return }
        useStormWebMode = false
        use3DPrismMode = true
        defaults.set(false, forKey: "useStormWebMode")
        defaults.set(true, forKey: "use3DPrismMode")
        rebuildWallpaperWindows()
    }

    @objc private func selectVideoMode() {
        useStormWebMode = false
        use3DPrismMode = false
        defaults.set(false, forKey: "useStormWebMode")
        defaults.set(false, forKey: "use3DPrismMode")
        if let src = sourceVideoURL {
            loadAndApplyVideo(src)
        } else {
            chooseVideoFile()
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
            useStormWebMode = false
            use3DPrismMode = false
            defaults.set(false, forKey: "useStormWebMode")
            defaults.set(false, forKey: "use3DPrismMode")
            loadAndApplyVideo(url)
        }
    }

    @objc private func togglePause() {
        isPaused.toggle()
        applyEffectivePauseState()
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
        if beatShakeEnabled && !(isPaused || isDesktopCovered) { beatDetector.start() } else { beatDetector.stop() }
        updateMenuStates()
    }

    @objc private func requestBassAudioPermission() {
        beatDetector.stop()
        beatDetector.start(allowPrompt: true)
    }

    @objc private func selectStormMood(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mood = StormMood(rawValue: raw) else { return }
        stormMood = mood
        defaults.set(mood.rawValue, forKey: "stormMood")
        for sv in stormViews { sv.setStormMood(mood.jsValue) }
        updateMenuStates()
    }

    @objc private func selectThunderSensitivity(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let sens = ThunderSensitivity(rawValue: raw) else { return }
        thunderSensitivity = sens
        beatDetector.sensitivity = sens
        defaults.set(sens.rawValue, forKey: "thunderSensitivity")
        updateMenuStates()
    }

    @objc private func toggleStormSound() {
        stormSoundEnabled.toggle()
        for sv in stormViews { sv.setStormSound(stormSoundEnabled) }
        updateMenuStates()
    }

    @objc private func toggleLyrics() {
        lyricsEnabled.toggle()
        defaults.set(lyricsEnabled, forKey: "lyricsEnabled")
        for sv in stormViews { sv.setLyricsEnabled(lyricsEnabled) }
        if lyricsEnabled && !(isPaused || isDesktopCovered) {
            lyricsEngine.setEnabled(true)
        } else {
            lyricsEngine.setEnabled(lyricsEnabled)
            if isPaused || isDesktopCovered { lyricsEngine.suspend() }
        }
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
        occlusionTimer?.invalidate()
        beatDetector.stop()
        lyricsEngine.stop()
        NSApp.terminate(nil)
    }
}

// MARK: - Entry Point

let args = CommandLine.arguments
if let idx = args.firstIndex(of: "--render-prism-preview"), idx + 2 < args.count {
    let glbPath = args[idx + 1]
    let outPath = args[idx + 2]
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let w: CGFloat = 1512
    let h: CGFloat = 982
    let pw = Int(w * 2)
    let ph = Int(h * 2)

    let prism = PrismSceneView(frame: NSRect(x: 0, y: 0, width: w, height: h), glbURL: URL(fileURLWithPath: glbPath))
    prism.setToFinalCameraFrame()

    let songInfo = SongInfoOverlayView(frame: NSRect(x: 0, y: 0, width: w, height: h))
    songInfo.setVisibleFrameInsets(NSEdgeInsets(top: 38, left: 20, bottom: 86, right: 20))
    songInfo.update(text: "♪  Speak To Me — Pink Floyd  (Spotify)", visible: true)
    songInfo.updateLyric("I've been mad for fucking years", visible: true)
    songInfo.alphaValue = 1.0
    songInfo.layoutSubtreeIfNeeded()

    let scene = prism.scene
    let camNode = prism.cameraNode
    prism.scene = nil

    if let device = MTLCreateSystemDefaultDevice() {
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camNode
        let scnImg = renderer.snapshot(atTime: 1.8, with: CGSize(width: pw, height: ph), antialiasingMode: .multisampling4X)

        var rect = CGRect(x: 0, y: 0, width: pw, height: ph)
        let cs = CGColorSpaceCreateDeviceRGB()
        if let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            ctx.setFillColor(red: 0.012, green: 0.016, blue: 0.024, alpha: 1.0)
            ctx.fill(rect)
            if let cgScn = scnImg.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                ctx.draw(cgScn, in: rect)
            }
            if let overlayRep = songInfo.bitmapImageRepForCachingDisplay(in: songInfo.bounds) {
                songInfo.cacheDisplay(in: songInfo.bounds, to: overlayRep)
                if let cgOv = overlayRep.cgImage {
                    ctx.draw(cgOv, in: rect)
                }
            }
            if let outCG = ctx.makeImage(),
               let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, outCG, nil)
                CGImageDestinationFinalize(dest)
            }
        }
    }
    exit(0)
}

if let idx = args.firstIndex(of: "--record-storm-demo"), idx + 2 < args.count {
    let webDir = URL(fileURLWithPath: args[idx + 1])
    let outFramesDir = URL(fileURLWithPath: args[idx + 2])
    try? FileManager.default.createDirectory(at: outFramesDir, withIntermediateDirectories: true)

    let app = NSApplication.shared
    app.setActivationPolicy(.regular)

    let w: CGFloat = 1280
    let h: CGFloat = 800
    let win = NSWindow(contentRect: NSRect(x: 80, y: 80, width: w, height: h), styleMask: [.borderless], backing: .buffered, defer: false)
    win.backgroundColor = .black
    let root = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
    let storm = StormPrismWebView(frame: root.bounds, webDirURL: webDir, recordMode: true)
    let insets = NSEdgeInsets(top: 36, left: 20, bottom: 72, right: 20)
    storm.setSafeInsets(insets)
    root.addSubview(storm)

    let songInfo = SongInfoOverlayView(frame: root.bounds)
    songInfo.setVisibleFrameInsets(insets)
    root.addSubview(songInfo)

    win.contentView = root
    win.makeKeyAndOrderFront(nil)
    storm.loadScene()

    // Scripted bilingual demo: Part 1 = Hindi (Devanagari), Part 2 = English, with lightning strike!
    struct DemoPhrase {
        let trackKey: String
        let trackInfo: String
        let phraseId: Int
        let text: String
        let startSec: Double
        let endSec: Double
    }

    let script: [DemoPhrase] = [
        // Hindi (Devanagari) with matras & conjuncts (क्ष, त्र, प्र, स्त, ं, ी, े, ै)
        DemoPhrase(trackKey: "hindi|tumsehi", trackInfo: "♪  तुम से ही — प्रीतम, मोहित चौहान  (Spotify)", phraseId: 0, text: "तुम से ही दिन होता है", startSec: 1.2, endSec: 4.3),
        DemoPhrase(trackKey: "hindi|tumsehi", trackInfo: "♪  तुम से ही — प्रीतम, मोहित चौहान  (Spotify)", phraseId: 1, text: "सुरमई शाम आती है हर घड़ी", startSec: 4.5, endSec: 7.6),
        // English song (like the reference video stack!)
        DemoPhrase(trackKey: "eng|around", trackInfo: "♪  Around You — Live Demo  (Apple Music)", phraseId: 2, text: "girl, i like being around you", startSec: 8.1, endSec: 11.4),
        DemoPhrase(trackKey: "eng|around", trackInfo: "♪  Around You — Live Demo  (Apple Music)", phraseId: 3, text: "shawty if you down I'm down", startSec: 11.6, endSec: 14.8)
    ]

    let fps = 24
    let totalFrames = 15 * fps
    var frameIndex = 0
    var didLightning1 = false
    var didLightning2 = false

    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
        Timer.scheduledTimer(withTimeInterval: 1.0 / Double(fps), repeats: true) { timer in
            let t = Double(frameIndex) / Double(fps)
            if frameIndex >= totalFrames {
                timer.invalidate()
                exit(0)
            }

            if !didLightning1 && t >= 5.8 { didLightning1 = true; storm.triggerLightning() }
            if !didLightning2 && t >= 12.6 { didLightning2 = true; storm.triggerLightning() }

            if let active = script.first(where: { t >= $0.startSec && t < $0.endSec }) {
                let words = MusicLyricsEngine.spreadWholeWords(text: active.text, start: active.startSec, duration: active.endSec - active.startSec)
                let p = LyricPhrasePayload(trackKey: active.trackKey, phraseId: active.phraseId, words: words, lineEnd: active.endSec, songPos: t, isPlaying: true, visible: true)
                if let data = try? JSONEncoder().encode(p), let json = String(data: data, encoding: .utf8) {
                    storm.updateLyrics(jsonPayload: json)
                }
                songInfo.update(text: active.trackInfo, visible: true)
                songInfo.alphaValue = 1.0
                songInfo.layoutSubtreeIfNeeded()
            } else {
                let p = LyricPhrasePayload(trackKey: "", phraseId: -1, words: [], lineEnd: 0, songPos: t, isPlaying: false, visible: false)
                if let data = try? JSONEncoder().encode(p), let json = String(data: data, encoding: .utf8) {
                    storm.updateLyrics(jsonPayload: json)
                }
            }

            let snapIdx = frameIndex
            frameIndex += 1

            let cfg = WKSnapshotConfiguration()
            cfg.rect = storm.webView.bounds
            storm.webView.takeSnapshot(with: cfg) { img, _ in
                guard let img = img else { return }
                let pw = Int(w * 2), ph = Int(h * 2)
                var rect = CGRect(x: 0, y: 0, width: pw, height: ph)
                let cs = CGColorSpaceCreateDeviceRGB()
                if let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    if let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                        ctx.draw(cg, in: rect)
                    }
                    if songInfo.alphaValue > 0.05,
                       let ovRep = songInfo.bitmapImageRepForCachingDisplay(in: songInfo.bounds) {
                        songInfo.cacheDisplay(in: songInfo.bounds, to: ovRep)
                        if let cgOv = ovRep.cgImage { ctx.draw(cgOv, in: rect) }
                    }
                    if let outCG = ctx.makeImage() {
                        let url = outFramesDir.appendingPathComponent(String(format: "frame_%04d.png", snapIdx))
                        if let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
                            CGImageDestinationAddImage(dest, outCG, nil)
                            CGImageDestinationFinalize(dest)
                        }
                    }
                }
            }
        }
    }
    app.run()
}

var initialVideo: String? = nil
var initialPrism: String? = nil
var initialStorm = args.contains("--storm")
if let idx = args.firstIndex(of: "--video"), idx + 1 < args.count {
    initialVideo = args[idx + 1]
}
if let idx = args.firstIndex(of: "--prism"), idx + 1 < args.count {
    initialPrism = args[idx + 1]
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate(initialVideoPath: initialVideo, initialPrismPath: initialPrism, initialStormMode: initialStorm)
app.delegate = delegate
app.run()
