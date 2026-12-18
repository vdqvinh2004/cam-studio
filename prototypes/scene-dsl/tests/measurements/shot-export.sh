#!/bin/sh
# Build and run the T083 5 s shot-export measurement driver for one style in a fresh process.
# Usage: sh prototypes/scene-dsl/tests/measurements/shot-export.sh <pixel|flat|motion|review> [en|vi]
set -eu
style=${1:?expected style: pixel, flat, motion or review}
language=${2:-en}
cd "$(dirname "$0")/../../../.."
repo=$PWD
swift build --target StudioMedia -c release >/dev/null
build_dir=$(swift build --show-bin-path -c release)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/camstudio-t083-export.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
printf 'module StudioLoudness { header "%s/Sources/StudioLoudness/include/StudioLoudness.h" export * }\n' "$repo" > "$scratch/module.modulemap"
driver="prototypes/scene-dsl/tests/measurements/measure.swift"
if [ -f "$build_dir/StudioCore.o" ]; then
    swiftc -O -swift-version 6 -parse-as-library -I "$scratch" -I "$build_dir" "$driver" Sources/StudioMedia/*.swift "$build_dir/StudioCore.o" "$build_dir/StudioLoudness.o" -o "$scratch/measure"
else
    swiftc -O -swift-version 6 -parse-as-library -I "$scratch" -I "$build_dir/Modules" "$driver" Sources/StudioMedia/*.swift "$build_dir"/StudioCore.build/*.o "$build_dir"/StudioLoudness.build/*.o -o "$scratch/measure"
fi
printf '5 s shot export measurement on %s (%s, %s)\n' "$(sysctl -n hw.model)" "$(uname -sm)" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
printf 'Load averages: %s\n' "$(sysctl -n vm.loadavg)"
printf 'Commit: %s\n' "$(git rev-parse HEAD)"
"$scratch/measure" shot-export "$repo" "$style" "$language"
