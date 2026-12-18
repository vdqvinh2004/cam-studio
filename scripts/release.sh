#!/bin/sh
# Stage and verify a release candidate; publish only with --publish TAG.
# Outputs in build/release: the app ZIP, the pinned voice helper and the pinned subset music pack,
# each with a .sha256 file. The helper and packs are separate assets for the app's consented
# download; they never go into the app ZIP or git (build/ is ignored).
#
# Usage:
#   sh scripts/release.sh [--verify-only | --publish TAG] [--app CAMSTUDIO_APP]
#   VOICE_RUNTIME_OUT / MUSIC_PACK_OUT point at already built helper and pack archives.
# --publish uploads to an existing GitHub release TAG with gh; the default and --verify-only never publish.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"

usage() { printf >&2 'Usage: %s [--verify-only | --publish TAG] [--app CAMSTUDIO_APP]\n' "$0"; }
fail() { printf >&2 'RELEASE_FAIL: %s\n' "$*"; exit 1; }
note() { printf 'RELEASE: %s\n' "$*"; }

tag=""
app=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --verify-only) tag="" ;;
        --publish) [ "$#" -ge 2 ] || { usage; exit 2; }; tag=$2; shift ;;
        --app) [ "$#" -ge 2 ] || { usage; exit 2; }; app=$2; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage; exit 2 ;;
    esac
    shift
done

kit="$root/.build/checkouts/cam-kit"
out="$root/build/release"
voice_out=${VOICE_RUNTIME_OUT:-$root/build/voice-runtime}
music_out=${MUSIC_PACK_OUT:-$root/build/music-pack}
case "$voice_out" in /*) ;; *) voice_out=$root/$voice_out ;; esac
case "$music_out" in /*) ;; *) music_out=$root/$music_out ;; esac
subset_programs=0,32,48,73

voice_name=camstudio-voice-runtime-arm64.tar.gz
# The voice helper is signed with codesign, which embeds the current signing time (and changes
# the CMS signature bytes), so its signed archive bytes vary clean to clean. Pin the composite
# inputs hash and the unsigned payload hash (Mach-O signatures stripped) instead; both are
# deterministic across clean builds. The music packs contain no signed binaries, so their
# deterministic archive sizes and SHA-256 values are pinned exactly.
voice_payload_sha=6d999616908c94c8f6543984ca129b7eebffb78171f51da790342dd92000637e
voice_inputs_sha=71b7c0d1a2c08217157b87220d09a1f4544172e1e973d5e714fa8d2ad949afd3
subset_name=camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz
subset_bytes=14237704
subset_sha=71ff7d7bdbc1678b5f8069bb1ca89262a064ff0b1b7a166c4ea4f11acd5057d2
full_name=camstudio-fluidr3-gm-pack.tar.gz
full_bytes=131822967
full_sha=2d33ad556b82581530868cc3ecedc8ac3bbcc09d79ce935f99122982c7cf6c7e

check_pin() { # dir name bytes sha256: exact archive pin and a matching .sha256 sidecar
    f="$1/$2"
    [ -f "$f" ] && [ ! -L "$f" ] || fail "missing $f (build it first)"
    [ "$(wc -c < "$f" | tr -d '[:space:]')" = "$3" ] || fail "$2 size does not match its pin"
    [ "$(shasum -a 256 < "$f" | awk '{print $1}')" = "$4" ] || fail "$2 SHA-256 does not match its pin"
    [ "$(awk '{print $1}' "$f.sha256")" = "$4" ] || fail "$2.sha256 does not match its pin"
}

camkit_checks() { # label app
    note "CamKit checks ($1)"
    sh "$kit/scripts/check-source.sh" Sources || fail "CamKit source check failed ($1)"
    sh "$kit/scripts/check-app.sh" "$2" || fail "CamKit app check failed ($1)"
}

# Helper and pack: the Media scripts verify structure and signing; the pins above verify identity.
VOICE_RUNTIME_OUT="$voice_out" sh scripts/build-voice-runtime.sh --verify-only >/dev/null || fail "voice helper verification failed"
voice_inputs=$(sh scripts/build-voice-runtime.sh --inputs-digest) || fail "voice helper inputs digest failed"
[ "$voice_inputs" = "$voice_inputs_sha" ] || fail "voice helper inputs do not match their pin"
voice_payload=$(sh scripts/build-voice-runtime.sh --payload-digest "$voice_out/$voice_name") || fail "voice helper payload digest failed"
[ "$voice_payload" = "$voice_payload_sha" ] || fail "voice helper unsigned payload does not match its pin"
MUSIC_PACK_OUT="$music_out" sh scripts/fetch-music-pack.sh --verify-only --subset "$subset_programs" || fail "subset music pack verification failed"
MUSIC_PACK_OUT="$music_out" sh scripts/fetch-music-pack.sh --verify-only || fail "full music pack verification failed"
check_pin "$music_out" "$subset_name" "$subset_bytes" "$subset_sha"
check_pin "$music_out" "$full_name" "$full_bytes" "$full_sha"

# App: build unless given, check before archiving, archive, then check the extracted archive.
if [ -z "$app" ]; then
    CONFIGURATION=release sh scripts/build-app.sh
    app="$root/.build/app/CamStudio.app"
fi
[ -d "$app" ] || fail "missing app bundle $app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
zip_name="CamStudio-$version-macos-arm64.zip"
camkit_checks "before archive" "$app"

rm -rf "$out"
mkdir -p "$out"
/usr/bin/ditto -c -k --keepParent "$app" "$out/$zip_name"
(cd "$out" && shasum -a 256 "$zip_name" > "$zip_name.sha256")
check=$(mktemp -d "$out/.check.XXXXXX")
trap 'rm -rf "$check"' EXIT
/usr/bin/ditto -x -k "$out/$zip_name" "$check"
extracted="$check/CamStudio.app"
camkit_checks "after archive" "$extracted"
codesign --verify --deep --strict "$extracted" || fail "extracted app signature is invalid"
if find "$extracted" \( -iname '*.sf2' -o -iname '*voice-runtime*' -o -iname 'camstudio-fluidr3*' \) | grep -q .; then
    fail "the app ZIP must not contain the voice helper or music pack"
fi

# Separate assets with their own .sha256 files, named after the archive.
for pair in "$voice_out:$voice_name" "$music_out:$subset_name"; do
    cp "${pair%%:*}/${pair#*:}" "${pair%%:*}/${pair#*:}.sha256" "$out/"
    (cd "$out" && shasum -a 256 -c "${pair#*:}.sha256" >/dev/null) || fail "${pair#*:} does not match its .sha256 file"
done

note "staged in $out:"
(cd "$out" && ls -l "$zip_name" "$zip_name.sha256" "$voice_name" "$voice_name.sha256" "$subset_name" "$subset_name.sha256")

if [ -z "$tag" ]; then
    note "verified; nothing published"
    exit 0
fi
command -v gh >/dev/null 2>&1 || fail "gh is required to publish"
(cd "$out" && gh release upload "$tag" "$zip_name" "$zip_name.sha256" "$voice_name" "$voice_name.sha256" \
    "$subset_name" "$subset_name.sha256")
note "published to $tag"
