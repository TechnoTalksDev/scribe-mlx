#!/bin/bash
# Builds Release, quits the running Scribe, installs to /Applications and relaunches it.
# Settings, models and stats live outside the app, so they survive reinstalling.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -f .env ]] && { set -a; source .env; set +a; }  # gitignored; an APTABASE_APP_KEY there makes this build send stats
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# Signs with your Apple Development certificate when one is in the keychain (or DEVELOPMENT_TEAM is set),
# so permissions survive updates. Without one it falls back to ad-hoc signing.
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-$(security find-certificate -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU=\([A-Z0-9]*\).*/\1/p' || true)}"
signing=()
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  signing=(DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_IDENTITY="Apple Development" -allowProvisioningUpdates)
fi

xcodebuild -project scribe.xcodeproj -scheme scribe -configuration Release -derivedDataPath .build/dd build -quiet APTABASE_APP_KEY="${APTABASE_APP_KEY:-}" ${signing[@]+"${signing[@]}"}
osascript -e 'quit app "Scribe"' 2>/dev/null || true
while pgrep -xq scribe; do sleep 0.2; done  # wait for it to exit so stats are flushed
ditto .build/dd/Build/Products/Release/scribe.app /Applications/Scribe.app
open /Applications/Scribe.app
echo "Installed /Applications/Scribe.app"
