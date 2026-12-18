#!/bin/sh
# Build and run against this checkout's StudioCore and T025/T028 drawing code.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)"
repo=$PWD
swift build --target StudioMedia -c release
build_dir=$(swift build --show-bin-path -c release)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/camstudio-r03.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
printf 'module StudioLoudness { header "%s/Sources/StudioLoudness/include/StudioLoudness.h" export * }\n' "$repo" > "$scratch/module.modulemap"
# The research adapter is in the same file only to reuse the private T025 raster primitive paths.
for path in Sources/StudioMedia/SceneRenderer.swift prototypes/scene-dsl/tests/calibration/measure.swift; do
    awk '{print}' "$path" >> "$scratch/measure.swift"
    printf '\n' >> "$scratch/measure.swift"
done
build_driver() {
    for source in Sources/StudioMedia/*.swift; do
        [ "$source" = Sources/StudioMedia/SceneRenderer.swift ] || set -- "$@" "$source"
    done
    swiftc -O -swift-version 6 -parse-as-library -I "$scratch" "$scratch/measure.swift" "$@" -o "$scratch/measure"
}
if [ -f "$build_dir/StudioCore.o" ]; then
    # Xcode-backed SwiftPM flattens its modules and aggregate target objects.
    build_driver -I "$build_dir" "$build_dir/StudioCore.o" "$build_dir/StudioLoudness.o"
else
    build_driver -I "$build_dir/Modules" "$build_dir"/StudioCore.build/*.o "$build_dir"/StudioLoudness.build/*.o
fi
"$scratch/measure" "$repo" "$@"
