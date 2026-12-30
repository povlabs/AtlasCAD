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
