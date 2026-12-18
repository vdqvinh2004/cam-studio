#!/bin/sh
# Run with the same pinned asset directories as release.sh and an ad-hoc build-app.sh product.
set -eu
cd "$(dirname "$0")/.."
app=${1:-.build/app/CamStudio.app}
work=$(mktemp -d "${TMPDIR:-/tmp}/camstudio-release-trust.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/bin" "$work/voice" "$work/music" "$work/voice-runtime"
printf '#!/bin/sh\nprintf "unexpected upload\\n" >&2\nexit 99\n' > "$work/bin/gh"
chmod +x "$work/bin/gh"
PATH="$work/bin:$PATH"
export PATH

refuses() {
    expected=$1; shift
    status=0
    "$@" > "$work/log" 2>&1 || status=$?
    if [ "$status" -ne 1 ] || ! grep -Fxq "RELEASE_FAIL: $expected" "$work/log"; then
        printf >&2 'Expected refusal (%s), got exit %s:\n' "$expected" "$status"
        tail -25 "$work/log" >&2
        exit 1
    fi
    printf 'PASS: %s\n' "$expected"
}

name=camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz
size=$(awk -F= '/^subset_bytes=/ {print $2}' scripts/release.sh)
# A forged sidecar agrees with this same-size non-archive. Refusal must precede any Media verifier.
/usr/bin/truncate -s "$size" "$work/music/$name"
(cd "$work/music" && shasum -a 256 "$name" > "$name.sha256")
refuses "$name SHA-256 does not match its pin" env MUSIC_PACK_OUT="$work/music" \
    sh scripts/release.sh --verify-only --app "$app"
printf x >> "$work/music/$name"
refuses "$name size does not match its pin" env MUSIC_PACK_OUT="$work/music" \
    sh scripts/release.sh --verify-only --app "$app"

name=camstudio-voice-runtime-arm64.tar.gz
printf 'not the approved payload\n' > "$work/voice-runtime/render.py"
: > "$work/voice-runtime/MANIFEST.sha256"
chmod 755 "$work/voice-runtime"
chmod 644 "$work/voice-runtime/"*.py "$work/voice-runtime/"*.sha256
/usr/bin/tar --format ustar -czf "$work/voice/$name" -C "$work" voice-runtime
(cd "$work/voice" && shasum -a 256 "$name" > "$name.sha256")
refuses 'voice helper admission failed' env VOICE_RUNTIME_OUT="$work/voice" \
    sh scripts/release.sh --verify-only --app "$app"
grep -Fxq 'VOICE_ARCHIVE_FAIL: unsigned payload does not match its pin' "$work/log"

version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
refuses 'tag must match the extracted app version (v<version>)' \
    sh scripts/release.sh --publish "v$version-wrong" --app "$app"
refuses 'extracted app must be signed by the Cam Group release certificate (not ad-hoc)' \
    sh scripts/release.sh --publish "v$version" --app "$app"
