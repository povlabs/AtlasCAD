#!/bin/bash
# Builds build/apple/AtlasCADCore.xcframework (iOS arm64 and simulator arm64)
# from the pinned OCCT archive, src/ and bridge/. macOS only. See
# docs/APPLE_SETUP.md. Works with the system bash 3.2.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: bash tools/apple/build-core.sh [--offline] [--jobs N] [--archive FILE]
  --offline       fail instead of downloading the OCCT archive
  --jobs N        parallel compile jobs (default: logical CPUs)
  --archive FILE  OCCT source archive (default: build/occt.tar.gz)
USAGE
}

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }

# Same pin as tools/build-occt.ps1.
readonly COMMIT=83f9abe9477af36e4ca218e1468068aed052779f  # tag V8_0_2
readonly ARCHIVE_SHA256=bfa7135a86b3c88db174637e5aa5eda72a32a21951b14ae82c79df6d7ffd4d8b
readonly URL="https://codeload.github.com/Open-Cascade-SAS/OCCT/tar.gz/$COMMIT"
readonly IOS_MIN=17.0

# The complete static closure of TKDESTEP, TKBO, TKBool, TKFillet, TKOffset,
# TKMesh and TKPrim.
readonly TOOLKITS='TKBO TKBRep TKBool TKCAF TKCDF TKDE TKDESTEP TKFillet TKG2d
TKG3d TKGeomAlgo TKGeomBase TKHLR TKLCAF TKMath TKMesh TKOffset TKPrim TKService
TKShHealing TKTopAlgo TKV3d TKVCAF TKXCAF TKXSBase TKernel'

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
readonly ROOT
readonly OUT="$ROOT/build/apple"
readonly FINAL="$OUT/AtlasCADCore.xcframework"
archive="$ROOT/build/occt.tar.gz"
offline=0
jobs=''

while [ $# -gt 0 ]; do
  case "$1" in
    --offline) offline=1; shift ;;
    --jobs) [ $# -ge 2 ] || die '--jobs needs a value'; jobs="$2"; shift 2 ;;
    --archive) [ $# -ge 2 ] || die '--archive needs a value'; archive="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done

[ "$(uname -s)" = Darwin ] || die 'this script needs macOS with Xcode'
for tool in cmake make curl shasum xcrun xcodebuild; do
  command -v "$tool" >/dev/null || die "$tool is not on PATH"
done
[ -n "$jobs" ] || jobs="$(sysctl -n hw.ncpu)"
case "$jobs" in ''|*[!0-9]*|0*) die "--jobs must be a positive integer: $jobs" ;; esac
case "$ROOT" in *[[:space:]]*) printf 'warning: OCCT builds are untested in paths with spaces: %s\n' "$ROOT" >&2 ;; esac

xcode_version="$(xcodebuild -version)" || die 'select a full Xcode with xcode-select'
xcode_build="$(printf '%s\n' "$xcode_version" | awk '/^Build version/ { print $3 }')"
[ -n "$xcode_build" ] || die 'cannot determine the Xcode build version'

mkdir -p "$OUT"
# Everything unfinished lives here: private to this run and beside the result,
# so publishing is a rename on one volume.
stage="$(mktemp -d "$OUT/.staging.XXXXXX")"
cleanup() {
  # Put the previous framework back if we stopped between the two renames.
  if [ -e "$stage/previous" ] && [ ! -e "$FINAL" ]; then
    mv "$stage/previous" "$FINAL" || { printf 'previous framework kept in %s\n' "$stage" >&2; return; }
  fi
  rm -rf "${stage:?}"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

verify_archive() {
  local actual
  actual="$(shasum -a 256 "$1" | awk '{ print $1 }')"
  [ "$actual" = "$ARCHIVE_SHA256" ] || die "SHA-256 mismatch for $1
  expected $ARCHIVE_SHA256
  actual   $actual"
}

# --- Source -----------------------------------------------------------------

readonly SOURCE="$OUT/occt-src-$COMMIT"
if [ ! -d "$SOURCE" ]; then
  if [ ! -f "$archive" ]; then
    [ "$offline" = 0 ] || die "offline and no archive at $archive"
    step "Downloading OCCT $COMMIT"
    curl --fail --location --proto '=https' --output "$stage/occt.tar.gz" "$URL"
    verify_archive "$stage/occt.tar.gz"
    mkdir -p "$(dirname "$archive")"
    mv -n "$stage/occt.tar.gz" "$archive"
  fi
  verify_archive "$archive"
  step 'Extracting OCCT'
  mkdir "$stage/occt-src"
  tar -xzf "$archive" -C "$stage/occt-src" --strip-components=1
  mv "$stage/occt-src" "$SOURCE"
fi
for want in 'MAJOR 8' 'MINOR 0' 'MAINTENANCE 2'; do
  grep -Eq "OCC_VERSION_$want *\)" "$SOURCE/adm/cmake/version.cmake" \
    || die "$SOURCE is not OCCT 8.0.2"
done

# --- One platform -----------------------------------------------------------

check_platform() {  # library, LC_BUILD_VERSION platform number, its name
  local archs seen
  archs="$(xcrun lipo -archs "$1" | tr -d '[:space:]')"
  [ "$archs" = arm64 ] || die "$1 contains '$archs' instead of arm64"
  seen="$(xcrun otool -l "$1" | awk '$1 == "platform" { print "platform", $2 }
    $1 == "minos" { print "minos", $2 }' | sort -u)"
  case "$seen" in
    "minos $IOS_MIN"$'\n'"platform $2"|"minos $IOS_MIN"$'\n'"platform $3") ;;
    *) die "$1 has unexpected build versions:
$seen" ;;
  esac
}

build_platform() {  # SDK name, platform number, platform name, target triple
  local sdk="$1" number="$2" name="$3" triple="$4"
  local sdk_path sdk_version tree occt inc found expected lib tk symbol
  sdk_path="$(xcrun --sdk "$sdk" --show-sdk-path)"
  sdk_version="$(xcrun --sdk "$sdk" --show-sdk-version)"
  # A different SDK or Xcode never reuses stale objects or CMake caches.
  tree="$OUT/$sdk$sdk_version-$xcode_build"
  occt="$tree/occt"

  local toolchain
  toolchain=(
    -G 'Unix Makefiles'
    -DCMAKE_SYSTEM_NAME=iOS
    "-DCMAKE_OSX_SYSROOT=$sdk_path"
    -DCMAKE_OSX_ARCHITECTURES=arm64
    "-DCMAKE_OSX_DEPLOYMENT_TARGET=$IOS_MIN"
    -DCMAKE_BUILD_TYPE=Release
  )

  step "Building OCCT for $sdk $sdk_version"
  # Exceptions stay enabled: Release checks must behave as in the Phase 1 build.
  cmake -S "$SOURCE" -B "$occt" "${toolchain[@]}" \
    -DBUILD_LIBRARY_TYPE=Static \
    -DBUILD_USE_PCH=OFF \
    -DBUILD_RELEASE_DISABLE_EXCEPTIONS=OFF \
    -DBUILD_MODULE_FoundationClasses=OFF \
    -DBUILD_MODULE_ModelingData=OFF \
    -DBUILD_MODULE_ModelingAlgorithms=OFF \
    -DBUILD_MODULE_Visualization=OFF \
    -DBUILD_MODULE_ApplicationFramework=OFF \
    -DBUILD_MODULE_DataExchange=OFF \
    -DBUILD_MODULE_Draw=OFF \
    '-DBUILD_ADDITIONAL_TOOLKITS=TKPrim TKBO TKBool TKFillet TKOffset TKMesh TKDESTEP' \
    -DUSE_FREETYPE=OFF \
    -DUSE_TK=OFF \
    -DUSE_TBB=OFF \
    -DCMAKE_EXPORT_NO_PACKAGE_REGISTRY=ON
  cmake --build "$occt" --parallel "$jobs" --target TKDESTEP TKBO TKBool TKFillet TKOffset TKMesh TKPrim

  found="$(find "$occt" -type f -name 'libTK*.a' -exec basename {} .a \; | sed 's/^lib//' | LC_ALL=C sort)"
  expected="$(printf '%s\n' $TOOLKITS | LC_ALL=C sort)"
  [ "$found" = "$expected" ] || die "unexpected OCCT toolkits for $sdk:
$(diff <(printf '%s\n' "$expected") <(printf '%s\n' "$found") || true)"
  inc="$occt/include/opencascade"  # "inc" only on Windows
  [ -f "$inc/Standard_Version.hxx" ] || die "no OCCT headers in $inc"

  step "Building the AtlasCAD core for $sdk"
  cmake -S "$ROOT/tools/apple" -B "$tree/core" "${toolchain[@]}" "-DOCCT_INCLUDE_DIR=$inc"
  cmake --build "$tree/core" --parallel "$jobs" --target atlas_bridge

  step "Merging and checking the $sdk library"
  local inputs
  inputs=("$tree/core/libatlas_bridge.a")
  for tk in $TOOLKITS; do
    inputs+=("$(find "$occt" -type f -name "lib$tk.a")")
  done
  mkdir "$stage/$sdk"
  lib="$stage/$sdk/libAtlasCADCore.a"
  # libtool merges archives without extracting, so equal member names are safe.
  ZERO_AR_DATE=1 xcrun libtool -static -no_warning_for_no_symbols -o "$lib" "${inputs[@]}"
  check_platform "$lib" "$number" "$name"

  # The C module must import as plain C, and every function it declares must
  # link from this one library plus the frameworks the Xcode project names.
  printf '#include "AtlasCAD.h"\n' >"$stage/$sdk/probe.c"
  xcrun --sdk "$sdk" clang -target "$triple" -std=c99 -Wall -Werror -fmodules \
    "-fmodules-cache-path=$stage/$sdk/modules" -I "$stage/include" \
    -fsyntax-only "$stage/$sdk/probe.c"
  local required
  required=()
  for symbol in $functions; do
    required+=(-Xlinker -u -Xlinker "_$symbol")
  done
  xcrun --sdk "$sdk" clang++ -target "$triple" -dynamiclib "${required[@]}" "$lib" \
    -framework Foundation -framework UIKit -o "$stage/$sdk/probe.dylib"
}

# --- Public C module --------------------------------------------------------

mkdir "$stage/include"
cp "$ROOT/bridge/include/AtlasCAD.h" "$ROOT/bridge/include/module.modulemap" "$stage/include/"
grep -Eq '^[[:space:]]*(framework[[:space:]]+)?module[[:space:]]+AtlasCADCore([[:space:]{]|$)' \
  "$stage/include/module.modulemap" || die 'bridge/include/module.modulemap must define module AtlasCADCore'
functions="$(grep -Eo 'atlas_[a-z0-9_]+\(' "$stage/include/AtlasCAD.h" | tr -d '(' | sort -u)"
[ -n "$functions" ] || die 'no atlas_ functions found in AtlasCAD.h'

build_platform iphoneos 2 IOS "arm64-apple-ios$IOS_MIN"
build_platform iphonesimulator 7 IOSSIMULATOR "arm64-apple-ios$IOS_MIN-simulator"

# --- XCFramework ------------------------------------------------------------

step 'Packaging'
new="$stage/AtlasCADCore.xcframework"
xcodebuild -create-xcframework \
  -library "$stage/iphoneos/libAtlasCADCore.a" -headers "$stage/include" \
  -library "$stage/iphonesimulator/libAtlasCADCore.a" -headers "$stage/include" \
  -output "$new"

is_our_framework() {
  local slice
  [ ! -L "$1" ] && [ -f "$1/Info.plist" ] || return 1
  for slice in ios-arm64 ios-arm64-simulator; do
    [ -f "$1/$slice/libAtlasCADCore.a" ] && [ -f "$1/$slice/Headers/AtlasCAD.h" ] \
      && [ -f "$1/$slice/Headers/module.modulemap" ] || return 1
  done
}
plutil -lint "$new/Info.plist"
is_our_framework "$new" || die 'the new XCFramework is incomplete; nothing was replaced'
check_platform "$new/ios-arm64/libAtlasCADCore.a" 2 IOS
check_platform "$new/ios-arm64-simulator/libAtlasCADCore.a" 7 IOSSIMULATOR

if [ -e "$FINAL" ] || [ -L "$FINAL" ]; then
  is_our_framework "$FINAL" || die "$FINAL was not made by this script; move it away first"
  mv "$FINAL" "$stage/previous"
fi
mv "$new" "$FINAL"  # cleanup restores the previous one if this fails

step 'Done'
printf '%s\n' "$xcode_version" "OCCT $COMMIT" "$FINAL"
shasum -a 256 "$FINAL"/*/libAtlasCADCore.a
