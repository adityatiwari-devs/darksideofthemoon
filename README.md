# Dark Side of the Moon — Live macOS Wallpaper

A native macOS menu bar live wallpaper app written in **Swift + WebKit + Three.js (offline) + CoreAudio Process Tap + AVFoundation** featuring a real-time 3D **Prism in the Storm** scene, **transparent 3D Liquid Glass raindrop lyrics** (Hindi & English) colored purely by the prism's refracted light, **expanding bass-drop ocean shockwaves**, **song-adaptive storm weather**, and **beat/pitch-synced thunderstruck lightning**.

> **Live Showcase & Download Page:** https://adityatiwari-devs.github.io/darksideofthemoon/
> **One-Click macOS Installer:** [Download `DarkSideOfTheMoon-macOS.dmg` (v2.0.0)](https://github.com/adityatiwari-devs/darksideofthemoon/releases/latest/download/DarkSideOfTheMoon-macOS.dmg)

![Dark Side of the Moon Live Wallpaper Preview](docs/assets/preview_shockwave.jpg)

## Highlights

- **3D Prism in the Storm** — dark translucent glass pyramid in rippling reflective ocean water under storm clouds, wind streaks, 2,600 slanted raindrops, lightning & thunder, thin white incident beam, and a Snell's-law 7-band dispersed rainbow with `UnrealBloomPass`.
- **Transparent Liquid Glass Raindrop Lyrics (Hindi & English)**:
  - Rendered directly inside `EffectComposer` via a custom `LiquidGlassShader` `ShaderPass` — colorless Apple-style Liquid Glass whose colors come purely from the prism's refracted rainbow, white beam, and lightning.
  - Clinging condensation micro-droplets + gravity-sliding dripping water droplets bend and magnify both text and background, with a subtle bright-band readability guard over yellow/cyan rainbow bands and snare/hi-hat glass edge shimmer.
  - Whole-word animation (`~210 ms` fade, scale-up, sharpening focus) so Devanagari matras & conjuncts never break.
  - **Cinematic 3D Motion, Water Reflection & Frustum Clamp** — lyrics surprise-spawn around the scene, swoop toward the camera, pass behind the glass pyramid with true 3D depth occlusion, mirror onto the rippling ocean water below via `THREE.Reflector`, and stay clamped inside the visible frame.
- **Native Audio-Only CoreAudio Process Tap (No Screen Recording Needed)** — taps real-time system audio on macOS 14.2+ for ultra-low-latency sub-bass drops, kicks, snares, and soaring vocal/lead pitch peaks.
- **Expanding Ocean Shockwave Ripples** — bass drops radiate concentric wavefronts outward from the pyramid base, bending the reflected rainbow, prism, and lyrics across the dark water.
- **Song-Adaptive Storm Weather** — stops rain completely on paused/silent or ultra-soft tracks, eases to mild drizzle on slow ballads, and ramps into a slanted downpour during heavy tracks and choruses.
- **Selective Thunderstruck Lightning** — camera-relative glowing forked lightning bolts fire strictly on genuine heavy bass drops or high-pitch surges (tunable via `Subtle` / `Balanced` / `Intense` in the menu bar).
- **Custom 4K Video Wallpaper Mode** — switch anytime from the menu bar to loop any local `.mp4`, `.mov`, `.mkv`, or `.webm` video (with automatic background HEVC conversion for VP9/AV1 via `ffmpeg`).

## Quick Install

### Option 1: Drag-and-Drop DMG (Recommended)
1. Download [**DarkSideOfTheMoon-macOS.dmg**](https://github.com/adityatiwari-devs/darksideofthemoon/releases/latest/download/DarkSideOfTheMoon-macOS.dmg).
2. Open the DMG and drag **LiveVideoWallpaper.app** into **Applications**.
3. If macOS Gatekeeper flags the unsigned build on first launch, run once in Terminal:
   ```bash
   xattr -dr com.apple.quarantine /Applications/LiveVideoWallpaper.app
   ```

### Option 2: Build from Source
```bash
git clone https://github.com/adityatiwari-devs/darksideofthemoon.git
cd darksideofthemoon
chmod +x build.sh install.sh
./install.sh
```

## Menu Bar Controls

Click the **▶︎** icon in your top-right macOS menu bar:
- **Live Audio status** (`Active ✓ (Audio-Only Tap)`)
- **Prism in the Storm (Liquid Glass Lyrics)** (`⌘1`)
- **3D Moon Prism (SceneKit)** (`⌘3`)
- **Custom Video Wallpaper** / **Choose Video File…** (`⌘O`)
- **Storm Mood** (`Auto (Audio-Reactive)` / `Calm Drizzle` / `Heavy Thunderstorm`)
- **Thunder Sensitivity** (`Subtle` / `Balanced` / `Intense`)
- **Ambient Rain & Thunder Sound** (`⌘S`)
- **Beat-Drop Screen Shake & Shockwaves** (`⌘R`)
- **Liquid Glass Lyrics** (`⌘L`)
- **Pause / Resume Wallpaper** (`⌘P`)
- **Launch at Login** & **Quit** (`⌘Q`)

## Requirements

- macOS 14.2+ for live audio-only CoreAudio Process Tap (macOS 13+ for wallpaper & synced lyrics)
- Xcode Command Line Tools (`xcode-select --install`) only if building from source

## License

MIT — see [LICENSE](LICENSE).
