#!/bin/bash
# Builds a release binary and wraps it in MacStats.app (menu bar only, no Dock icon).
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP="build/MacStats.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp .build/release/MacStats "$APP/Contents/MacOS/MacStats"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.zinminkhant.macstats.menubar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleName</key><string>MacStats</string>
  <key>CFBundleExecutable</key><string>MacStats</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"

if [ "${1:-}" = "--install" ]; then
  pkill -f "MacStats.app/Contents/MacOS/MacStats" 2>/dev/null || true
  sleep 1
  rm -rf /Applications/MacStats.app
  cp -R "$APP" /Applications/MacStats.app
  rm -rf "$APP"   # two copies with one bundle id confuse the login item registration
  open /Applications/MacStats.app
  echo "Installed and launched /Applications/MacStats.app"
fi
