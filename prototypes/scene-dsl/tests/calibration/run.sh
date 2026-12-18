#!/bin/sh
# Build and run against this checkout's StudioCore and T025/T028 drawing code.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)"
repo=$PWD
swift build --target StudioCore -c release
build_dir=$(swift build --show-bin-path -c release)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/camstudio-r03.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
# The research adapter is in the same file only to reuse the private T025 raster primitive paths.
for path in Sources/StudioMedia/SceneRenderer.swift Sources/StudioMedia/SceneMotion.swift \
    prototypes/scene-dsl/tests/calibration/measure.swift; do
    awk '{print}' "$path" >> "$scratch/measure.swift"
    printf '\n' >> "$scratch/measure.swift"
done
if [ -f "$build_dir/StudioCore.o" ]; then
    # Xcode-backed SwiftPM flattens its module and aggregate target object.
    swiftc -O -parse-as-library -I "$build_dir" "$scratch/measure.swift" "$build_dir/StudioCore.o" -o "$scratch/measure"
else
    swiftc -O -parse-as-library -I "$build_dir/Modules" "$scratch/measure.swift" \
        "$build_dir"/StudioCore.build/*.o -o "$scratch/measure"
fi
"$scratch/measure" "$repo" "$@"
