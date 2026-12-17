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
voice_bytes=75377130
voice_sha=24787a05221e3c7333605fcb7a8143adbde1e6c462c0c43e99d46f296fc179b6
subset_name=camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz
subset_bytes=14237906
subset_sha=451b7335ff4fbd82188082f3d4fede23ab3f0846995f6ee1ee906e2d3f290867
full_name=camstudio-fluidr3-gm-pack.tar.gz
full_bytes=131823867
full_sha=c702eeb3b4b6dcb2fbb85e943b359524a685b05b3586f1c1c0bf0b94abd660dd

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
MUSIC_PACK_OUT="$music_out" sh scripts/fetch-music-pack.sh --verify-only --subset "$subset_programs" || fail "subset music pack verification failed"
MUSIC_PACK_OUT="$music_out" sh scripts/fetch-music-pack.sh --verify-only || fail "full music pack verification failed"
check_pin "$voice_out" "$voice_name" "$voice_bytes" "$voice_sha"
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
