#!/bin/bash
# Builds an unsigned Release build/apple/AtlasCAD.ipa for a physical iPad. It
# cannot be installed until a signing tool or Xcode signs it. macOS only. See
# docs/APPLE_SETUP.md.
set -euo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
OUT="$ROOT/build/apple"
[ "$(uname -s)" = Darwin ] || die 'this script needs macOS with Xcode'
[ -d "$OUT/AtlasCADCore.xcframework" ] || die 'run tools/apple/build-core.sh first'

xcodebuild build -project "$ROOT/apple/AtlasCAD.xcodeproj" -scheme AtlasCAD \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$OUT/DerivedData-ipa" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO

app="$OUT/DerivedData-ipa/Build/Products/Release-iphoneos/AtlasCAD.app"
[ "$(xcrun lipo -archs "$app/AtlasCAD" | tr -d '[:space:]')" = arm64 ] || die 'the app is not arm64'
# Not grep -q: leaving early can fail otool with SIGPIPE under pipefail.
xcrun otool -l "$app/AtlasCAD" | grep -E 'platform (2|IOS)$' >/dev/null || die 'the app is not an iOS device build'
[ -s "$app/default.metallib" ] || die 'the app has no compiled shaders'
for key in UIFileSharingEnabled LSSupportsOpeningDocumentsInPlace; do
  [ "$(plutil -extract "$key" raw -o - "$app/Info.plist")" = true ] \
    || { plutil -p "$app/Info.plist" >&2; die "Info.plist lacks $key"; }
done

stage="$(mktemp -d "$OUT/.ipa.XXXXXX")"
trap 'rm -rf "${stage:?}"' EXIT
mkdir "$stage/Payload"
cp -R "$app" "$stage/Payload/"
(cd "$stage" && zip -qry AtlasCAD.ipa Payload)
mv -f "$stage/AtlasCAD.ipa" "$OUT/AtlasCAD.ipa"
ls -l "$OUT/AtlasCAD.ipa"
shasum -a 256 "$OUT/AtlasCAD.ipa"

# --- Sizes ------------------------------------------------------------------

# The app calls no shell, sweep or loft yet, so the linker leaves their OCCT
# code out and its size says nothing about their cost. Two stripped device
# libraries from the same core estimate it: one with the functions the app has
# today, one that also keeps the three guarded tools.
lib="$OUT/AtlasCADCore.xcframework/ios-arm64/libAtlasCADCore.a"
today="$(grep -Eo 'atlas_[a-z0-9_]+\(' "$ROOT/bridge/include/AtlasCAD.h" | tr -d '(' | sort -u | sed 's/^/_/')"
[ -n "$today" ] || die 'no atlas_ functions found in AtlasCAD.h'
# makeShell, makeSweep and makeLoft of src/checked.hpp, as the linker sees them.
tools='__ZN5atlas9makeShellERKNS_10ShellInputE
__ZN5atlas9makeSweepERKNS_10SweepInputE
__ZN5atlas8makeLoftERKNS_9LoftInputE'

link_size() {  # name, functions to keep; prints the size in bytes
  # Only the listed functions are exported, so the linker drops what they do not
  # use. With -dead_strip it ignores a missing one, so compare the exports.
  local kept
  printf '%s\n' "$2" | LC_ALL=C sort >"$stage/$1.txt"
  xcrun --sdk iphoneos clang++ -target arm64-apple-ios17.0 -dynamiclib -Wl,-dead_strip \
    -Wl,-exported_symbols_list,"$stage/$1.txt" "$lib" \
    -framework Foundation -framework UIKit -o "$stage/$1.dylib" >&2 \
    || die "cannot link the size test library $1"
  kept="$(xcrun nm -gU "$stage/$1.dylib" | awk '{ print $3 }' | LC_ALL=C sort)"
  [ "$kept" = "$(cat "$stage/$1.txt")" ] || die "the size test library $1 lacks a function"
  xcrun strip -x "$stage/$1.dylib" >&2
  stat -f %z "$stage/$1.dylib"
}
app_size="$(stat -f %z "$app/AtlasCAD")"
before="$(link_size today "$today")"
after="$(link_size with-tools "$today"$'\n'"$tools")"
printf 'size: app executable %s bytes\n' "$app_size"
printf 'size: linked test library %s bytes, with shell, sweep and loft %s bytes, difference %s bytes\n' \
  "$before" "$after" "$((after - before))"
