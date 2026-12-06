#!/bin/bash
# Builds Release, quits the running Scribe, installs to /Applications and relaunches it.
# Settings, models and stats live outside the app, so they survive reinstalling.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

xcodebuild -project scribe.xcodeproj -scheme scribe -configuration Release -derivedDataPath .build/dd build -quiet
osascript -e 'quit app id "local.scribe.app"' 2>/dev/null || true
while pgrep -xq scribe; do sleep 0.2; done  # wait for it to exit so stats are flushed
ditto .build/dd/Build/Products/Release/scribe.app /Applications/Scribe.app
open /Applications/Scribe.app
echo "Installed /Applications/Scribe.app"
