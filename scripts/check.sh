#!/bin/sh
# Everything that must pass before a commit: no dashes, the project generates, Shared/ builds for
# iOS, the app builds, tests pass, the App Store build builds, and the iPhone app builds.
set -eu
cd "$(dirname "$0")/.."
scripts/check-dashes.sh
xcodegen generate --quiet
# Shared/ is for the iPhone app too, so it must build without AppKit.
xcrun --sdk iphonesimulator swiftc -typecheck -swift-version 6 \
  -target arm64-apple-ios17.0-simulator $(find Shared -name '*.swift')
xcodebuild test \
  -project Runlight.xcodeproj \
  -scheme Runlight \
  -destination 'platform=macOS' \
  -derivedDataPath build \
  -quiet
# The Mac App Store build, which leaves Sparkle out. Its own folder, since both builds make Runlight.app.
xcodebuild build \
  -project Runlight.xcodeproj \
  -scheme RunlightAppStore \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/appstore \
  -quiet
# The iPhone app, for the Simulator, in its own folder too.
xcodebuild build \
  -project Runlight.xcodeproj \
  -scheme RunlightPhone \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/phone \
  -quiet
echo "All checks passed."
