#!/bin/bash
# Builds the Mac App Store version of a release, from the commit scripts/release.sh tagged:
#
#   scripts/app-store.sh             archive and export a signed .pkg, to check before sending
#   scripts/app-store.sh --upload    the same, then send it to App Store Connect for TestFlight
#
# The store build is the RunlightAppStore target: the same app without Sparkle, since the App Store
# does the updating. It carries the release's version and build number, so the DMG and the store
# never ship different code under one version.
#
# Needs: Xcode signed in to the team's Apple account (Xcode makes the App Store certificate and
# profile itself), the app's record in App Store Connect for --upload, and XcodeGen.
set -euo pipefail
cd "$(dirname "$0")/.."

UPLOAD=false
case "${1:-}" in
  "") ;;
  --upload) UPLOAD=true ;;
  *) echo "Usage: scripts/app-store.sh [--upload]" >&2; exit 1 ;;
esac
TEAM=JV2VUU6R4W

step() { printf '\n\033[1m%s\033[0m\n' "$1"; }

step "Checking where we are"
if [ -n "$(git status --porcelain)" ]; then echo "The working tree has changes; commit or stash them first." >&2; exit 1; fi
TAG=$(git describe --exact-match --tags --match 'v*' HEAD 2>/dev/null) || {
  echo "HEAD is not a release. Run scripts/release.sh first, then this from the commit it tagged." >&2; exit 1; }
VERSION=${TAG#v}
grep -q "MARKETING_VERSION: \"$VERSION\"" project.yml || { echo "project.yml does not say version $VERSION." >&2; exit 1; }
BUILD=$(sed -nE 's/.*CURRENT_PROJECT_VERSION: "([0-9]+)".*/\1/p' project.yml)
OUT="build/app-store/$VERSION"
echo "Runlight $VERSION ($BUILD) for the Mac App Store"

step "Archiving"
xcodegen generate --quiet
rm -rf "$OUT" && mkdir -p "$OUT"
xcodebuild archive -project Runlight.xcodeproj -scheme RunlightAppStore -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$OUT/Runlight.xcarchive" -derivedDataPath build/appstore \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" -quiet

APP="$OUT/Runlight.xcarchive/Products/Applications/Runlight.app"
# Every binary in the app, in case Xcode ever splits the code out as it does in Debug builds.
if [ -e "$APP/Contents/Frameworks/Sparkle.framework" ] || otool -L "$APP"/Contents/MacOS/* | grep -qi sparkle; then
  echo "The store build contains Sparkle; App Review would reject it." >&2; exit 1
fi
if plutil -p "$APP/Contents/Info.plist" | grep -q '"SU'; then
  echo "The store build's Info.plist has Sparkle keys." >&2; exit 1
fi

step "Exporting"
DESTINATION=export
$UPLOAD && DESTINATION=upload
cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$DESTINATION</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$OUT/Runlight.xcarchive" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" -allowProvisioningUpdates

if $UPLOAD; then
  step "Sent to App Store Connect"
  echo "Runlight $VERSION ($BUILD) appears in TestFlight once Apple has processed it, usually within the hour."
else
  step "Ready"
  ls "$OUT/export"/*.pkg
  echo "Check it, then run scripts/app-store.sh --upload to send it to App Store Connect."
fi
