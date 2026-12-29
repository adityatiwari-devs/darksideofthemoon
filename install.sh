#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="LiveVideoWallpaper"

"$SCRIPT_DIR/build.sh"

echo "Installing $APP_NAME.app to /Applications..."
pkill -x "$APP_NAME" 2>/dev/null || true
sleep 1
rm -rf "/Applications/$APP_NAME.app"
cp -R "$SCRIPT_DIR/build/$APP_NAME.app" "/Applications/$APP_NAME.app"

echo "Launching $APP_NAME..."
open -a "/Applications/$APP_NAME.app"
echo "Done! Look for the ▶︎ icon in your top-right macOS menu bar."
