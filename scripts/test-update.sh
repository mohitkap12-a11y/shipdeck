#!/bin/bash
# Proves that an installed Shipdeck can update itself, before anyone depends on it: takes the app that was just built,
# makes an older copy of it, offers it the disk image from a feed on this machine and waits until the copy is new.
#
# With a beta, the older copy is the beta before it. It must ignore the new one until betas are switched on.
#
#   SPARKLE_PRIVATE=… scripts/test-update.sh <version> <disk image>
#
# It starts and quits Shipdeck and writes to its settings, so it runs on CI only.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -n "${CI:-}" ] || { echo "This test changes Shipdeck's settings. It runs on CI only." >&2; exit 1; }
VERSION="$1" DMG="$2" ID=app.shipdeck.Shipdeck PORT=8123
WORK="$(mktemp -d)"
OLD="$WORK/Shipdeck.app" PLIST="$WORK/Shipdeck.app/Contents/Info.plist"
case "$VERSION" in *-beta.*) FROM="${VERSION%%-*}-beta.0" ;; *) FROM=0.0.1 ;; esac
trap 'kill "${SERVER:-0}" 2>/dev/null || true' EXIT

ditto build/Shipdeck.app "$OLD"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $FROM" -c "Set :CFBundleVersion ${FROM//-/}" \
  -c "Set :SUFeedURL http://127.0.0.1:$PORT/appcast.xml" \
  -c "Add :NSAppTransportSecurity dict" -c "Add :NSAppTransportSecurity:NSAllowsArbitraryLoads bool true" "$PLIST"
if [ -n "${SIGN_IDENTITY:-}" ]; then codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$OLD"; else codesign --force --sign - "$OLD"; fi

mkdir "$WORK/feed"
cp "$DMG" "$WORK/feed/Shipdeck.dmg"
SIGN_UPDATE="$(find .build/artifacts -type f -name sign_update | head -1)"
SIGNATURE="$(printf '%s' "$SPARKLE_PRIVATE" | "$SIGN_UPDATE" --ed-key-file - -p "$DMG")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' build/Shipdeck.app/Contents/Info.plist)"
python3 scripts/changelog.py appcast "$VERSION" "$BUILD" "http://127.0.0.1:$PORT/Shipdeck.dmg" "$(stat -f%z "$DMG")" "$SIGNATURE" > "$WORK/feed/appcast.xml"
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$WORK/feed" > "$WORK/server.log" 2>&1 &
SERVER=$!
# Python can take a while to look up the machine's name before it listens, and Sparkle asks only once.
for _ in $(seq 90); do curl -fs "http://127.0.0.1:$PORT/appcast.xml" >/dev/null && break; sleep 1; done
curl -fsS "http://127.0.0.1:$PORT/appcast.xml" >/dev/null || { echo "::error::The test's own server did not start"; cat "$WORK/server.log"; exit 1; }

quit() {
  swift - <<'SWIFT'
import AppKit
for app in NSRunningApplication.runningApplications(withBundleIdentifier: "app.shipdeck.Shipdeck") { print("quit \(app.processIdentifier): \(app.terminate())") }
SWIFT
}
version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST" 2>/dev/null || true; }
give_up() {
  echo "::error::The update test failed: $1"
  cat "$WORK/server.log" || true
  log show --last 5m --style compact --predicate 'process == "Shipdeck" OR process == "Autoupdate" OR process == "Updater"' 2>/dev/null | grep -iE "sparkle|update|sign" | tail -40 || true
  exit 1
}

fresh() { defaults delete "$ID" 2>/dev/null || true; defaults write "$ID" lastVersion "$FROM"; }
fresh
if [ "$FROM" != 0.0.1 ]; then
  : > "$WORK/server.log"
  open -n "$OLD"
  for _ in $(seq 60); do grep -q "GET /appcast.xml" "$WORK/server.log" && break; sleep 1; done
  grep -q "GET /appcast.xml" "$WORK/server.log" || give_up "the old version never read the feed"
  sleep 15
  if grep -q "GET /Shipdeck.dmg" "$WORK/server.log"; then give_up "it took a beta that nobody asked for"; fi
  quit
  for _ in $(seq 30); do pgrep -x Shipdeck >/dev/null || break; sleep 1; done
  echo "Without the switch, $VERSION is not offered."
  fresh
  defaults write "$ID" getsBetas -bool true
fi
open -n "$OLD"
for _ in $(seq 60); do grep -q "GET /Shipdeck.dmg" "$WORK/server.log" && break; sleep 1; done
grep -q "GET /Shipdeck.dmg" "$WORK/server.log" || give_up "the old version never downloaded the new one"
# Unpacking and checking take a moment. The installer waits for the app to quit.
for _ in $(seq 60); do pgrep -x Autoupdate >/dev/null && break; sleep 1; done
sleep 5
quit
for _ in $(seq 60); do [ "$(version)" = "$VERSION" ] && break; sleep 1; done
[ "$(version)" = "$VERSION" ] || give_up "the app is still $(version)"
codesign --verify --strict --deep "$OLD" || give_up "the new app's signature is broken"

sleep 2
pgrep -x Shipdeck >/dev/null || open -n "$OLD"
sleep 8
pgrep -x Shipdeck >/dev/null || give_up "the new version does not start"
[ "$(defaults read "$ID" lastVersion)" = "$VERSION" ] || give_up "the new version did not notice that it is new"
screencapture -x "${SHOT:-$WORK/after.png}" 2>/dev/null || true
quit
for _ in $(seq 20); do pgrep -x Shipdeck >/dev/null || break; sleep 1; done
if pgrep -x Shipdeck >/dev/null; then give_up "the new version does not quit, perhaps because of the open What's New"; fi
echo "Updated $FROM to $VERSION by itself."
