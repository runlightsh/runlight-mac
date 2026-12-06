#!/bin/sh
# Everything that must pass before a commit: no dashes, the project generates, Shared/ builds for
# iOS, the app builds, tests pass.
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
echo "All checks passed."
