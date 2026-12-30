# Dark Side of the Moon — Live macOS Wallpaper

A native macOS menu bar live wallpaper app written in **Swift + WebKit + Three.js (offline)** + **AVFoundation** featuring a real-time 3D **Prism in the Storm** scene, **transparent 3D revolving Liquid Glass raindrop lyrics** (Hindi & English) colored purely by the prism's refracted light, **real-time dual-band beat-drop 3D camera shake**, and custom 4K video wallpaper support.

## Highlights

- **3D Prism in the Storm** — dark translucent glass pyramid in rippling reflective ocean water under storm clouds, wind streaks, 2,600 slanted raindrops, lightning & thunder, thin white incident beam, and a Snell's-law 7-band dispersed rainbow with subtle `UnrealBloomPass`.
- **Transparent 3D Revolving Liquid Glass Lyrics (Hindi & English)**:
  - Rendered inside the same Three.js `EffectComposer` via a custom `LiquidGlassShader` `ShaderPass` — no static preset colors; letters are clear Apple-style Liquid Glass that refract the live scene and pick up their colors purely from the prism's white beam, rainbow spectrum, and lightning.
  - Whole-word animation (`~210 ms` fade, scale-up, sharpening focus) into centered 1–4 line stacks so Devanagari vowel marks (matras) and conjuncts never break.
  - Clinging condensation micro-droplets and slow gravity-sliding water droplets bend and magnify both the letters and background.
  - **Cinematic 3D Orbit & Depth Occlusion** — lyrics dynamically revolve 360° around the pyramid with randomized cinematic flight paths (foreground "come ahead" swoops, high apex glides, rainbow dives, wide spirals, and behind-the-glass passes with true 3D depth occlusion), while the camera smoothly follows in parallax.
- **Intense Beat-Drop & High-Beat 3D Camera Shake** — real-time dual-band system audio detector via `ScreenCaptureKit` (sub-bass thuds + snappy kicks/high beats) drives a damped 3D camera jolt, sub-bass zoom punch, elastic lyric pop, and water-droplet jiggle while staying calm on quiet passages.
- **Spotify & Apple Music Sync** — polls live playback metadata and timestamps, fetches synced `.lrc` lyrics from LRCLIB (spreading whole words proportionally when line-level timestamps are provided), and displays an unbloomed track pill cleanly above the Dock.
- **Smart Power Management** — automatically pauses rendering when foreground windows cover the desktop, when the display sleeps, or when paused from the menu bar.
- **Custom 4K Video Wallpaper Mode** — switch anytime from the menu bar to loop any local `.mp4`, `.mov`, `.mkv`, or `.webm` video (with automatic background HEVC conversion for VP9/AV1 via `ffmpeg`).

## Requirements

- macOS 13+ (Apple Silicon or Intel)
- Xcode Command Line Tools (`xcode-select --install`) for building from source

## Quick Install

```bash
git clone https://github.com/adityatiwari-devs/darksideofthemoon.git
cd darksideofthemoon
chmod +x build.sh install.sh
./install.sh
```

This compiles `LiveVideoWallpaper.app` (with all Three.js assets bundled offline), copies it to `/Applications`, and launches it automatically.

## Build & Launch Manually

```bash
./build.sh
open -n -a build/LiveVideoWallpaper.app --args --storm
```

## Menu Bar Controls

Click the **▶︎** icon in your top-right macOS menu bar:
- **Prism in the Storm (Liquid Glass Lyrics)** (`⌘1`)
- **3D Moon Prism (SceneKit)** (`⌘3`)
- **Custom Video Wallpaper** / **Choose Video File…** (`⌘O`)
- **Pause / Resume Wallpaper** (`⌘P`)
- **Beat-Drop Screen Shake** (`⌘R`) & **Enable Live Bass Audio…**
- **Dynamic Lyrics** (`⌘L`)
- **Launch at Login**
- **Quit Live Wallpaper** (`⌘Q`)

## License

MIT — see [LICENSE](LICENSE).
