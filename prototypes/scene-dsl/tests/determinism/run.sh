#!/bin/bash
# T005 determinism spike. Throwaway. Usage: tests/determinism/run.sh
# Writes PNGs to a scratch dir outside the repo; prints hashes and comparisons to stdout.
set -eu
cd "$(dirname "$0")/../.."
W=$(mktemp -d /tmp/scene-det.XXXXXX)
BIN="$W/bin"; mkdir -p "$BIN"
SRC="$W/main-var.swift"
# Same renderer; only the Core Image context choice is switched by env SOFT=1.
sed 's/let ci = CIContext()/let ci = CIContext(options: ProcessInfo.processInfo.environment["SOFT"] == "1" ? [.useSoftwareRenderer: true] : nil)/' \
  Sources/scene-render/main.swift > "$SRC"
grep -q 'useSoftwareRenderer' "$SRC" || { echo "patch failed"; exit 1; }
swiftc -O "$SRC" -o "$BIN/scene-render-var" 2>/dev/null
swiftc -O tests/determinism/compare.swift -o "$BIN/compare" 2>/dev/null
swiftc -O tests/determinism/fontcheck.swift -o "$BIN/fontcheck" 2>/dev/null
R="$BIN/scene-render-var"
SCENES="pixel cartoon_v2 product"

echo "== 1. repeat x10 per reference scene (GPU default and SOFT=1)"
for mode in gpu soft; do
  for s in $SCENES; do
    : > "$W/$mode-$s.hashes"
    for i in $(seq 1 10); do
      if [ "$mode" = soft ]; then SOFT=1 "$R" "scenes/$s.json" "$W/$mode-$s-$i.png" >/dev/null
      else "$R" "scenes/$s.json" "$W/$mode-$s-$i.png" >/dev/null; fi
      shasum -a 256 "$W/$mode-$s-$i.png" | cut -d' ' -f1 >> "$W/$mode-$s.hashes"
    done
    echo "$mode $s distinctSHA256=$(sort -u "$W/$mode-$s.hashes" | wc -l | tr -d ' ')/10 first=$(head -1 "$W/$mode-$s.hashes" | cut -c1-16)"
  done
done

echo "== 2. effect variants: GPU vs software, one render each, plus pixel compare"
for s in $SCENES; do
  for eff in '{"kind":"vignette","amount":0.45}' '{"kind":"bloom","amount":0.35}' '{"kind":"posterize","levels":4}'; do
    name=$(echo "$eff" | jq -r '.kind')
    jq --argjson e "$eff" '.effects=[$e]' "scenes/$s.json" > "$W/$s-$name.json"
    "$R" "$W/$s-$name.json" "$W/gpu-$s-$name.png" >/dev/null
    SOFT=1 "$R" "$W/$s-$name.json" "$W/soft-$s-$name.png" >/dev/null
    echo "$s $name gpuSHA=$(shasum -a 256 "$W/gpu-$s-$name.png" | cut -c1-16) softSHA=$(shasum -a 256 "$W/soft-$s-$name.png" | cut -c1-16) $("$BIN/compare" "$W/gpu-$s-$name.png" "$W/soft-$s-$name.png")"
  done
done

echo "== 3. vignette/bloom/posterize GPU repeat x10 (determinism on GPU path)"
for name in vignette bloom posterize; do
  : > "$W/rep-$name.hashes"
  for i in $(seq 1 10); do
    "$R" "$W/pixel-$name.json" "$W/rep-$name-$i.png" >/dev/null
    shasum -a 256 "$W/rep-$name-$i.png" | cut -d' ' -f1 >> "$W/rep-$name.hashes"
  done
  echo "pixel $name GPU distinctSHA256=$(sort -u "$W/rep-$name.hashes" | wc -l | tr -d ' ')/10"
done

echo "== 4. Vietnamese diacritic font check"
"$BIN/fontcheck"
echo "== scratch dir: $W"
