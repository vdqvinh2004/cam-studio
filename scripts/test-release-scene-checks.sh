#!/bin/sh
# Self-test for scripts/release.sh scene release checks (T085), using temporary fixtures only.
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
checker="$repo/scripts/check-release-scene.py"
work=$(mktemp -d "${TMPDIR:-/tmp}/camstudio-release-scene.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

new_fixture() { # name -> prints fixture root
    d="$work/$1"
    mkdir -p "$d/scripts/scene-trial/prompts" "$d/Sources/StudioMedia" "$d/Sources/CamStudio/Resources"
    cp "$repo"/scripts/scene-trial/prompts/*.txt "$d/scripts/scene-trial/prompts/"
    cp "$repo/Sources/StudioMedia/CharacterRigProvenance.md" "$d/Sources/StudioMedia/"
    cp "$repo/Sources/CamStudio/SceneStyleRelease.swift" "$d/Sources/CamStudio/"
    printf '// fixture rig\n' > "$d/Sources/StudioMedia/CharacterRig.swift"
    printf '%s\n' "$d"
}

write_release() { # fixture style route prompts first final digest released
    fixture=$1; style=$2; route=$3; prompts=$4; first=$5; final=$6; digest=$7; released=$8
    mkdir -p "$fixture/Sources/CamStudio/Resources"
    printf '[{"style":"%s","route":"%s","prompts":%s,"firstTryValid":%s,"afterFollowUpsValid":%s,"promptSetDigest":"%s","released":%s}]\n' \
        "$style" "$route" "$prompts" "$first" "$final" "$digest" "$released" \
        > "$fixture/Sources/CamStudio/Resources/StyleReleases.json"
}

refuses() { # expected-message command...
    expected=$1
    shift
    status=0
    "$@" > "$work/log" 2>&1 || status=$?
    if [ "$status" -ne 1 ] || ! grep -Fq "RELEASE_FAIL: $expected" "$work/log"; then
        printf >&2 'Expected refusal (%s), got exit %s:\n' "$expected" "$status"
        tail -25 "$work/log" >&2
        exit 1
    fi
    printf 'PASS: %s\n' "$expected"
}

passes() { # label expected-log-text command...
    label=$1
    expected=$2
    shift 2
    status=0
    "$@" > "$work/log" 2>&1 || status=$?
    if [ "$status" -ne 0 ] || ! grep -Fq "$expected" "$work/log"; then
        printf >&2 'Expected pass (%s), got exit %s:\n' "$label" "$status"
        tail -25 "$work/log" >&2
        exit 1
    fi
    printf 'PASS: %s\n' "$label"
}

# Default repository root passes the positive path.
passes "default repository root passes" "scene style 'pixel'" python3 "$checker" "$repo"

# No record yet: every style is reported held back, and the build is not failed.
d=$(new_fixture no-records)
passes "no records reports held-back styles" "scene style 'pixel' held back" python3 "$checker" "$d"
for style in pixel flat motion review; do
    grep -Fq "RELEASE: scene style '$style' held back" "$work/log" || {
        printf >&2 'Missing held-back report for %s\n' "$style"
        exit 1
    }
done

# A passing record for one style ships that style while the others stay held back.
d=$(new_fixture valid-style)
digest=$(shasum -a 256 < "$d/scripts/scene-trial/prompts/pixel.txt" | awk '{print $1}')
write_release "$d" pixel claude 20 16 19 "$digest" true
passes "valid passing record" "scene style 'pixel' has a passing StyleRelease record" python3 "$checker" "$d"
grep -Fq "RELEASE: scene style 'flat' held back" "$work/log"

# Gate and digest failures: a record claiming release must pass every exact requirement.
d=$(new_fixture first-try-15)
digest=$(shasum -a 256 < "$d/scripts/scene-trial/prompts/pixel.txt" | awk '{print $1}')
write_release "$d" pixel claude 20 15 19 "$digest" true
refuses "shipped scene style 'pixel' lacks a passing StyleRelease record" python3 "$checker" "$d"

d=$(new_fixture within-cap-18)
digest=$(shasum -a 256 < "$d/scripts/scene-trial/prompts/pixel.txt" | awk '{print $1}')
write_release "$d" pixel claude 20 16 18 "$digest" true
refuses "shipped scene style 'pixel' lacks a passing StyleRelease record" python3 "$checker" "$d"

d=$(new_fixture prompts-19)
digest=$(shasum -a 256 < "$d/scripts/scene-trial/prompts/pixel.txt" | awk '{print $1}')
write_release "$d" pixel claude 19 16 19 "$digest" true
refuses "shipped scene style 'pixel' lacks a passing StyleRelease record" python3 "$checker" "$d"

d=$(new_fixture digest-mismatch)
write_release "$d" pixel claude 20 16 19 "deadbeef" true
refuses "shipped scene style 'pixel' lacks a passing StyleRelease record" python3 "$checker" "$d"

d=$(new_fixture ineligible-route)
digest=$(shasum -a 256 < "$d/scripts/scene-trial/prompts/pixel.txt" | awk '{print $1}')
write_release "$d" pixel opencode 20 16 19 "$digest" true
refuses "shipped scene style 'pixel' lacks a passing StyleRelease record" python3 "$checker" "$d"

# A record matching a changed prompt file still fails if the app constant is stale.
d=$(new_fixture app-prompt-digest-mismatch)
printf '\nchanged prompt\n' >> "$d/scripts/scene-trial/prompts/pixel.txt"
digest=$(shasum -a 256 < "$d/scripts/scene-trial/prompts/pixel.txt" | awk '{print $1}')
write_release "$d" pixel claude 20 16 19 "$digest" true
refuses "scene style 'pixel' committed prompt digest in SceneStyleRelease.swift" python3 "$checker" "$d"

# Provenance failures for rig, arbitrary shipped resource directories, and the recorded pass case.
d=$(new_fixture scene-unrecorded)
mkdir -p "$d/Sources/CamStudio/Resources/Scene"
printf 'not really an image\n' > "$d/Sources/CamStudio/Resources/Scene/hero.png"
refuses "shipped asset 'Sources/CamStudio/Resources/Scene/hero.png' lacks recorded provenance" \
    python3 "$checker" "$d"

d=$(new_fixture non-scene-unrecorded)
mkdir -p "$d/Sources/CamStudio/Resources/Art"
printf 'not really an image\n' > "$d/Sources/CamStudio/Resources/Art/hero.png"
refuses "shipped asset 'Sources/CamStudio/Resources/Art/hero.png' lacks recorded provenance" \
    python3 "$checker" "$d"

d=$(new_fixture non-scene-recorded)
mkdir -p "$d/Sources/CamStudio/Resources/Art"
printf 'not really an image\n' > "$d/Sources/CamStudio/Resources/Art/hero.png"
cat > "$d/Sources/CamStudio/Resources/Art/PROVENANCE.md" <<'EOF'
# Art resource provenance

Original CamStudio work, no third-party source. Shipped with CamStudio under the repository license (LICENSE).
This record covers hero.png.
EOF
passes "recorded non-scene resource" "scene style 'pixel' held back" python3 "$checker" "$d"

d=$(new_fixture rig-unrecorded)
printf 'not really an image\n' > "$d/Sources/StudioMedia/CharacterSheet.png"
refuses "shipped asset 'Sources/StudioMedia/CharacterSheet.png' lacks recorded provenance" \
    python3 "$checker" "$d"

d=$(new_fixture rig-record-missing)
rm "$d/Sources/StudioMedia/CharacterRigProvenance.md"
refuses "shipped character rig lacks recorded provenance" python3 "$checker" "$d"

d=$(new_fixture scene-recorded)
mkdir -p "$d/Sources/CamStudio/Resources/Scene"
printf 'not really an image\n' > "$d/Sources/CamStudio/Resources/Scene/hero.png"
cat > "$d/Sources/CamStudio/Resources/Scene/PROVENANCE.md" <<'EOF'
# Scene asset provenance

Original CamStudio work, no third-party source. Shipped with CamStudio under the repository license (LICENSE).
This record covers hero.png.
EOF
passes "recorded scene asset" "scene style 'pixel' held back" python3 "$checker" "$d"

# Third-party art pack present.
d=$(new_fixture third-party-pack)
mkdir -p "$d/Sources/CamStudio/Resources/ArtPacks/kenney-platformer"
printf '{}\n' > "$d/Sources/CamStudio/Resources/ArtPacks/kenney-platformer/manifest.json"
refuses "third-party art pack is present:" python3 "$checker" "$d"

# release.sh applies the policy to its default repository root, with no environment seam.
d=$(new_fixture release-default-root)
mkdir -p "$d/Sources/CamStudio/Resources/Art"
printf 'not really an image\n' > "$d/Sources/CamStudio/Resources/Art/hero.png"
cp "$repo/scripts/release.sh" "$repo/scripts/check-release-scene.py" "$d/scripts/"
status=0
sh "$d/scripts/release.sh" --verify-only > "$work/log" 2>&1 || status=$?
if [ "$status" -ne 1 ] ||
    ! grep -Fq "RELEASE_FAIL: shipped asset 'Sources/CamStudio/Resources/Art/hero.png' lacks recorded provenance" "$work/log"; then
    printf >&2 'release.sh default root did not catch the unrecorded asset, got exit %s:\n' "$status"
    tail -25 "$work/log" >&2
    exit 1
fi
printf 'PASS: release.sh default root catches unrecorded asset\n'

# Pointing the removed override seam at an empty root must not bypass the checks.
mkdir -p "$work/empty-policy-root"
status=0
RELEASE_POLICY_ROOT="$work/empty-policy-root" sh "$d/scripts/release.sh" --verify-only > "$work/log" 2>&1 || status=$?
if [ "$status" -ne 1 ] ||
    ! grep -Fq "RELEASE_FAIL: shipped asset 'Sources/CamStudio/Resources/Art/hero.png' lacks recorded provenance" "$work/log"; then
    printf >&2 'RELEASE_POLICY_ROOT bypassed release checks, got exit %s:\n' "$status"
    tail -25 "$work/log" >&2
    exit 1
fi
printf 'PASS: RELEASE_POLICY_ROOT cannot bypass release checks\n'
