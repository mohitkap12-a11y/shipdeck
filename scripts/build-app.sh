#!/bin/bash
# Builds build/Shipdeck.app and build/Shipdeck.zip.
#
#   VERSION=1.0.0                 shown in About, and compared by the updater (default 0.1.0)
#   SIGN_IDENTITY="Developer ID Application: …"   real signature (default: ad hoc, for your own Mac)
#   SPARKLE_PUBLIC_ED_KEY=…       public key that updates are checked against. Without it, the app never updates itself.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
# Sparkle ignores everything after a hyphen when it compares, so 1.1.0-rc1 becomes build 1.1.0rc1.
BUILD="${VERSION//-/}"
CLIENT_ID="$(cat Resources/github-client-id.txt 2>/dev/null | tr -d '[:space:]' || true)"
KEY="${SPARKLE_PUBLIC_ED_KEY:-}"
FEED="https://mohitkap12-a11y.github.io/shipdeck/appcast.xml"
APP=build/Shipdeck.app

if [ -n "${SIGN_IDENTITY:-}" ] && [ -z "$KEY" ]; then
  echo "error: a signed build needs SPARKLE_PUBLIC_ED_KEY, or it could never update itself" >&2
  exit 1
fi

# --disable-keychain: the Mac mini's runner is a background service with a locked login keychain, where SwiftPM's credential
# lookup for the Sparkle download fails with -25308. Nothing here needs credentials.
swift build --disable-keychain -c release --product Shipdeck
BIN="$(swift build --disable-keychain -c release --show-bin-path)"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/Shipdeck" "$APP/Contents/MacOS/Shipdeck"
iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cp CHANGELOG.md "$APP/Contents/Resources/CHANGELOG.md"

# Sparkle. Its XPC services are only for sandboxed apps, and Shipdeck is not one.
FW="$APP/Contents/Frameworks/Sparkle.framework"
SOURCE="$(find "$BIN" .build/artifacts -type d -name Sparkle.framework 2>/dev/null | head -1 || true)"
[ -n "$SOURCE" ] || { echo "error: Sparkle.framework not found after the build" >&2; exit 1; }
ditto "$SOURCE" "$FW"
rm -rf "$FW/Versions/B/XPCServices" "$FW/XPCServices"
finds_frameworks() { otool -l "$APP/Contents/MacOS/Shipdeck" | grep -c '@executable_path/../Frameworks' >/dev/null; }
finds_frameworks || install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Shipdeck"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>app.shipdeck.Shipdeck</string>
  <key>CFBundleName</key><string>Shipdeck</string>
  <key>CFBundleDisplayName</key><string>Shipdeck</string>
  <key>CFBundleExecutable</key><string>Shipdeck</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>© 2026 Mohit Kapoor. Not affiliated with GitHub.</string>
  <key>SDGitHubClientID</key><string>$CLIENT_ID</string>
  <key>SUFeedURL</key><string>$FEED</string>
  <key>SUPublicEDKey</key><string>$KEY</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUAutomaticallyUpdate</key><true/>
  <key>SUScheduledCheckInterval</key><integer>86400</integer>
</dict>
</plist>
PLIST

# From the inside out, so that notarization accepts every nested program.
OPTIONS=(--force --sign -)
[ -z "${SIGN_IDENTITY:-}" ] || OPTIONS=(--force --options runtime --timestamp --sign "$SIGN_IDENTITY")
for part in "$FW/Versions/B/Autoupdate" "$FW/Versions/B/Updater.app" "$FW" "$APP"; do codesign "${OPTIONS[@]}" "$part"; done
codesign --verify --strict --deep "$APP"

ditto -c -k --keepParent "$APP" build/Shipdeck.zip
echo "Built Shipdeck $VERSION"
