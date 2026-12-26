#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
APP="$PROJECT_ROOT/dist/SwiftTune.app"
swift build -c release --product SwiftTune -Xswiftc -warnings-as-errors
BIN_DIR="$(swift build -c release --show-bin-path)"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$PROJECT_ROOT/.build/SwiftTune.iconset"
cp "$BIN_DIR/SwiftTune" "$APP/Contents/MacOS/SwiftTune"
swift scripts/generate_icon.swift "$PROJECT_ROOT/.build/SwiftTune.iconset"
iconutil -c icns "$PROJECT_ROOT/.build/SwiftTune.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>SwiftTune</string>
  <key>CFBundleDisplayName</key><string>SwiftTune</string>
  <key>CFBundleExecutable</key><string>SwiftTune</string>
  <key>CFBundleIdentifier</key><string>com.personal.swifttune</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Copyright © 2026 SwiftTune. All rights reserved.</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist"
bash "$PROJECT_ROOT/sign-mac-app.sh" "$APP" "/Applications/SwiftTune.app" --options runtime --timestamp=none
echo "Built: $APP"
