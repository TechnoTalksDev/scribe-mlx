#!/bin/bash
# Builds a notarized Developer ID release, publishes it on GitHub Releases and updates the Sparkle appcast.
# Usage: scripts/release.sh 1.1
# One-time setup: a "Developer ID Application" certificate, `xcrun notarytool store-credentials scribe-notary`,
# Sparkle's generate_keys (its public key goes in Info.plist; the private key stays in your keychain),
# and uv (`brew install uv`), which runs dmgbuild for the DMG.
# Set APTABASE_APP_KEY (A-SH-...) in .env or the environment to include usage stats; builds without it send none.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -f .env ]] && { set -a; source .env; set +a; }  # gitignored; holds APTABASE_APP_KEY
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

version="${1:?usage: scripts/release.sh <version>}"
repo="TechnoTalksDev/scribe-mlx"
sparkle=.build/dd/SourcePackages/artifacts/sparkle/Sparkle/bin
out=.build/release
zip="Scribe-$version.zip"

command -v uvx >/dev/null || { echo "Install uv first: brew install uv"; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Commit or stash changes first."; exit 1; }
grep -q REPLACE_WITH Info.plist && { echo "Set SUPublicEDKey in Info.plist (run $sparkle/generate_keys)."; exit 1; }
[[ -n "${APTABASE_APP_KEY:-}" ]] || echo "Note: APTABASE_APP_KEY isn't set, so this build sends no usage stats."
[[ -n "${APTABASE_APP_KEY:-}" ]] && grep -q REPLACE scribe/Support/Analytics.swift && { echo "Set the Aptabase host in scribe/Support/Analytics.swift."; exit 1; }

DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-$(security find-certificate -c "Developer ID Application" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU=\([A-Z0-9]*\).*/\1/p' || true)}"
[[ -n "$DEVELOPMENT_TEAM" ]] || { echo "No Developer ID Application certificate found."; exit 1; }

git push  # the release tag is created on GitHub at this commit

rm -rf "$out" && mkdir -p "$out"
# Sparkle compares the build number, so it must always increase.
xcodebuild -project scribe.xcodeproj -scheme scribe -configuration Release -derivedDataPath .build/dd \
  -archivePath "$out/scribe.xcarchive" archive -quiet -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_IDENTITY="Apple Development" APTABASE_APP_KEY="${APTABASE_APP_KEY:-}" APTABASE_RELEASE=YES MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)"
xcodebuild -exportArchive -archivePath "$out/scribe.xcarchive" -exportPath "$out/export" \
  -exportOptionsPlist scripts/ExportOptions.plist -allowProvisioningUpdates -quiet
ditto "$out/export/scribe.app" "$out/Scribe.app"

ditto -c -k --keepParent "$out/Scribe.app" "$out/notarize.zip"
xcrun notarytool submit "$out/notarize.zip" --keychain-profile scribe-notary --wait
xcrun stapler staple "$out/Scribe.app"

# The DMG people download, laid out by scripts/dmg.py on a background drawn by scripts/dmg-background.swift.
swift scripts/dmg-background.swift "$out/art"
tiffutil -cathidpicheck "$out/art/background.png" "$out/art/background@2x.png" -out "$out/art/background.tiff"
uvx --python 3.13 --from "dmgbuild==2.0.0" dmgbuild -s scripts/dmg.py -D app="$out/Scribe.app" \
  -D background="$out/art/background.tiff" -D icon="$out/Scribe.app/Contents/Resources/AppIcon.icns" Scribe "$out/Scribe.dmg"
codesign --timestamp --sign "Developer ID Application" "$out/Scribe.dmg"  # shortcut: picks the only Developer ID cert, name it if you ever have two
xcrun notarytool submit "$out/Scribe.dmg" --keychain-profile scribe-notary --wait
xcrun stapler staple "$out/Scribe.dmg"
mkdir "$out/updates"
ditto -c -k --keepParent "$out/Scribe.app" "$out/updates/$zip"

# generate_appcast reuses the existing appcast in the folder and adds the new version to it.
[[ -f appcast.xml ]] && cp appcast.xml "$out/updates/"
"$sparkle/generate_appcast" "$out/updates" \
  --download-url-prefix "https://github.com/$repo/releases/download/v$version/" \
  --full-release-notes-url "https://github.com/$repo/releases"
cp "$out/updates/appcast.xml" appcast.xml

# The zip must be live before the appcast points at it.
# Scribe.dmg keeps one name so releases/latest/download/Scribe.dmg always works.
# Big uploads often drop mid-transfer and a failed `gh release create` deletes everything, so upload into a draft and retry.
gh release create "v$version" --draft --repo "$repo" --title "Scribe $version" --generate-notes --target "$(git rev-parse HEAD)"
for f in "$out/Scribe.dmg" "$out/updates/$zip"; do
  for try in 1 2 3 4 5; do
    GODEBUG=http2client=0 gh release upload "v$version" "$f" --clobber --repo "$repo" && break
    [[ $try == 5 ]] && { echo "Upload failed. Draft v$version is kept; upload $f with gh release upload, publish it, then commit appcast.xml."; exit 1; }
  done
done
gh release edit "v$version" --draft=false --repo "$repo"
git add appcast.xml
git commit -m "Release $version"
git push
echo "Released $version"
