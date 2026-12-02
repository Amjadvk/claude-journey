#!/bin/zsh
# Builds the native Metal wallpaper: dist/Claude Meadow.app
set -e
cd "$(dirname "$0")"
APP="${1:-dist/Claude Meadow.app}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -target arm64-apple-macos13 -o "$APP/Contents/MacOS/ClaudeMeadow" \
  mac/main.swift mac/Renderer.swift mac/Scene.swift \
  -framework Cocoa -framework Metal -framework MetalKit -framework ServiceManagement
cp mac/Shaders.metal "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Claude Meadow</string>
  <key>CFBundleDisplayName</key><string>Claude Meadow</string>
  <key>CFBundleIdentifier</key><string>local.claude.meadow</string>
  <key>CFBundleExecutable</key><string>ClaudeMeadow</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2.0</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign -s - --force --deep "$APP" 2>/dev/null
echo "Built $APP"
