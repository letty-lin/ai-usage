#!/bin/bash
# Builds "AI Usage.app" into ./build/
# Needs: macOS 13+, Xcode Command Line Tools (xcode-select --install)
set -euo pipefail
cd "$(dirname "$0")"

APP="build/AI Usage.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O src/main.swift -o "$APP/Contents/MacOS/AIUsage"

# Default app icon (water-level gauge) so the Dock never shows a blank icon while starting up.
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$APP/Contents/Resources"
if "$APP/Contents/MacOS/AIUsage" --render-icon "$ICONSET" && iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"; then
  ICON_KEY='<key>CFBundleIconFile</key><string>AppIcon</string>'
else
  ICON_KEY=''
  echo "Note: could not generate the default icon; continuing without it."
fi
rm -rf "$ICONSET"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>AIUsage</string>
<key>CFBundleIdentifier</key><string>local.aiusage.combined</string>
<key>CFBundleName</key><string>AI Usage</string>
<key>CFBundleDisplayName</key><string>AI Usage</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
$ICON_KEY
</dict></plist>
PLIST

# Ad-hoc signature (no Apple developer account needed for a locally built app)
codesign --force --sign - "$APP"

echo "Built: $APP"
echo "Run:   open \"$APP\""
