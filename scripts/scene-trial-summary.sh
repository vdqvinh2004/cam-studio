#!/bin/sh
# Aggregate one T073 trial evidence file into the shipped StyleRelease record (T074).
# Usage: sh scripts/scene-trial-summary.sh <evidence.json> [output.json]
# Without output.json, updates Sources/CamStudio/Resources/StyleReleases.json (preserving other records).
# The output record has exactly the seven keys scripts/check-release-scene.py reads.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    printf >&2 'Usage: %s <evidence.json> [output.json]\n' "$0"
    exit 2
fi

exec python3 - "$root" "$@" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

root = Path(sys.argv[1]).resolve()
evidence_path = Path(sys.argv[2])
out_arg = sys.argv[3] if len(sys.argv) == 4 else None
out_path = Path(out_arg) if out_arg else root / "Sources/CamStudio/Resources/StyleReleases.json"

def fail(message):
    print(f"SCENE_TRIAL_SUMMARY_FAIL: {message}", file=sys.stderr)
    raise SystemExit(1)

try:
    data = json.loads(evidence_path.read_text(encoding="utf-8"))
except (OSError, ValueError) as error:
    fail(f"cannot read evidence: {error}")
if not isinstance(data, dict):
    fail("evidence must be a JSON object")

style = data.get("style")
route = data.get("route")
if style not in {"pixel", "flat", "motion", "review"}:
    fail(f"unknown style in evidence: {style!r}")
if route not in {"claude", "codex"}:
    fail(f"ineligible route in evidence: {route!r}")

prompt_file = root / "scripts/scene-trial/prompts" / f"{style}.txt"
try:
    prompt_bytes = prompt_file.read_bytes()
    digest = hashlib.sha256(prompt_bytes).hexdigest()
    prompt_lines = [line.strip() for line in prompt_bytes.decode("utf-8").splitlines() if line.strip()]
except (OSError, UnicodeError) as error:
    fail(f"cannot read committed prompt set: {error}")

evidence_digest = data.get("promptSetDigest")
if not isinstance(evidence_digest, str) or evidence_digest != digest:
    fail(f"evidence promptSetDigest {evidence_digest!r} does not match committed {style} prompt set {digest}")

records = data.get("perPrompt")
if not isinstance(records, list):
    for key in ("results", "promptResults"):
        if isinstance(data.get(key), list):
            records = data[key]
            break
if not isinstance(records, list):
    fail("evidence has no perPrompt results list")
prompts = len(records)
declared = data.get("prompts")
if declared is not None and declared != prompts:
    fail(f"evidence prompts mismatch: declared {declared!r}, found {prompts}")
if prompts != len(prompt_lines):
    fail(f"evidence has {prompts} prompt records; missing indices from committed {len(prompt_lines)}-prompt set")

seen = set()
first_try = 0
within_cap = 0
all_attempted = True
for position, item in enumerate(records):
    if not isinstance(item, dict):
        fail(f"perPrompt[{position}] is not an object")
    index = item.get("index")
    if isinstance(index, bool) or not isinstance(index, int) or not 1 <= index <= len(prompt_lines):
        fail(f"perPrompt[{position}] has out-of-range prompt index: {index!r}")
    if index in seen:
        fail(f"duplicate prompt index in evidence: {index}")
    seen.add(index)
    if item.get("attempted") is not True:
        all_attempted = False
        continue
    if item.get("firstTryValid") is True:
        first_try += 1
    if item.get("withinCapValid") is True:
        within_cap += 1
if seen != set(range(1, len(prompt_lines) + 1)):
    fail(f"missing prompt indices in evidence: {sorted(set(range(1, len(prompt_lines) + 1)) - seen)}")

released = (
    all_attempted
    and prompts == 20
    and 16 <= first_try <= 20
    and 19 <= within_cap <= 20
    and first_try <= within_cap
    and route in {"claude", "codex"}
)
record = {
    "style": style,
    "route": route,
    "prompts": prompts,
    "firstTryValid": first_try,
    "afterFollowUpsValid": within_cap,
    "promptSetDigest": digest,
    "released": released,
}

if out_arg is None:
    # Merge into the shipped report so other styles/routes keep their records.
    existing = []
    if out_path.exists():
        try:
            loaded = json.loads(out_path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as error:
            fail(f"cannot read existing release records: {error}")
        existing = loaded if isinstance(loaded, list) else [loaded]
        existing = [item for item in existing if isinstance(item, dict)]
    existing = [item for item in existing if not (
        item.get("style") == style and item.get("route") == route)]
    existing.append(record)
    existing.sort(key=lambda item: (str(item.get("style", "")), str(item.get("route", ""))))
    payload = existing
else:
    payload = record

out_path.parent.mkdir(parents=True, exist_ok=True)
out_path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
print(
    f"style={style} route={route} prompts={prompts} "
    f"firstTryValid={first_try} afterFollowUpsValid={within_cap} released={str(released).lower()}"
)
PY
