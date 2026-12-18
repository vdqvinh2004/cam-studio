#!/bin/sh
# Measure render ms/frame per reference style and peak RSS for a 5 s scene shot (release build).
# Covers specs/002-scene-dsl/evidence/perf-audit.md items 1, 6, 7. Takes about a minute.
set -eu
cd "$(dirname "$0")/.."
CAMSTUDIO_PERF_AUDIT=1 swift test --disable-automatic-resolution -c release -Xswiftc -enable-testing \
    --filter PerfAuditTests/measureRenderAndShot "$@"
