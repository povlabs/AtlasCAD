#!/bin/bash
# Type-checks the Swift app, its tests and the Metal shaders against the
# simulator SDK in about a minute, without OCCT. A pass is not a build: nothing
# is linked or run. macOS only. See docs/APPLE_SETUP.md.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
[ "$(uname -s)" = Darwin ] || { echo 'error: this script needs macOS with Xcode' >&2; exit 1; }

work="$(mktemp -d "${TMPDIR:-/tmp}/atlascad-typecheck.XXXXXX")"
trap 'rm -rf "${work:?}"' EXIT

sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
platform="$(xcrun --sdk iphonesimulator --show-sdk-platform-path)"
# DEBUG as in the test configuration.
common=(-swift-version 5 -D DEBUG -sdk "$sdk" -target arm64-apple-ios17.0-simulator
  -module-cache-path "$work/cache" -I "$ROOT/bridge/include")

app=()
while IFS= read -r file; do app+=("$file"); done < <(find "$ROOT/apple/AtlasCAD" -name '*.swift' | sort)
tests=()
while IFS= read -r file; do tests+=("$file"); done < <(find "$ROOT/apple/AtlasCADTests" -name '*.swift' | sort)

# Every part runs even after a failure, so one run reports as much as it can.
status=0
echo "==> Shaders"
xcrun --sdk iphonesimulator metal -target air64-apple-ios17.0-simulator -Wall \
  -c "$ROOT/apple/AtlasCAD/Viewport/Shaders.metal" -o "$work/shaders.air" || status=1

echo "==> App, ${#app[@]} files"
if xcrun swiftc "${common[@]}" -module-name AtlasCAD -parse-as-library -typecheck "${app[@]}" \
  && xcrun swiftc "${common[@]}" -module-name AtlasCAD -parse-as-library -enable-testing \
    -emit-module -emit-module-path "$work/AtlasCAD.swiftmodule" "${app[@]}"; then
  echo "==> Tests, ${#tests[@]} files"
  xcrun swiftc "${common[@]}" -module-name AtlasCADTests -I "$work" \
    -F "$platform/Developer/Library/Frameworks" -I "$platform/Developer/usr/lib" \
    -typecheck "${tests[@]}" || status=1
else
  status=1
fi
[ "$status" = 0 ] && echo 'Type check passed'
exit "$status"
