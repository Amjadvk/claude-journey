#!/bin/zsh
# Builds Clawper, the live wallpaper: dist/Clawper.app (universal: Apple Silicon + Intel)
#   APP_VERSION=3.1.0 ./build-journey.sh [out.app]
# APP_BUILD (the counter Sparkle compares) defaults to a timestamp, so it always goes up.
set -e
cd "$(dirname "$0")"
APP="${1:-dist/Clawper.app}"
VERSION="${APP_VERSION:-3.1.0}"
BUILD="${APP_BUILD:-$(date +%y%m%d%H%M)}"
SPARKLE=vendor/Sparkle.framework
TMP="$(mktemp -d -t journey-build)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Shaders" "$APP/Contents/Frameworks"
# one binary per architecture, then joined (both at once: several source files at a time in each)
pids=()
for ARCH in arm64 x86_64; do
  swiftc -O -j 4 -target $ARCH-apple-macos13 -module-name ClaudeJourney -o "$TMP/ClaudeJourney-$ARCH" \
    journey/*.swift \
    -F vendor -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -framework Cocoa -framework Metal -framework MetalKit -framework ServiceManagement &
  pids+=($!)
done
for P in $pids; do wait $P; done
lipo -create "$TMP"/ClaudeJourney-arm64 "$TMP"/ClaudeJourney-x86_64 -output "$APP/Contents/MacOS/ClaudeJourney"
ditto "$SPARKLE" "$APP/Contents/Frameworks/Sparkle.framework"   # ditto keeps the framework's symlinks
cp journey/shaders/*.metal "$APP/Contents/Resources/Shaders/"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Clawper</string>
  <key>CFBundleDisplayName</key><string>Clawper</string>
  <key>CFBundleIdentifier</key><string>local.claude.journey</string>
  <key>CFBundleExecutable</key><string>ClaudeJourney</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>SUFeedURL</key><string>https://qstore.pages.dev/apps/clawper/appcast.xml</string>
  <key>SUPublicEDKey</key><string>M0oJuHc4OHLR+GvxbI8oOsFmXaA2+gJBgJ6knI2cXzU=</string>
  <key>SUEnableAutomaticChecks</key><true/>
</dict></plist>
PLIST
# ---- lock-screen wallpaper extension (lockext/), bundled inside the app ----
EXT="$APP/Contents/Extensions/ClaudeJourneyLockScreen.appex"
mkdir -p "$EXT/Contents/MacOS" "$EXT/Contents/Resources/Shaders" "$EXT/Contents/Resources/Art"
pids=()
for ARCH in arm64 x86_64; do
  swiftc -O -j 4 -parse-as-library -target $ARCH-apple-macos14 -module-name ClaudeJourneyLockScreen \
    -o "$TMP/ClaudeJourneyLockScreen-$ARCH" lockext/Extension.swift lockext/Live.swift \
    $(ls journey/*.swift | grep -v -e '/main.swift$' -e '/LockScreen.swift$' -e '/LockOverlay.swift$' -e '/DeskWatch.swift$') \
    -framework ExtensionFoundation -framework Foundation -framework QuartzCore -framework ImageIO -framework IOSurface \
    -framework Cocoa -framework Metal -framework MetalKit -framework AVFoundation -framework UniformTypeIdentifiers \
    -Xlinker -e -Xlinker _NSExtensionMain &
  pids+=($!)
done
for P in $pids; do wait $P; done
lipo -create "$TMP"/ClaudeJourneyLockScreen-arm64 "$TMP"/ClaudeJourneyLockScreen-x86_64 \
  -output "$EXT/Contents/MacOS/ClaudeJourneyLockScreen"
cp journey/shaders/*.metal "$EXT/Contents/Resources/Shaders/"
ditto journey/Art "$EXT/Contents/Resources/Art"      # (the only copy: the app reads it from here, see GPU.artDir)
cp lockext/still.heic "$EXT/Contents/Resources/still.heic"
cat > "$EXT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>Clawper</string>
  <key>CFBundleExecutable</key><string>ClaudeJourneyLockScreen</string>
  <key>CFBundleIdentifier</key><string>local.claude.journey.lockscreen</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>ClaudeJourneyLockScreen</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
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
# inside-out: Sparkle's helpers, then Sparkle, then the extension, then the app. No --deep and no
# --options runtime (hardened runtime's library validation would reject the embedded framework).
FW="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
for X in "$FW"/XPCServices/*.xpc "$FW/Autoupdate" "$FW/Updater.app" "$APP/Contents/Frameworks/Sparkle.framework"; do
  codesign -s "$ID" --force --timestamp=none "$X"
done
codesign -s "$ID" --force --timestamp=none --entitlements "$ENT" "$EXT"
codesign -s "$ID" --force --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
rm -f "$ENT"; rm -rf "$TMP"
# what QStore reads next to the app
APPDIR="$(dirname "$APP")"
cp STORE.md CHANGELOG.md "$APPDIR/" 2>/dev/null || true
# keep this build copy out of LaunchServices: macOS could otherwise bind the lock screen / screen saver
# to its extension instead of the installed app's (and fail once the copy is rebuilt or removed)
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" 2>/dev/null || true
echo "Built $APP $VERSION ($BUILD), signed: $ID"
