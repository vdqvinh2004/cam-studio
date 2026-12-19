#!/bin/sh
# Self-test for T024: scripts/release.sh and scripts/generate-sfx-catalog.py refuse unprovenanced,
# tampered, extra or third-party SFX catalog assets, using temporary fixtures only.
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/camstudio-release-sfx.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

fixture="$work/repo"
mkdir -p "$fixture/scripts/scene-trial" "$fixture/Sources/CamStudio/Resources" "$fixture/Sources/StudioMedia"
cp "$repo/scripts/release.sh" "$repo/scripts/check-release-scene.py" "$repo/scripts/generate-sfx-catalog.py" "$fixture/scripts/"
cp "$repo/Sources/CamStudio/SceneStyleRelease.swift" "$fixture/Sources/CamStudio/"
cp "$repo/Sources/StudioMedia/CharacterRigProvenance.md" "$fixture/Sources/StudioMedia/"
cp -R "$repo/scripts/scene-trial/prompts" "$fixture/scripts/scene-trial/"
printf '[]\n' > "$fixture/Sources/CamStudio/Resources/StyleReleases.json"
cp -R "$repo/Sources/CamStudio/Resources/SoundEffects" "$fixture/Sources/CamStudio/Resources/"
sfx="$fixture/Sources/CamStudio/Resources/SoundEffects"
backup="$work/sfx-backup"
cp -R "$sfx" "$backup"

exhausted() { # restore catalog from backup
    rm -rf "$sfx"
    cp -R "$backup" "$sfx"
}

refuses() { # expected-substring command...
    expected=$1; shift
    status=0
    "$@" > "$work/log" 2>&1 || status=$?
    if [ "$status" -ne 1 ] || ! grep -Fq "$expected" "$work/log"; then
        printf >&2 'Expected refusal containing (%s), got exit %s:\n' "$expected" "$status"
        tail -25 "$work/log" >&2
        exit 1
    fi
    printf 'PASS: %s\n' "$expected"
}

passes() { # label expected-substring command...
    label=$1; expected=$2; shift 2
    status=0
    "$@" > "$work/log" 2>&1 || status=$?
    if [ "$status" -ne 0 ] || ! grep -Fq "$expected" "$work/log"; then
        printf >&2 'Expected pass (%s), got exit %s:\n' "$label" "$status"
        tail -25 "$work/log" >&2
        exit 1
    fi
    printf 'PASS: %s\n' "$label"
}

passes "generator verifies clean catalog" "SFX_CATALOG: verified 4 CamStudio-owned clips" \
    python3 "$repo/scripts/generate-sfx-catalog.py" --verify "$repo/Sources/CamStudio/Resources/SoundEffects"

missing_pack="camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz (build it first)"
refuses "$missing_pack" \
    env MUSIC_PACK_OUT="$fixture/build/music-pack" sh "$fixture/scripts/release.sh" --verify-only

printf 'third-party sample\n' > "$sfx/claim.wav"
refuses "the shipped SFX catalog must be verified CamStudio-owned originals (source)" \
    env MUSIC_PACK_OUT="$fixture/build/music-pack" sh "$fixture/scripts/release.sh" --verify-only
exhausted

# Tamper manifest licence while keeping audio bytes: must be refused as third-party.
python3 - "$sfx/manifest.json" <<'PY'
import json, sys
path = sys.argv[1]
data = json.load(open(path))
data["entries"][0]["licence"] = "CC-BY 4.0 third-party sample"
data["entries"][0]["source"] = "https://example.invalid/sample.wav"
json.dump(data, open(path, "w"), indent=2)
PY
refuses "the shipped SFX catalog must be verified CamStudio-owned originals (source)" \
    env MUSIC_PACK_OUT="$fixture/build/music-pack" sh "$fixture/scripts/release.sh" --verify-only
exhausted

# Extra unprovenanced clip: refused (unrecorded asset or unexpected file).
printf 'unprovenanced extra\n' > "$sfx/extra.wav"
refuses "lacks recorded provenance" \
    env MUSIC_PACK_OUT="$fixture/build/music-pack" sh "$fixture/scripts/release.sh" --verify-only
refuses "SFX_CATALOG_FAIL:" python3 "$repo/scripts/generate-sfx-catalog.py" --verify "$sfx"
exhausted

# Missing provenance record: refused before staging.
rm "$sfx/PROVENANCE.md"
refuses "lacks recorded provenance" \
    env MUSIC_PACK_OUT="$fixture/build/music-pack" sh "$fixture/scripts/release.sh" --verify-only
refuses "SFX_CATALOG_FAIL:" python3 "$repo/scripts/generate-sfx-catalog.py" --verify "$sfx"
exhausted

# Generator drift must not silently rewrite/approve a different clip.
printf 'x' >> "$sfx/transition.wav"
refuses "SFX_CATALOG_FAIL:" python3 "$repo/scripts/generate-sfx-catalog.py" --verify "$sfx"
exhausted
