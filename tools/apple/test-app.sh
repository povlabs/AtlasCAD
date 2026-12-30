#!/bin/bash
# Runs the hosted AtlasCADTests suite. macOS only. See docs/APPLE_SETUP.md.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  bash tools/apple/test-app.sh simulator [UDID]
  bash tools/apple/test-app.sh device UDID [--provision] [--build-only | --run-only]

  --provision   let Xcode contact Apple to create or update signing profiles
                and register the device with the team
  --build-only  build and sign, do not run
  --run-only    run what --build-only built

Device builds need ATLASCAD_TEAM_ID. ATLASCAD_BUNDLE_ID is optional
(default org.atlascad.proof).
USAGE
}
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
OUT="$ROOT/build/apple"

[ $# -gt 0 ] || { usage >&2; exit 2; }
kind="$1"; shift
case "$kind" in
  simulator|device) ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac
udid=''; provision=0; build=1; run=1
while [ $# -gt 0 ]; do
  case "$1" in
    --provision) provision=1 ;;
    --build-only) run=0 ;;
    --run-only) build=0 ;;
    -*) usage >&2; die "unknown option: $1" ;;
    *) [ -z "$udid" ] || die 'only one UDID is accepted'; udid="$1" ;;
  esac
  shift
done
[ "$build$run" != 00 ] || die '--build-only and --run-only exclude each other'

[ "$(uname -s)" = Darwin ] || die 'this script needs macOS with Xcode'
[ -d "$OUT/AtlasCADCore.xcframework" ] || die 'run tools/apple/build-core.sh first'

args=(-project "$ROOT/apple/AtlasCAD.xcodeproj" -scheme AtlasCAD -configuration Debug
  -derivedDataPath "$OUT/DerivedData-$kind")
build_args=()
[ -z "${ATLASCAD_BUNDLE_ID:-}" ] || build_args+=("ATLASCAD_BUNDLE_ID=$ATLASCAD_BUNDLE_ID")

if [ "$kind" = simulator ]; then
  if [ -z "$udid" ]; then
    # Last available iPad on an iOS 17 or later runtime.
    udid="$(xcrun simctl list devices available | awk '
      /^-- / { ok = ($2 == "iOS" && $3 + 0 >= 17) }
      ok && /iPad/' | { grep -Eo '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' || true; } | tail -n 1)"
    [ -n "$udid" ] || die 'no iPad simulator on iOS 17 or later; add one in Xcode'
  fi
  args+=(-destination "platform=iOS Simulator,id=$udid")
else
  [ -n "$udid" ] || die 'device needs a UDID (xcrun xctrace list devices)'
  args+=(-destination "platform=iOS,id=$udid")
  if [ "$build" = 1 ]; then
    [ -n "${ATLASCAD_TEAM_ID:-}" ] || die 'set ATLASCAD_TEAM_ID to your Apple team ID'
    build_args+=("DEVELOPMENT_TEAM=$ATLASCAD_TEAM_ID")
    [ "$provision" = 0 ] || build_args+=(-allowProvisioningUpdates -allowProvisioningDeviceRegistration)
  fi
fi

if [ "$build" = 1 ]; then
  # The + form keeps an empty array valid under set -u in bash 3.2.
  xcodebuild build-for-testing "${args[@]}" ${build_args[@]+"${build_args[@]}"}
fi
[ "$run" = 1 ] || exit 0

mkdir -p "$OUT/results"
result="$(mktemp -d "$OUT/results/$kind-$(date +%Y%m%d-%H%M%S)-XXXXXX")/AtlasCAD.xcresult"
status=0
# xcodebuild strips the prefix. A Metal validation error then aborts the test.
TEST_RUNNER_MTL_DEBUG_LAYER=1 xcodebuild test-without-building "${args[@]}" -resultBundlePath "$result" || status=$?
[ -d "$result" ] || die "no result bundle was written (xcodebuild exit $status)"

summary="$(xcrun xcresulttool get test-results summary --path "$result")"
printf '%s\n' "$summary"
printf 'Result bundle: %s\n' "$result"
[ "$status" = 0 ] || die "tests failed (xcodebuild exit $status)"
# xcodebuild also succeeds when a bundle holds no tests. The summary counts per
# device and in total, so only the first match is read.
passed="$(printf '%s\n' "$summary" | sed -n 's/.*"passedTests"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | sed -n 1p)"
[ "${passed:-0}" -gt 0 ] || die 'no test passed; an empty run is not a pass'
