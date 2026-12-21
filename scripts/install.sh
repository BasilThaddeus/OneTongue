#!/usr/bin/env bash
# Builds OneTongue and installs it as an input method for the current user.
# Usage: ./scripts/install.sh   (or: make install)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if ! command -v xcodegen >/dev/null; then
  echo "XcodeGen is required. Install it with: brew install xcodegen" >&2
  exit 1
fi

echo "→ Generating Xcode project"
(cd macOS && xcodegen generate --quiet)

# Signing is optional. With a free "Apple Development" certificate, the signature stays the
# same from build to build, so macOS keeps OneTongue's Accessibility and Keychain
# permissions across updates. Without one (or if signing fails for any reason), the build
# is ad-hoc signed, as before. Set ONETONGUE_ADHOC=1 to always skip signing.
build() {
  xcodebuild -project macOS/OneTongue.xcodeproj -scheme OneTongue -configuration Release \
    -derivedDataPath build -quiet "$@" build
}

TEAM_ID=""
if [ -z "${ONETONGUE_ADHOC:-}" ] && security find-identity -v -p codesigning 2>/dev/null | grep -q "Apple Development"; then
  # The team ID is the certificate's "OU" (organizational unit) field.
  TEAM_ID=$(security find-certificate -c "Apple Development" -p 2>/dev/null \
    | openssl x509 -noout -subject 2>/dev/null \
    | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' | head -1) || TEAM_ID=""
fi

echo "→ Building (Release)"
if [ -n "$TEAM_ID" ] && build CODE_SIGN_IDENTITY="Apple Development" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="$TEAM_ID" 2>/dev/null; then
  echo "  Signed with your Apple Development certificate (team $TEAM_ID)"
else
  [ -n "$TEAM_ID" ] && echo "  Signing with your certificate didn't work; building without it instead"
  build
  echo "  Ad-hoc signed: after rebuilding, macOS may ask for permissions again (see docs/SIGNING.md)"
fi

APP="build/Build/Products/Release/OneTongue.app"
DEST="$HOME/Library/Input Methods"
mkdir -p "$DEST"

echo "→ Installing to $DEST"
# Stop the running copy so macOS loads the new one.
pkill -x OneTongue 2>/dev/null || true
rm -rf "$DEST/OneTongue.app"
cp -R "$APP" "$DEST/"

echo "→ Registering the input source"
swift "$ROOT/scripts/register-input-source.swift" "$DEST/OneTongue.app"
/System/Library/CoreServices/pbs -update 2>/dev/null || true  # Services → Translate with OneTongue

cat <<'MSG'

Done. To start using OneTongue:
  1. Open System Settings → Keyboard → Text Input → Input Sources → Edit…
  2. Click +, choose English, and add "OneTongue" (if it's not listed, log out and back in).
  3. Switch to OneTongue from the input menu in the menu bar (or with ⌃Space).
  4. Type in any app. Press ⌃⌥T to turn translation on or off.

Changed the icon or name? macOS caches them: log out and back in to see the update.

Apple's on-device engine needs the languages downloaded first:
  System Settings → General → Language & Region → Translation Languages.
MSG
