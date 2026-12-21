#!/usr/bin/env bash
# Builds a signed, notarized disk image ready to share: build/OneTongue-<version>.dmg
#
# One-time setup (see docs/RELEASING.md):
#   1. Apple Developer Program membership
#   2. A "Developer ID Application" certificate in your Keychain (Xcode → Settings → Accounts)
#   3. Notarization credentials saved in your Keychain:
#        xcrun notarytool store-credentials OneTongue --apple-id <email> --team-id <TEAMID>
#
# Usage:  TEAM_ID=ABCDE12345 ./scripts/release.sh     (or: make release TEAM_ID=...)
# Optional: NOTARY_PROFILE (default "OneTongue")
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

: "${TEAM_ID:?Set TEAM_ID to your 10-character Apple Developer Team ID}"
NOTARY_PROFILE="${NOTARY_PROFILE:-OneTongue}"
IDENTITY="Developer ID Application"

command -v xcodegen >/dev/null || { echo "Install XcodeGen first: brew install xcodegen" >&2; exit 1; }
security find-identity -v -p codesigning | grep -q "$IDENTITY" || {
  echo "No \"$IDENTITY\" certificate found in your Keychain." >&2
  echo "Create one in Xcode → Settings → Accounts → Manage Certificates." >&2
  exit 1
}

VERSION=$(grep -E '^\s*MARKETING_VERSION:' macOS/project.yml | head -1 | awk '{print $2}')
APP="build/Build/Products/Release/OneTongue.app"
DMG="build/OneTongue-$VERSION.dmg"

echo "→ Building OneTongue $VERSION (Release, signed with $IDENTITY)"
(cd macOS && xcodegen generate --quiet)
xcodebuild -project macOS/OneTongue.xcodeproj -scheme OneTongue -configuration Release \
  -derivedDataPath build -quiet \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="$IDENTITY" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  ENABLE_HARDENED_RUNTIME=YES \
  OTHER_CODE_SIGN_FLAGS="--timestamp" \
  build

echo "→ Checking the app's signature"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "→ Creating disk image"
STAGING="build/dmg"
rm -rf "$STAGING" "$DMG"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/"
hdiutil create -volname "OneTongue" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGING"
codesign --sign "$IDENTITY" --timestamp "$DMG"

echo "→ Sending to Apple for notarization (usually a few minutes)"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait

echo "→ Attaching the notarization ticket"
xcrun stapler staple "$DMG"

echo "→ Checking that macOS will open it"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"

echo
echo "Done: $DMG"
echo "It's signed and notarized. Nothing has been uploaded anywhere."
