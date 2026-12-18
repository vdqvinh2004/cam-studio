#!/bin/sh
# Run one style trial through the app's real scene provider path (T073).
# Usage: sh scripts/scene-trial.sh <pixel|flat|motion|review> <claude|codex> [--batch N] [--rerun]
# Shows the total call count first and requires explicit "yes" approval before any provider call.
# --batch N covers prompts (N-1)*5+1 to N*5; --rerun replaces an already attempted batch.
# Test seam: set CAMSTUDIO_SCENE_TRIAL_FAKE_CHILD=/path/to/fake-cli to run the same path with a fake child.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"

usage() {
    printf >&2 'Usage: %s <pixel|flat|motion|review> <claude|codex> [--batch N] [--rerun]\n' "$0"
}

if [ "$#" -lt 2 ]; then usage; exit 2; fi
style=$1
route=$2
shift 2
batch=''
rerun=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --batch)
            [ "$#" -ge 2 ] || { usage; exit 2; }
            batch=$2
            shift 2
            ;;
        --rerun)
            rerun=1
            shift
            ;;
        *)
            usage
            exit 2
            ;;
    esac
done
case "$style" in pixel|flat|motion|review) ;; *) usage; exit 2 ;; esac
case "$route" in claude|codex) ;; *) usage; exit 2 ;; esac
if [ "$rerun" -eq 1 ] && [ -z "$batch" ]; then usage; exit 2; fi

prompts_file="$root/scripts/scene-trial/prompts/$style.txt"
[ -f "$prompts_file" ] || { printf >&2 'Missing prompt set: %s\n' "$prompts_file"; exit 1; }
count=$(awk 'NF { n++ } END { print n + 0 }' "$prompts_file")
[ "$count" -gt 0 ] || { printf >&2 'Prompt set is empty: %s\n' "$prompts_file"; exit 1; }

start=''
end=''
batch_count=''
range=''
if [ -n "$batch" ]; then
    case "$batch" in ''|*[!0-9]*) usage; exit 2 ;; esac
    batch=$(printf '%s' "$batch" | sed 's/^0*//')
    [ -n "$batch" ] || batch=0
    [ "$batch" -ge 1 ] || { usage; exit 2; }
    start=$(( (batch - 1) * 5 + 1 ))
    end=$(( batch * 5 ))
    if [ "$start" -gt "$count" ] || [ "$end" -gt "$count" ]; then
        printf >&2 'Batch %s covers prompts %s-%s, outside the %s-prompt set.\n' "$batch" "$start" "$end" "$count"
        exit 2
    fi
    batch_count=$(( end - start + 1 ))
    total=$(( batch_count * 3 ))
    range="$start-$end"
else
    total=$(( count * 3 ))
fi
output=${CAMSTUDIO_SCENE_TRIAL_OUTPUT:-"$root/specs/002-scene-dsl/evidence/$style-$route.json"}

printf 'Scene trial: style=%s route=%s\n' "$style" "$route"
printf 'Prompts: %s (committed set: scripts/scene-trial/prompts/%s.txt)\n' "$count" "$style"
if [ -n "$batch" ]; then
    printf 'Batch %s: prompts %s-%s\n' "$batch" "$start" "$end"
    printf 'Batch prompt count: %s\n' "$batch_count"
fi
printf 'Call cap: 3 calls per prompt (one draft plus up to two repair/revise follow-ups)\n'
printf 'Total call count: up to %s calls (%s prompts x up to 3 calls each)\n' "$total" "${batch_count:-$count}"
printf 'Evidence output: %s\n' "$output"

printf 'Approve this total call count? Type yes to run, anything else declines: '
answer=''
IFS= read -r answer || answer=''
answer=$(printf '%s' "$answer" | tr -d '[:space:]' | tr 'A-Z' 'a-z')
if [ "$answer" != "yes" ]; then
    printf 'Not approved. No provider calls were made.\n'
    exit 1
fi

export CAMSTUDIO_SCENE_TRIAL_HARNESS=1
export CAMSTUDIO_SCENE_TRIAL_STYLE="$style"
export CAMSTUDIO_SCENE_TRIAL_ROUTE="$route"
export CAMSTUDIO_SCENE_TRIAL_PROMPTS="$prompts_file"
export CAMSTUDIO_SCENE_TRIAL_OUTPUT="$output"
if [ -n "$batch" ]; then
    export CAMSTUDIO_SCENE_TRIAL_RANGE="$range"
fi
if [ "$rerun" -eq 1 ]; then
    export CAMSTUDIO_SCENE_TRIAL_RERUN=1
fi

if ! swift test --filter SceneTrialHarnessTests; then
    printf >&2 'Scene trial harness failed.\n'
    exit 1
fi
[ -f "$output" ] || { printf >&2 'Scene trial harness did not write evidence: %s\n' "$output"; exit 1; }
printf 'Recorded trial evidence: %s\n' "$output"
