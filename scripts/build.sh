#!/bin/bash
# Builds Unwine.app (release, arm64) into dist/ and ad-hoc signs it.
set -euo pipefail
cd "$(dirname "$0")/.."

# The version comes from CHANGELOG.md, so no version ships without its "What's new" entry: the
# newest "## 1.0.3 · …" heading is the version, and the number of headings is the build number.
VERSION="$(awk '/^## [0-9]/ { print $2; exit }' CHANGELOG.md)"
BUILD="$(grep -c '^## [0-9]' CHANGELOG.md)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "✗ CHANGELOG.md needs a heading such as \"## 1.0.4 · not released yet\" at the top"; exit 1; }
awk '/^## [0-9]/ { n++; next } n == 1 && /^- / { found = 1 } END { exit !found }' CHANGELOG.md \
  || { echo "✗ CHANGELOG.md: write what changed under \"## $VERSION\" first, one \"- \" line for each change"; exit 1; }
APP="dist/Unwine.app"

# The macOS 27 SDK turns SwiftUI's @State into a compiler plugin that the Command Line
# Tools do not ship, so build against the macOS 26 SDK when it is there. The app runs on 27 too.
for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk; do
  [ -d "$sdk" ] && { export SDKROOT="$sdk"; break; }
done
echo "▸ Compiling Unwine $VERSION ($BUILD) (SDK: ${SDKROOT:-default})"
swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/Unwine"

# The game helper loads into Wine (x86_64) and into the Apple silicon tools of the same start (arm64).
echo "▸ Compiling the game helper"
HELPER="$(dirname "$BIN")/UnwineGameHelper.dylib"
clang -dynamiclib -arch x86_64 -arch arm64 -O2 -fblocks -Wall -Wextra -Wno-unused-parameter -mmacosx-version-min=15.0 \
  -lobjc -install_name @rpath/UnwineGameHelper.dylib -o "$HELPER" Sources/GameHelper/GameHelper.c

echo "▸ Making icon"
if [ ! -f Resources/AppIcon.icns ] || [ Resources/AppIcon.png -nt Resources/AppIcon.icns ]; then
  ICONSET="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
fi

# PEAK's room code repair is a Windows .NET DLL. Mods/PeakRoomFix/build.sh makes it, and it is in the repo.
MOD="Mods/PeakRoomFix"
[ "$(shasum -a 256 < "$MOD/PeakRoomFix.cs")" = "$(cat "$MOD/source.sha256")" ] \
  || { echo "✗ $MOD/PeakRoomFix.cs changed after its DLL was made. Run $MOD/build.sh first"; exit 1; }

echo "▸ Assembling bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/Unwine"
cp "$HELPER" "$APP/Contents/Frameworks/UnwineGameHelper.dylib"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp CHANGELOG.md "$APP/Contents/Resources/CHANGELOG.md"     # the "What's new" window reads it
cp "$MOD/PeakRoomFix.dll" "$APP/Contents/Resources/PeakRoomFix.dll"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>Unwine</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>app.unwine.Unwine</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>Unwine</string>
  <key>CFBundleDisplayName</key><string>Unwine</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
  <key>NSHumanReadableCopyright</key><string>Free software (GPL-3.0). Wine is LGPL. Steam is Valve's.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>Unwine looks for Apple's Game Porting Toolkit file you downloaded, to add GPTK.</string>
  <!-- "Open With > Unwine" and a drop on the Dock icon add a Windows program as a game. -->
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Windows program</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>com.microsoft.windows-executable</string></array>
    </dict>
  </array>
  <!-- A Windows app's own Mac app (in ~/Applications/Unwine Apps) hands Unwine "unwine://open?program=<id>&file=<path>". -->
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>app.unwine.open</string>
      <key>CFBundleURLSchemes</key><array><string>unwine</string></array>
    </dict>
  </array>
  <key>UnwineUpdateRepo</key><string>${UNWINE_UPDATE_REPO:-chansekhung/unwine}</string>
</dict>
</plist>
PLIST

echo "▸ Signing (ad-hoc)"
codesign --force --deep --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP" && echo "✓ Built $APP ($(du -sh "$APP" | cut -f1))"
