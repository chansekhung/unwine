#!/bin/bash
# Makes PeakRoomFix.dll from PeakRoomFix.cs with the C# compiler in Wine's Mono, so no other tools are
# needed. It reads PEAK's own DLLs and BepInEx's as references, so PEAK must be on this Mac with the
# repair (or another BepInEx 5) in it. Run it after each change in the .cs file: scripts/build.sh checks.
#   PEAK_DIR=<PEAK's folder>  ENGINE_DIR=<an Unwine engine>  Mods/PeakRoomFix/build.sh
set -euo pipefail
cd "$(dirname "$0")"
PEAK="${PEAK_DIR:-$HOME/Library/Application Support/Steam/steamapps/common/PEAK}"
ENGINE="${ENGINE_DIR:-$(ls -dt "$HOME/Library/Application Support/Unwine/Engines/"*/ | head -1)}"; ENGINE="${ENGINE%/}"
[ -f "$PEAK/BepInEx/core/BepInEx.dll" ] || { echo "✗ No BepInEx 5 in $PEAK"; exit 1; }
MCS="$(ls "$ENGINE/wine/share/wine/mono/"*/lib/mono/4.5/mcs.exe | head -1)"

# A Windows folder of its own, in the ignored build folder, so no game's bottle is touched.
WORK="$(cd ../.. && pwd)/.build/peak-room-fix"; mkdir -p "$WORK/refs"
cp "$PEAK/PEAK_Data/Managed/"*.dll "$PEAK/BepInEx/core/BepInEx.dll" "$PEAK/BepInEx/core/0Harmony.dll" "$WORK/refs/"
rm -f "$WORK/refs/"*firstpass*.dll "$WORK/PeakRoomFix.dll"; cp PeakRoomFix.cs "$WORK/"
cd "$WORK"
{ printf '%s\n' -target:library -nostdlib -noconfig -optimize+ -langversion:7.2 -out:PeakRoomFix.dll; printf -- '-r:%s\n' refs/*.dll; echo PeakRoomFix.cs; } > args.rsp
export WINEPREFIX="$WORK/bottle" WINEDEBUG=-all WINEDLLOVERRIDES="mshtml=;winemenubuilder.exe=d" WINEMSYNC=1 SikarugirAppWine11=1
export WINELOADER="$ENGINE/wine/bin/wine" WINESERVER="$ENGINE/wine/bin/wineserver"
export DYLD_FALLBACK_LIBRARY_PATH="$ENGINE/wine/lib:$ENGINE/runtime/Frameworks:/usr/lib"
[ -d "$WINEPREFIX" ] || "$WINELOADER" wineboot -i >/dev/null 2>&1
"$WINELOADER" "$MCS" @args.rsp 2>&1 | grep -v msync || true
"$WINESERVER" -k 2>/dev/null || true
cd - >/dev/null
[ -f "$WORK/PeakRoomFix.dll" ] || { echo "✗ Not made"; exit 1; }
cp "$WORK/PeakRoomFix.dll" PeakRoomFix.dll
shasum -a 256 < PeakRoomFix.cs > source.sha256
echo "✓ $(ls -l PeakRoomFix.dll | awk '{print $5}') bytes: Mods/PeakRoomFix/PeakRoomFix.dll"
