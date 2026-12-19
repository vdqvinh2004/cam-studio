#!/bin/sh
# Run one style trial through the app's real scene provider path (T073).
# Usage: sh scripts/scene-trial.sh <pixel|flat|motion|review> <claude|codex|pi> [--batch N] [--rerun]
# Shows the total call count first and requires explicit "yes" approval before any provider call.
# --batch N covers prompts (N-1)*5+1 to N*5 and runs only unattempted prompts there by default;
# --rerun re-runs the whole range, replacing already attempted prompts.
# Test seam: set CAMSTUDIO_SCENE_TRIAL_FAKE_CHILD=/path/to/fake-cli to run the same path with a fake child.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"

usage() {
    printf >&2 'Usage: %s <pixel|flat|motion|review> <claude|codex|pi> [--batch N] [--rerun]\n' "$0"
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
case "$route" in claude|codex|pi) ;; *) usage; exit 2 ;; esac
if [ "$rerun" -eq 1 ] && [ -z "$batch" ]; then usage; exit 2; fi

prompts_file="$root/scripts/scene-trial/prompts/$style.txt"
[ -f "$prompts_file" ] || { printf >&2 'Missing prompt set: %s\n' "$prompts_file"; exit 1; }
count=$(awk 'NF { n++ } END { print n + 0 }' "$prompts_file")
[ "$count" -gt 0 ] || { printf >&2 'Prompt set is empty: %s\n' "$prompts_file"; exit 1; }

output=${CAMSTUDIO_SCENE_TRIAL_OUTPUT:-"$root/specs/002-scene-dsl/evidence/$style-$route.json"}
start=''
end=''
batch_count=''
run_count=$count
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
    run_count=$batch_count
    range="$start-$end"
    if [ "$rerun" -eq 0 ] && [ -f "$output" ]; then
        run_count=$(python3 - "$output" "$start" "$end" "$style" "$route" "$prompts_file" <<'PY'
import hashlib
import json
import sys

path, start, end, style, route, prompts_path = sys.argv[1:7]
start, end = int(start), int(end)

def reject(message):
    print(f"existing evidence {path}: {message}", file=sys.stderr)
    raise SystemExit(1)

def is_int(value):
    return isinstance(value, int) and not isinstance(value, bool)

try:
    prompt_bytes = open(prompts_path, "rb").read()
    prompt_text = prompt_bytes.decode("utf-8")
except (OSError, UnicodeError) as error:
    reject(f"cannot read committed prompt set: {error}")
prompt_lines = [line.strip() for line in prompt_text.splitlines() if line.strip()]
digest = hashlib.sha256(prompt_bytes).hexdigest()

try:
    data = json.load(open(path, encoding="utf-8"))
except (OSError, ValueError) as error:
    reject(f"cannot parse JSON: {error}")
if not isinstance(data, dict):
    reject("not a JSON object")
if data.get("style") != style:
    reject(f"style does not match requested {style}")
if data.get("route") != route:
    reject(f"route does not match requested {route}")
if data.get("promptSetDigest") != digest:
    reject("promptSetDigest does not match the committed prompt set")
if not is_int(data.get("prompts")) or data["prompts"] != len(prompt_lines):
    reject(f"prompts does not match the {len(prompt_lines)}-prompt committed set")
for key in ("firstTryValid", "withinCapValid", "totalCalls"):
    if not is_int(data.get(key)):
        reject(f"{key} must be an integer")
if data.get("stopped") is not None and not isinstance(data.get("stopped"), str):
    reject("stopped must be a string or null")
records = data.get("perPrompt")
if not isinstance(records, list) or len(records) != len(prompt_lines):
    reject("perPrompt must contain one record per committed prompt")
seen = set()
for position, item in enumerate(records):
    if not isinstance(item, dict):
        reject(f"perPrompt[{position}] is not an object")
    index = item.get("index")
    if not is_int(index) or index < 1 or index > len(prompt_lines):
        reject(f"perPrompt[{position}] has an out-of-range index: {index!r}")
    if index in seen:
        reject(f"duplicate prompt index: {index}")
    seen.add(index)
    if item.get("prompt") != prompt_lines[index - 1]:
        reject(f"perPrompt[{position}] prompt does not match committed prompt {index}")
    for key in ("attempted", "firstTryValid", "withinCapValid"):
        if not isinstance(item.get(key), bool):
            reject(f"perPrompt[{position}].{key} must be a boolean")
    if not is_int(item.get("callsUsed")):
        reject(f"perPrompt[{position}].callsUsed must be an integer")
    durations = item.get("durationsMs")
    if not isinstance(durations, list) or any(not is_int(value) for value in durations):
        reject(f"perPrompt[{position}].durationsMs must be a list of integers")
    reasons = item.get("refusalReasons")
    if not isinstance(reasons, list) or any(not isinstance(value, str) for value in reasons):
        reject(f"perPrompt[{position}].refusalReasons must be a list of strings")
    if item.get("stopped") is not None and not isinstance(item.get("stopped"), str):
        reject(f"perPrompt[{position}].stopped must be a string or null")
    attempts = item.get("attempts")
    if not isinstance(attempts, list):
        reject(f"perPrompt[{position}].attempts must be a list")
    for attempt_position, attempt in enumerate(attempts):
        if not isinstance(attempt, dict):
            reject(f"perPrompt[{position}].attempts[{attempt_position}] is not an object")
        if not isinstance(attempt.get("purpose"), str):
            reject(f"perPrompt[{position}].attempts[{attempt_position}].purpose must be a string")
        if not is_int(attempt.get("durationMs")):
            reject(f"perPrompt[{position}].attempts[{attempt_position}].durationMs must be an integer")
        if not isinstance(attempt.get("valid"), bool):
            reject(f"perPrompt[{position}].attempts[{attempt_position}].valid must be a boolean")
        attempt_reasons = attempt.get("refusalReasons")
        if not isinstance(attempt_reasons, list) or any(not isinstance(value, str) for value in attempt_reasons):
            reject(f"perPrompt[{position}].attempts[{attempt_position}].refusalReasons must be a list of strings")
if seen != set(range(1, len(prompt_lines) + 1)):
    reject("perPrompt has missing prompt indices")
attempted = {item["index"] for item in records if item["attempted"]}
print(sum(1 for index in range(start, end + 1) if index not in attempted))
PY
) || { printf >&2 'Cannot read existing evidence: %s\n' "$output"; exit 1; }
    fi
fi
total=$(( run_count * 3 ))

printf 'Scene trial: style=%s route=%s\n' "$style" "$route"
if [ "$route" = pi ]; then
    printf 'Model: opencode-go/deepseek-v4.1-flash (OpenCode Go)\n'
fi
printf 'Prompts: %s (committed set: scripts/scene-trial/prompts/%s.txt)\n' "$count" "$style"
if [ -n "$batch" ]; then
    printf 'Batch %s: prompts %s-%s\n' "$batch" "$start" "$end"
    printf 'Batch prompt count: %s\n' "$run_count"
fi
printf 'Call cap: 3 calls per prompt (one draft plus up to two repair/revise follow-ups)\n'
printf 'Total call count: up to %s calls (%s prompts x up to 3 calls each)\n' "$total" "$run_count"
printf 'Evidence output: %s\n' "$output"
if [ "$run_count" -eq 0 ]; then
    printf 'Nothing to run; no provider calls were made.\n'
    exit 0
fi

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
