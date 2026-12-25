#!/bin/bash
# Puts build/Shipdeck.app into dist/Shipdeck-<version>.dmg. Usage: scripts/make-dmg.sh <version>
# SIGN_IDENTITY signs the disk image too, which notarization needs.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?usage: make-dmg.sh <version>}"
DMG="dist/Shipdeck-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p dist
ditto build/Shipdeck.app "$STAGE/Shipdeck.app"
ln -s /Applications "$STAGE/Applications"
# On CI, hdiutil sometimes says "Resource busy". It works a moment later.
for try in 1 2 3 4 5; do
  rm -f "$DMG"
  if hdiutil create -quiet -volname Shipdeck -srcfolder "$STAGE" -ov -format UDZO "$DMG"; then break; fi
  [ "$try" -lt 5 ] || { echo "error: hdiutil failed 5 times" >&2; exit 1; }
  sleep $((try * 5))
done
[ -z "${SIGN_IDENTITY:-}" ] || codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
echo "Created $DMG"
