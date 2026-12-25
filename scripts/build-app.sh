#!/bin/bash
# Builds build/Shipdeck.app and build/Shipdeck.zip.
#
#   VERSION=1.0.0            version shown in About (default: from the last tag)
#   SIGN_IDENTITY="Developer ID Application: …"   real signature (default: ad hoc, for your own Mac)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-0.1.0}"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
CLIENT_ID="$(cat Resources/github-client-id.txt 2>/dev/null | tr -d '[:space:]' || true)"
APP=build/Shipdeck.app

swift build -c release --product Shipdeck

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Shipdeck" "$APP/Contents/MacOS/Shipdeck"
iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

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
</dict>
</plist>
PLIST

if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"
ditto -c -k --keepParent "$APP" build/Shipdeck.zip
echo "Built Shipdeck $VERSION ($BUILD)"
