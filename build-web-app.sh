#!/bin/zsh
# Builds the WebGL fallback wallpaper app in ./dist/web
set -e
cd "$(dirname "$0")"
npm run build --silent
APP="dist/web/Claude Meadow (WebGL).app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/web"
swiftc -O -target arm64-apple-macos13 -o "$APP/Contents/MacOS/ClaudeMeadow" mac/web-host/main.swift \
  -framework Cocoa -framework WebKit -framework ServiceManagement
cp web/index.html web/bundle.js "$APP/Contents/Resources/web/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Claude Meadow</string>
  <key>CFBundleDisplayName</key><string>Claude Meadow</string>
  <key>CFBundleIdentifier</key><string>local.claude.meadow.webgl</string>
  <key>CFBundleExecutable</key><string>ClaudeMeadow</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign -s - --force --deep "$APP"
echo "Built $APP"
