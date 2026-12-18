#!/bin/bash
# usage: run_claude.sh <name>   (prompt = spec + brief on stdin; no tools, no session saved, empty scratch cwd)
set -e
D="$(cd "$(dirname "$0")" && pwd)"; N="$1"
cd /tmp/r4-scratch
cat "$D/prompts/spec.md" "$D/prompts/$N.txt" | claude -p --output-format json --tools "" --no-session-persistence \
  --disable-slash-commands --strict-mcp-config --setting-sources "" > "$D/raw/$N.json"
python3 -I - "$D" "$N" <<'PY'
import json,sys,re
d,n=sys.argv[1:3]
r=json.load(open(f"{d}/raw/{n}.json"))
t=r["result"].strip()
t=re.sub(r"^```(?:json)?\s*|\s*```$","",t)
open(f"{d}/scenes/{n}.json","w").write(t)
print(n,"cost",r.get("total_cost_usd"),"ms",r.get("duration_ms"),"len",len(t))
PY
