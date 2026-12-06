#!/bin/bash
# Builds Release, quits the running Scribe, installs to /Applications and relaunches it.
# Settings, models and stats live outside the app, so they survive reinstalling.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# Optional: DEVELOPMENT_TEAM=<team id> signs with your Apple ID so permissions survive updates.
signing=()
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  signing=(DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_IDENTITY="Apple Development" -allowProvisioningUpdates)
fi

xcodebuild -project scribe.xcodeproj -scheme scribe -configuration Release -derivedDataPath .build/dd build -quiet ${signing[@]+"${signing[@]}"}
osascript -e 'quit app "Scribe"' 2>/dev/null || true
while pgrep -xq scribe; do sleep 0.2; done  # wait for it to exit so stats are flushed
ditto .build/dd/Build/Products/Release/scribe.app /Applications/Scribe.app
open /Applications/Scribe.app
echo "Installed /Applications/Scribe.app"
