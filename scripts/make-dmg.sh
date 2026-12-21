#!/usr/bin/env bash
# Builds an UNSIGNED disk image for local testing: build/OneTongue.dmg
# Don't publish it: other Macs will refuse to open an unsigned, un-notarized app.
# Usage: ./scripts/make-dmg.sh   (or: make dmg)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

command -v xcodegen >/dev/null || { echo "Install XcodeGen first: brew install xcodegen" >&2; exit 1; }

echo "→ Building (Release)"
(cd macOS && xcodegen generate --quiet)
xcodebuild -project macOS/OneTongue.xcodeproj -scheme OneTongue -configuration Release \
  -derivedDataPath build -quiet build

STAGING="build/dmg"
rm -rf "$STAGING" build/OneTongue.dmg
mkdir -p "$STAGING"
cp -R build/Build/Products/Release/OneTongue.app "$STAGING/"

echo "→ Creating disk image"
hdiutil create -volname "OneTongue" -srcfolder "$STAGING" -ov -format UDZO build/OneTongue.dmg >/dev/null
rm -rf "$STAGING"

echo
echo "Created build/OneTongue.dmg (unsigned: for testing on this Mac only)."
echo "Open it and double-click OneTongue to run the installer."
