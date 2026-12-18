#!/bin/sh
# Build and run the T083 frame-draw measurement driver against this checkout's shipping source.
# Usage: sh prototypes/scene-dsl/tests/measurements/frame-draw.sh [repo]
set -eu
cd "$(dirname "$0")/../../../.."
repo=${1:-$PWD}
swift build --target StudioMedia -c release >/dev/null
build_dir=$(swift build --show-bin-path -c release)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/camstudio-t083-frames.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
printf 'module StudioLoudness { header "%s/Sources/StudioLoudness/include/StudioLoudness.h" export * }\n' "$repo" > "$scratch/module.modulemap"
driver="prototypes/scene-dsl/tests/measurements/measure.swift"
if [ -f "$build_dir/StudioCore.o" ]; then
    swiftc -O -swift-version 6 -parse-as-library -I "$scratch" -I "$build_dir" "$driver" Sources/StudioMedia/*.swift "$build_dir/StudioCore.o" "$build_dir/StudioLoudness.o" -o "$scratch/measure"
else
    swiftc -O -swift-version 6 -parse-as-library -I "$scratch" -I "$build_dir/Modules" "$driver" Sources/StudioMedia/*.swift "$build_dir"/StudioCore.build/*.o "$build_dir"/StudioLoudness.build/*.o -o "$scratch/measure"
fi
printf 'Frame draw measurement on %s (%s, %s)\n' "$(sysctl -n hw.model)" "$(uname -sm)" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
printf 'Load averages: %s\n' "$(sysctl -n vm.loadavg)"
printf 'Commit: %s\n' "$(git rev-parse HEAD)"
"$scratch/measure" frame-draw "$repo"
