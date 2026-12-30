#!/bin/zsh
# Builds the Clawper screen saver: "Clawper.saver" (default: next to this script).
# Install by double-clicking it, or copying it into ~/Library/Screen Savers, then pick it in
# System Settings → Screen Saver.
set -e
cd "$(dirname "$0")"
OUT="${1:-$PWD/Clawper.saver}"
[[ "$OUT" == *.saver ]] || { echo "output must end in .saver"; exit 1; }
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources/Shaders"
# every renderer file, but not main.swift (the app's top-level entry point)
SRCS=(journey/*.swift(N))
SRCS=(${SRCS:#journey/main.swift})
swiftc -O -target arm64-apple-macos13 -module-name ClaudeJourneySaver -emit-library \
  -o "$OUT/Contents/MacOS/ClaudeJourneySaver" \
  $SRCS journey-saver/*.swift \
  -framework Cocoa -framework Metal -framework MetalKit -framework ScreenSaver -framework AVFoundation
cp journey/shaders/*.metal "$OUT/Contents/Resources/Shaders/"
ditto journey/Art "$OUT/Contents/Resources/Art"
cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Clawper</string>
  <key>CFBundleDisplayName</key><string>Clawper</string>
  <key>CFBundleIdentifier</key><string>local.claude.journey.saver</string>
  <key>CFBundleExecutable</key><string>ClaudeJourneySaver</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>3.0</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>NSPrincipalClass</key><string>ClaudeJourneySaverView</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PLIST
codesign -s - --force --deep "$OUT" 2>/dev/null
echo "Built $OUT"
