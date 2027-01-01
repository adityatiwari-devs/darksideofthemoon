#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="LiveVideoWallpaper"
APP_BUNDLE="$SCRIPT_DIR/build/$APP_NAME.app"

echo "Building $APP_NAME.app..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$SCRIPT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [ -f "$SCRIPT_DIR/Resources/glass-prism.glb" ]; then
  cp "$SCRIPT_DIR/Resources/glass-prism.glb" "$APP_BUNDLE/Contents/Resources/glass-prism.glb"
fi
if [ -d "$SCRIPT_DIR/Resources/web" ]; then
  cp -R "$SCRIPT_DIR/Resources/web" "$APP_BUNDLE/Contents/Resources/web"
fi

swiftc -O \
  -framework Cocoa \
  -framework AVFoundation \
  -framework CoreAudio \
  -framework AudioToolbox \
  -framework IOKit \
  -framework QuartzCore \
  -framework CoreGraphics \
  -framework CoreMedia \
  -framework SceneKit \
  -framework ScreenCaptureKit \
  -framework WebKit \
  -framework UniformTypeIdentifiers \
  "$SCRIPT_DIR/Sources/main.swift" \
  "$SCRIPT_DIR/Sources/PrismSceneView.swift" \
  "$SCRIPT_DIR/Sources/StormPrismWebView.swift" \
  -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

codesign --force --deep --sign - --identifier "com.livevideowallpaper.app" "$APP_BUNDLE" 2>/dev/null || true

echo "Built successfully: $APP_BUNDLE"
