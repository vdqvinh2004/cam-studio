#!/bin/sh
# Stage and verify a release candidate; publish only with --publish TAG.
# Outputs in build/release: the app ZIP (in-app updates), the same app as a drag-to-install DMG (the first download,
# built by CamKit's make-dmg.sh, needs uv), the pinned voice helper and the pinned subset music pack,
# each with a .sha256 file. The helper and packs are separate assets for the app's consented
# download; they never go into the app ZIP or git (build/ is ignored).
#
# Usage:
#   sh scripts/release.sh [--verify-only | --publish TAG] [--app CAMSTUDIO_APP]
#   VOICE_RUNTIME_OUT / MUSIC_PACK_OUT point at already built helper and pack archives.
# --publish uploads to an existing GitHub release v<version> with gh; --verify-only never publishes.
# --app uses an already signed bundle with the bundled MIT notice; it is never modified.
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
        --publish) [ "$#" -ge 2 ] && [ -n "$2" ] || { usage; exit 2; }; tag=$2; shift ;;
        --app) [ "$#" -ge 2 ] || { usage; exit 2; }; app=$2; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage; exit 2 ;;
    esac
    shift
done

# Scene release policy (T085) runs before staging any archive against the repository root only.
python3 "$root/scripts/check-release-scene.py" "$root" || exit 1

verify_style_catalog() {
    catalog="$1/Contents/Resources/CamStudio_CamStudio.bundle/Contents/Resources/StyleReleases.json"
    [ -f "$catalog" ] && [ ! -L "$catalog" ] &&
        cmp -s "$root/Sources/CamStudio/Resources/StyleReleases.json" "$catalog" ||
        fail "app bundle must contain the checked StyleReleases.json"
}
verify_sfx_catalog() { # label directory
    [ -d "$2" ] && [ ! -L "$2" ] || fail "missing or symlinked SoundEffects catalog ($1)"
    python3 "$root/scripts/generate-sfx-catalog.py" --verify "$2" ||
        fail "the shipped SFX catalog must be verified CamStudio-owned originals ($1)"
}
verify_sfx_catalog "source" "$root/Sources/CamStudio/Resources/SoundEffects"
if [ -n "$app" ]; then
    verify_style_catalog "$app"
    verify_sfx_catalog "app" "$app/Contents/Resources/CamStudio_CamStudio.bundle/Contents/Resources/SoundEffects"
fi

kit="$root/.build/checkouts/cam-kit"
out="$root/build/release"
voice_out=${VOICE_RUNTIME_OUT:-$root/build/voice-runtime}
music_out=${MUSIC_PACK_OUT:-$root/build/music-pack}
case "$voice_out" in /*) ;; *) voice_out=$root/$voice_out ;; esac
case "$music_out" in /*) ;; *) music_out=$root/$music_out ;; esac
subset_programs=0,32,48,73

voice_name=camstudio-voice-runtime-arm64.tar.gz
# Signed CMS bytes vary across clean builds. Pin inputs and unsigned payload, not the signed archive.
voice_payload_sha=f715bb03cd6367005bffb26aa44d52ea0abda4568491e3a01df794c25b3227c6
voice_inputs_sha=71b7c0d1a2c08217157b87220d09a1f4544172e1e973d5e714fa8d2ad949afd3
subset_name=camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz
subset_bytes=14237704
subset_sha=71ff7d7bdbc1678b5f8069bb1ca89262a064ff0b1b7a166c4ea4f11acd5057d2
full_name=camstudio-fluidr3-gm-pack.tar.gz
full_bytes=131822967
full_sha=2d33ad556b82581530868cc3ecedc8ac3bbcc09d79ce935f99122982c7cf6c7e

# The Cam Group release leaf, also pinned by CamNotch's scripts/release.sh.
release_identity=F13E5527F7F83774C9AB9F60534DBEF7F2A2892B
bundle_id=com.camstudio.CamStudio
license=Sources/StudioLoudness/COPYING.libebur128

stage_pinned() ( # source-dir destination-dir name bytes sha256
    source="$1/$3"
    copy="$2/$3"
    [ -f "$source" ] && [ ! -L "$source" ] || fail "missing $source (build it first)"
    cp -P "$source" "$copy" || fail "could not copy $3"
    [ -f "$copy" ] && [ ! -L "$copy" ] || fail "$3 is not a regular archive"
    [ "$(wc -c < "$copy" | tr -d '[:space:]')" = "$4" ] || fail "$3 size does not match its pin"
    [ "$(shasum -a 256 < "$copy" | awk '{print $1}')" = "$5" ] || fail "$3 SHA-256 does not match its pin"
    # The Media verifiers need a sidecar. Never read one from the source directory.
    printf '%s  %s\n' "$5" "$3" > "$copy.sha256"
)

plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$2/Contents/Info.plist"; }

verify_publish_app() { # extracted app
    [ "$(plist CFBundleIdentifier "$1")" = "$bundle_id" ] || fail "extracted app bundle ID must be $bundle_id"
    [ "$(plist CFBundleExecutable "$1")" = CamStudio ] || fail "extracted app must name the CamStudio executable"
    /usr/bin/lipo -verify_arch arm64 "$1/Contents/MacOS/CamStudio" || fail "extracted app has no arm64 slice"
    [ "$tag" = "v$(plist CFBundleShortVersionString "$1")" ] || fail "tag must match the extracted app version (v<version>)"
    /usr/bin/codesign --verify --all-architectures --strict \
        -R="identifier \"$bundle_id\" and certificate leaf = H\"$release_identity\"" "$1" \
        || fail "extracted app must be signed by the Cam Group release certificate (not ad-hoc)"
}

camkit_checks() { # label app
    note "CamKit checks ($1)"
    sh "$kit/scripts/check-source.sh" Sources || fail "CamKit source check failed ($1)"
    sh "$kit/scripts/check-app.sh" "$2" || fail "CamKit app check failed ($1)"
}

# Stage everything privately. Neither verification nor upload reopens a caller-owned archive.
mkdir -p "$root/build"
work=$(mktemp -d "$root/build/.release.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
candidate="$work/candidate"
mkdir "$candidate" "$work/full" "$work/check"
stage_pinned "$music_out" "$candidate" "$subset_name" "$subset_bytes" "$subset_sha"
stage_pinned "$music_out" "$work/full" "$full_name" "$full_bytes" "$full_sha"

# Build unless given an existing signed app. The staged copy includes the MIT notice before signing.
if [ -z "$app" ]; then
    identity=-
    if [ -n "$tag" ]; then identity=$release_identity; fi
    CONFIGURATION=release CAMSTUDIO_SIGN_IDENTITY="$identity" sh scripts/build-app.sh
    app="$root/.build/app/CamStudio.app"
fi
case "$app" in /*) ;; *) app=$root/$app ;; esac
[ -d "$app" ] || fail "missing app bundle $app"
version=$(plist CFBundleShortVersionString "$app")
case "$version" in *[!0-9.]*) fail "invalid bundle version" ;; esac
printf '%s\n' "$version" | grep -Exq '[0-9]+\.[0-9]+\.[0-9]+' || fail "invalid bundle version"
zip_name="CamStudio-$version-macos-arm64.zip"
camkit_checks "before archive" "$app"

/usr/bin/ditto -c -k --keepParent "$app" "$candidate/$zip_name"
(cd "$candidate" && shasum -a 256 "$zip_name" > "$zip_name.sha256")
/usr/bin/ditto -x -k "$candidate/$zip_name" "$work/check"
extracted="$work/check/CamStudio.app"
camkit_checks "after archive" "$extracted"
/usr/bin/codesign --verify --deep --strict "$extracted" || fail "extracted app signature is invalid"
[ "$(plist CFBundleShortVersionString "$extracted")" = "$version" ] || fail "app version changed during archiving"
if [ -n "$tag" ]; then verify_publish_app "$extracted"; fi
verify_style_catalog "$extracted"
verify_sfx_catalog "archive" "$extracted/Contents/Resources/CamStudio_CamStudio.bundle/Contents/Resources/SoundEffects"
notice="$extracted/Contents/Resources/COPYING.libebur128"
[ -f "$notice" ] && [ ! -L "$notice" ] && cmp -s "$license" "$notice" || fail "extracted app is missing the exact libebur128 MIT notice"
dmg_name="CamStudio-$version-macos-arm64.dmg"
sh "$kit/scripts/make-dmg.sh" "$app" "$candidate/$dmg_name" >/dev/null || fail "disk image failed"
(cd "$candidate" && shasum -a 256 "$dmg_name" > "$dmg_name.sha256")
if find "$extracted" \( -iname '*.sf2' -o -iname '*voice-runtime*' -o -iname 'camstudio-fluidr3*' \) | grep -q .; then
    fail "the app ZIP must not contain the voice helper or music pack"
fi

# Only the pinned copies reach the Media verifiers, including in standalone --verify-only.
voice_inputs=$(sh scripts/build-voice-runtime.sh --inputs-digest) || fail "voice helper inputs digest failed"
[ "$voice_inputs" = "$voice_inputs_sha" ] || fail "voice helper inputs do not match their pin"
python3 scripts/stage-voice-release.py "$voice_out/$voice_name" "$candidate/$voice_name" \
    "$voice_payload_sha" "$release_identity" || fail "voice helper admission failed"
(cd "$candidate" && shasum -a 256 "$voice_name" > "$voice_name.sha256")
VOICE_RUNTIME_OUT="$candidate" sh scripts/build-voice-runtime.sh --verify-only --app "$extracted" >/dev/null || fail "voice helper verification failed"
MUSIC_PACK_OUT="$candidate" sh scripts/fetch-music-pack.sh --verify-only --subset "$subset_programs" || fail "subset music pack verification failed"
MUSIC_PACK_OUT="$work/full" sh scripts/fetch-music-pack.sh --verify-only || fail "full music pack verification failed"

# The verified release archive must contain the exact SF2 the app will open.
/usr/bin/tar -xOf "$candidate/$subset_name" FluidR3-GM-pack/FluidR3_GM.sf2 > "$work/subset.sf2" \
    || fail "cannot read the pinned subset bank"
subset_bank_bytes=$(awk '/static let subsetBytes = / { gsub(/_/, "", $NF); print $NF }' Sources/StudioMedia/MusicPack.swift)
subset_bank_sha=$(awk -F '"' '/static let subsetSHA256 = / { print $2 }' Sources/StudioMedia/MusicPack.swift)
[ "$(wc -c < "$work/subset.sf2" | tr -d '[:space:]')" = "$subset_bank_bytes" ] &&
    [ "$(shasum -a 256 < "$work/subset.sf2" | awk '{print $1}')" = "$subset_bank_sha" ] \
    || fail "subset bank does not match MusicPack.swift"

if [ -n "$tag" ]; then
    command -v gh >/dev/null 2>&1 || fail "gh is required to publish"
    (cd "$candidate" && gh release upload --repo vdqvinh2004/cam-studio "$tag" "$zip_name" "$zip_name.sha256" "$dmg_name" "$dmg_name.sha256" \
        "$voice_name" "$voice_name.sha256" "$subset_name" "$subset_name.sha256")
    note "published to $tag"
fi
rm -rf "$out"
mv "$candidate" "$out"
note "staged in $out:"
ls -l "$out/"
if [ -z "$tag" ]; then note "verified; nothing published"; fi
