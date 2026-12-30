# Live Video Wallpaper for macOS

A tiny, zero-dependency native macOS menu bar app written in **Swift + AVFoundation** that loops any custom **MP4 / MOV** video (up to 4K/8K HEVC & H.264) directly behind your desktop icons across all Spaces and monitors — using less than 1% CPU on Apple Silicon.

> **Interactive Tutorial Page:** https://adityatiwari-devs.github.io/macos-live-video-wallpaper/

## Features

- **Custom Video Wallpaper (Any Format)** — pick any local `.mp4`, `.mov`, `.mkv`, or `.webm` file and loop it seamlessly with `AVPlayerLooper`.
- **Automatic VP9 / AV1 / Opus Conversion** — if you pick a YouTube 4K VP9/AV1 or MKV/WebM video that macOS doesn't decode natively, the app automatically converts and caches a hardware-accelerated 4K HEVC copy in the background (when `ffmpeg` is installed via Homebrew).
- **Hardware-Accelerated 4K Playback** — uses Apple's native `AVFoundation` video decoder (~0.5% CPU, ~0.5% RAM on Apple Silicon).
- **Multi-Monitor & All Spaces** — stays pinned directly behind your desktop icons across Mission Control, Spaces, and display changes.
- **Sleep / Wake Aware** — automatically pauses playback when your Mac or display sleeps and resumes cleanly on wake.
- **Beat-Drop Screen Shake** — listens to live system audio bass energy via `ScreenCaptureKit` and applies a subtle, damped camera shake to the whole wallpaper (with 3% overscan so borders never show!) right on beat drops.
- **Adaptive Neon Lyrics (Spotify & Apple Music)** — reads live playback from Spotify or Apple Music, fetches synced lyrics from LRCLIB, and adapts automatically to song pace:
  - **Fast / high-energy lyrics:** procedural branched **neon lightning strikes** flash in as lyrics snap onto screen.
  - **Slow / chill songs:** ultra-soft, dreamy ethereal fade-in & gentle floating drift.
- **Clean Menu Bar Controls** — no Dock icon (`LSUIElement`), controlled from a single icon in your top-right menu bar:
  - Choose Video File… (`⌘O`)
  - Pause / Resume Wallpaper (`⌘P`)
  - Mute / Unmute Video Audio (`⌘M`, muted by default)
  - Beat-Drop Screen Shake (`⌘R`)
  - Dynamic Neon Lyrics (`⌘L`)
  - Neon Color theme selector
  - Launch at Login toggle
  - Quit (`⌘Q`)
- **Zero Dependencies** — compiles directly with Apple's built-in `swiftc` (no Xcode project, no Electron, no third-party frameworks).

## Requirements

- macOS 13+ (Apple Silicon or Intel)
- Xcode Command Line Tools (`xcode-select --install`) for building from source

## Quick Install

Clone the repository and run the installer script:

```bash
git clone https://github.com/adityatiwari-devs/macos-live-video-wallpaper.git
cd macos-live-video-wallpaper
chmod +x build.sh install.sh
./install.sh
```

This compiles `LiveVideoWallpaper.app`, copies it to `/Applications`, and launches it automatically.

## Build Only (without installing to `/Applications`)

```bash
./build.sh
open build/LiveVideoWallpaper.app
```

## Usage

### 1. From the Menu Bar
Click the **▶︎** icon in your top-right macOS menu bar:
- **Choose Video File…** — select any `.mp4` or `.mov` file. Your choice is saved automatically.
- **Pause / Resume Wallpaper** — freeze or resume the desktop video at any time.
- **Unmute / Mute Video Audio** — muted by default; toggle audio with one click.
- **Launch at Login** — installs/removes a lightweight `LaunchAgent` at `~/Library/LaunchAgents/com.livevideowallpaper.app.plist`.

### 2. Launch with a Specific Video via Terminal
You can pass a video path directly via `--video`:

```bash
open -a /Applications/LiveVideoWallpaper.app --args --video "/path/to/your-4k-video.mp4"
```

## Tips for Best 4K Results

### Converting VP9 / WebM / MKV Videos to Apple-Native 4K HEVC
macOS `AVFoundation` decodes **H.264** and **HEVC (`hvc1`)** in hardware, but does not natively decode VP9 inside `.mp4` containers (common with 4K YouTube downloads). If a video shows a black screen, convert it to hardware-accelerated 4K HEVC with `ffmpeg`:

```bash
brew install ffmpeg
ffmpeg -i input.mp4 -c:v hevc_videotoolbox -q:v 72 -tag:v hvc1 -pix_fmt yuv420p -c:a aac -b:a 192k -movflags +faststart output_4k_hevc.mp4
```

### Optional: Hide Desktop Icons for a Clean Look
Hide desktop clutter without deleting or moving any files:

```bash
# Hide desktop icons
defaults write com.apple.finder CreateDesktop -bool false && killall Finder

# Restore desktop icons anytime
defaults write com.apple.finder CreateDesktop -bool true && killall Finder
```

## Uninstall

1. Click the **▶︎** menu bar icon → uncheck **Launch at Login** → **Quit Live Wallpaper**.
2. Remove the app:
   ```bash
   rm -rf /Applications/LiveVideoWallpaper.app
   ```

## License

MIT — see [LICENSE](LICENSE).
