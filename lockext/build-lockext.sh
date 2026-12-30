#!/bin/zsh
# Builds a test host app containing the Claude Journey wallpaper extension.
# usage: ./build-lockext.sh [out-dir]   (default: ../wip/lock)   — never touches dist/ or the live app.
set -e
cd "$(dirname "$0")"
OUT="${1:-$PWD/../wip/lock}"
HOST="$OUT/ClaudeJourneyLock.app"
EXT="$HOST/Contents/Extensions/ClaudeJourneyWallpaper.appex"
ID="${SIGN_ID:-Apple Development: amjadvktdr@gmail.com (6489K53ZSG)}"
rm -rf "$HOST"; mkdir -p "$HOST/Contents/MacOS" "$EXT/Contents/MacOS"
# extension
swiftc -O -parse-as-library -target arm64-apple-macos14 -module-name ClaudeJourneyWallpaper \
  -o "$EXT/Contents/MacOS/ClaudeJourneyWallpaper" Extension.swift Live.swift \
  $(ls ../journey/*.swift | grep -v '/main.swift$') \
  -framework ExtensionFoundation -framework Foundation -framework QuartzCore -framework ImageIO -framework IOSurface \
  -framework Cocoa -framework Metal -framework MetalKit -framework AVFoundation -framework UniformTypeIdentifiers \
  -Xlinker -e -Xlinker _NSExtensionMain
cat > "$EXT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>Claude Journey</string>
  <key>CFBundleExecutable</key><string>ClaudeJourneyWallpaper</string>
  <key>CFBundleIdentifier</key><string>local.claude.journey.lock.wallpaper</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>ClaudeJourneyWallpaper</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>EXAppExtensionAttributes</key><dict><key>EXExtensionPointIdentifier</key><string>com.apple.wallpaper</string></dict>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
mkdir -p "$EXT/Contents/Resources/Shaders"; [ -f still.heic ] && cp still.heic "$EXT/Contents/Resources/still.heic"
cp ../journey/shaders/*.metal "$EXT/Contents/Resources/Shaders/"   # the engine compiles these at runtime
cat > "$OUT/ext.entitlements" <<ENT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>
ENT
# host (does nothing yet; it only carries the extension)
cat > "$OUT/host.swift" <<SW
import AppKit
let app = NSApplication.shared; app.setActivationPolicy(.accessory); app.run()
SW
swiftc -O -target arm64-apple-macos14 -o "$HOST/Contents/MacOS/ClaudeJourneyLock" "$OUT/host.swift" -framework AppKit
cat > "$HOST/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>ClaudeJourneyLock</string>
  <key>CFBundleIdentifier</key><string>local.claude.journey.lock</string>
  <key>CFBundleName</key><string>ClaudeJourneyLock</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign -s "$ID" --force --entitlements "$OUT/ext.entitlements" "$EXT"
codesign -s "$ID" --force "$HOST"
echo "Built $HOST"
