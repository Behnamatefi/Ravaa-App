#!/bin/bash
# Assembles the arm64 macOS application bundle for Ravaa from the SwiftPM build.
# Uses Apple Command Line Tools and the pinned media sources in ThirdParty.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NATIVE="$ROOT/native"
RES="$NATIVE/Resources"
SRC_RES="$NATIVE/Sources/RavaaKit/Resources"
APP="$ROOT/build/phase4.1/Ravaa.app"
CONFIG="${RAVAA_BUILD_CONFIG:-release}"
REVIEW="${RAVAA_REVIEW:-1}"
if [ "$REVIEW" = 0 ]; then
  # Keep a check of the normal target separate from the owner's development app.
  APP="$ROOT/build/phase4.1/standard/Ravaa.app"
fi
if [ "$#" -ne 0 ]; then
  if [ "$#" -ne 2 ] || [ "$1" != --output ] || [ ! -d "$2" ]; then
    echo "Usage: $0 [--output existing-directory]" >&2
    exit 2
  fi
  # Packaging and installation checks must never replace a running app.
  APP="$(cd "$2" && pwd)/Ravaa.app"
  mkdir "$APP"
fi

LIB="$NATIVE/vendor/libtinyasr.a"
PATCH_HASH="$(shasum -a 256 < "$NATIVE/Patches/tinyasr-session.patch")"
if [ ! -s "$LIB" ] || [ ! -f "$LIB.patch-sha256" ] || [ "$(cat "$LIB.patch-sha256")" != "$PATCH_HASH" ]; then
  "$ROOT/scripts/phase2/build-tinyasr.sh"
fi

echo "==> Preparing the local media reader"
MEDIA="$ROOT/build/media-libraries"
RECIPE="$(shasum -a 256 < "$ROOT/scripts/phase4/build-media.sh")"
if [ ! -x "$MEDIA/RavaaMedia" ] || [ ! -f "$MEDIA/.ravaa-build" ] || [ "$(cat "$MEDIA/.ravaa-build")" != "$RECIPE" ]; then
  "$ROOT/scripts/phase4/build-media.sh"
else
  "$ROOT/scripts/phase4/link-media.sh"
fi

echo "==> Building RavaaApp ($CONFIG)"
cd "$NATIVE"
if [ "$REVIEW" = 1 ]; then
  swift build -c "$CONFIG" --product RavaaApp -Xswiftc -DRAVAA_REVIEW
else
  swift build -c "$CONFIG" --product RavaaApp
fi
BIN="$NATIVE/.build/$CONFIG/RavaaApp"
[ -x "$BIN" ] || { echo "missing binary: $BIN" >&2; exit 1; }

echo "==> Assembling bundle"
if [ "$#" -eq 0 ]; then rm -rf "$APP"; fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Fonts" "$APP/Contents/Resources/legal"
EXECUTABLE="$APP/Contents/MacOS/RavaaApp"
cp "$BIN" "$EXECUTABLE"

# SwiftPM can add its toolchain's runpath even when all load commands name
# system libraries. Remove it from the assembled copy. Leave SwiftPM's original
# binary and symbols in place for development and crash symbolication.
codesign --remove-signature "$EXECUTABLE"
otool -l "$EXECUTABLE" | awk '/cmd LC_RPATH/ {
  getline; getline; sub(/^[[:space:]]*path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print
}' | while IFS= read -r runpath; do
  case "$runpath" in
    /usr/lib/swift|@loader_path) ;;
    /*/Developer/*|/Library/Developer/*|*.xctoolchain/*)
      install_name_tool -delete_rpath "$runpath" "$EXECUTABLE" ;;
    *) echo "Unexpected runtime search path: $runpath" >&2; exit 1 ;;
  esac
done
if [ "$CONFIG" = release ]; then strip -S -x "$EXECUTABLE"; fi

# Sign nested code before the outer bundle. No CLI, library directory or PATH lookup.
mkdir -p "$APP/Contents/Helpers"
cp "$MEDIA/RavaaMedia" "$APP/Contents/Helpers/"
codesign --verify --strict "$APP/Contents/Helpers/RavaaMedia"

# The assembled app reads only its main bundle. SwiftPM resources remain for the CLI.
cp "$SRC_RES/Localizable.json" "$APP/Contents/Resources/Localizable.json"
cp "$SRC_RES/catalog.json" "$APP/Contents/Resources/catalog.json"

# Bundled fonts (Vazirmatn and Inter, SIL OFL 1.1)
cp "$RES/Fonts/"*.ttf "$APP/Contents/Resources/Fonts/"
cp "$RES/Fonts/"*-OFL.txt "$APP/Contents/Resources/Fonts/"

# Licence and attribution texts
cp "$RES/legal/"*.txt "$APP/Contents/Resources/legal/"

# Compile the native appearance variants and retain the legacy icon for older systems.
ICON_OUTPUT="$(mktemp -d)"
trap 'rm -rf "$ICON_OUTPUT"' EXIT
xcrun actool "$RES/Ravaa.icon" --compile "$ICON_OUTPUT" --platform macosx \
  --minimum-deployment-target 14.0 --app-icon Ravaa --target-device mac \
  --output-partial-info-plist "$ICON_OUTPUT/Info.plist" --output-format human-readable-text
cp "$ICON_OUTPUT/Assets.car" "$APP/Contents/Resources/"
cp "$RES/Ravaa.icns" "$RES/Ravaa-Light.png" "$RES/Ravaa-Dark.png" "$APP/Contents/Resources/"

# Engine assets shipped compressed: Persian v2 and English/Russian/Ukrainian packs plus helpers
# These are now installed into Application Support by the shared setup service.
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>RavaaApp</string>
  <key>CFBundleIconName</key>
  <string>Ravaa</string>
  <key>CFBundleIconFile</key>
  <string>Ravaa</string>
  <key>CFBundleIdentifier</key>
  <string>com.ravaa.mac</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Ravaa</string>
  <key>CFBundleDisplayName</key>
  <string>Ravaa</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.productivity</string>
  <key>LSArchitecturePriority</key>
  <array>
    <string>arm64</string>
  </array>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>Ravaa uses the microphone to transcribe speech live on this Mac. Audio is processed locally and never leaves your Mac.</string>
  <key>NSHumanReadableCopyright</key>
  <string>Copyright © 2026 AmirMohammad Fallah. GPL-3.0-or-later.</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key>
      <string>Audio or Video</string>
      <key>CFBundleTypeRole</key>
      <string>Viewer</string>
      <key>LSHandlerRank</key>
      <string>Alternate</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>public.audio</string>
        <string>public.movie</string>
      </array>
    </dict>
  </array>
</dict>
</plist>
PLIST

# SwiftUI can save scene geometry through cfprefsd independently of HOME,
# NSWindow frame autosaving and the app support folder. Give review windows
# their own defaults domain while keeping the ordinary product identity intact.
if [ "$REVIEW" = 1 ]; then
  plutil -replace CFBundleIdentifier -string com.ravaa.mac.review41 "$APP/Contents/Info.plist"
fi
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> Signing (ad hoc, local distribution)"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | tail -2

echo "==> Bundle ready: $APP"
du -sh "$APP"
du -sh "$APP/Contents/MacOS/RavaaApp" "$APP/Contents/Resources/Fonts"
shasum -a 256 "$APP/Contents/MacOS/RavaaApp"
