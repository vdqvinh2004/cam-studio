#!/bin/sh
# Measure a fresh build/stage and the same offline fixture twice without replacing the staged app.
set -eu
cd "$(dirname "$0")/.."
if [ "$(uname -sm)" != 'Darwin arm64' ]; then
    echo 'Measure with a native Apple Silicon macOS toolchain.' >&2
    exit 1
fi
for dependency in .build/checkouts/cam-kit .build/repositories .build/workspace-state.json; do
    if [ ! -e "$dependency" ]; then
        echo 'Resolve the pinned CamKit dependency first: swift package resolve' >&2
        exit 1
    fi
done

work=$(mktemp -d "${TMPDIR:-/tmp}/camstudio-fixture.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/scripts" "$work/.build"
cp Package.swift Package.resolved "$work"
cp scripts/build-app.sh "$work/scripts"
/usr/bin/ditto Sources "$work/Sources"
/usr/bin/ditto Tests "$work/Tests"
# Reuse the resolved dependency only, not any existing products or checkout-local build cache.
/usr/bin/ditto .build/checkouts "$work/.build/checkouts"
/usr/bin/ditto .build/repositories "$work/.build/repositories"
cp .build/workspace-state.json "$work/.build"

printf 'Source revision: %s\n' "$(git rev-parse HEAD)"
sw_vers
sysctl hw.model hw.memsize machdep.cpu.brand_string
swift --version
printf 'macOS SDK: %s\n' "$(xcrun --sdk macosx --show-sdk-version)"
printf 'CamKit checkout: %s\n' "$(git -C .build/checkouts/cam-kit rev-parse HEAD)"
shasum -a 256 Package.resolved

cd "$work"
printf 'Allocated KiB of resolved dependency inputs:\n'
du -sk .build/checkouts .build/repositories
for phase in cold warm; do
    printf '\nBundle stage (%s, debug):\n' "$phase"
    CONFIGURATION=debug /usr/bin/time -p sh scripts/build-app.sh
    printf 'Allocated KiB (bundle, local build tree):\n'
    du -sk .build/app/CamStudio.app .build
done

printf '\nBuild test harness (not included in fixture timing):\n'
swift build --disable-automatic-resolution -c debug --build-tests
printf 'Allocated KiB with test harness:\n'
du -sk .build
printf '\nOffline fixture (separate test process):\n'
CAMSTUDIO_MEASURE_FIXTURE=1 swift test --skip-build --disable-automatic-resolution -c debug --filter FixtureMeasurementTests
