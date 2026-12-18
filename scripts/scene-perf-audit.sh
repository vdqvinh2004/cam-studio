#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mode=${1:?usage: scene-perf-audit.sh timings|hashes|effects output-dir [swift test flags]}
case "$mode" in timings|hashes|effects) ;; *) exit 2 ;; esac
shift
mkdir -p "${1:?missing output directory}"
CAMSTUDIO_SCENE_PERF=$(cd "$1" && pwd)
export CAMSTUDIO_SCENE_PERF
shift
exec swift test -c release --filter "ScenePerfAuditTests/$mode" "$@"
