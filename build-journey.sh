#!/bin/zsh
# Builds the Claude Journey live wallpaper: dist/Claude Journey.app
set -e
cd "$(dirname "$0")"
APP="${1:-dist/Claude Journey.app}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Shaders"
swiftc -O -target arm64-apple-macos13 -o "$APP/Contents/MacOS/ClaudeJourney" \
  journey/*.swift \
  -framework Cocoa -framework Metal -framework MetalKit -framework ServiceManagement
cp journey/shaders/*.metal "$APP/Contents/Resources/Shaders/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Claude Journey</string>
  <key>CFBundleDisplayName</key><string>Claude Journey</string>
  <key>CFBundleIdentifier</key><string>local.claude.journey</string>
  <key>CFBundleExecutable</key><string>ClaudeJourney</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>3.0</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# ---- lock-screen wallpaper extension (lockext/), bundled inside the app ----
EXT="$APP/Contents/Extensions/ClaudeJourneyLockScreen.appex"
mkdir -p "$EXT/Contents/MacOS" "$EXT/Contents/Resources/Shaders"
swiftc -O -parse-as-library -target arm64-apple-macos14 -module-name ClaudeJourneyLockScreen \
  -o "$EXT/Contents/MacOS/ClaudeJourneyLockScreen" lockext/Extension.swift lockext/Live.swift \
  $(ls journey/*.swift | grep -v -e '/main.swift$' -e '/LockScreen.swift$' -e '/LockOverlay.swift$') \
  -framework ExtensionFoundation -framework Foundation -framework QuartzCore -framework ImageIO -framework IOSurface \
  -framework Cocoa -framework Metal -framework MetalKit -framework AVFoundation -framework UniformTypeIdentifiers \
  -Xlinker -e -Xlinker _NSExtensionMain
cp journey/shaders/*.metal "$EXT/Contents/Resources/Shaders/"
cp lockext/still.png "$EXT/Contents/Resources/still.png"
cat > "$EXT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>Claude Journey</string>
  <key>CFBundleExecutable</key><string>ClaudeJourneyLockScreen</string>
  <key>CFBundleIdentifier</key><string>local.claude.journey.lockscreen</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>ClaudeJourneyLockScreen</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>3.0</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>EXAppExtensionAttributes</key><dict><key>EXExtensionPointIdentifier</key><string>com.apple.wallpaper</string></dict>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
ENT="$(mktemp -t journey-ext).entitlements"
cat > "$ENT" <<E
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>
E
# sign: a real (Apple Development) identity if present — macOS won't load the extension otherwise — else ad-hoc
ID="${SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/{print $2; exit}')}"
ID="${ID:--}"
codesign -s "$ID" --force --entitlements "$ENT" "$EXT"
codesign -s "$ID" --force "$APP"
rm -f "$ENT"
echo "Built $APP (signed: $ID)"
