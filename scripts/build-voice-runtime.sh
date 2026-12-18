#!/bin/sh
# Stage the pinned, torch-free VieNeu v3 Turbo arm64 helper, sign every nested
# Mach-O, carry wheel/model notices, and produce a verified tar.gz + SHA-256.
# Build-time downloads are limited to exact pinned URLs; runtime installs nothing.
#
# Reproducibility: the archive is deterministic (sorted entries, uid/gid 0, empty owner names,
# fixed permissions and pinned mtime, no xattrs or AppleDouble, gzip -n), and console scripts
# and RECORD hashes are normalized to remove the staging path. Mach-O inputs are signed with
# codesign --timestamp=none, but codesign still embeds the current signing time (and changes the
# RSA CMS signature bytes), so the signed archive bytes cannot be identical between runs.
# Instead the script pins the hash of the pinned inputs and the hash of the unsigned payload
# (all payload files with Mach-O LC_CODE_SIGNATURE blobs stripped and normalized modes);
# both are stable across clean builds and are checked by this script and scripts/release.sh.
# The actual signed archive SHA-256 is recorded in its .sha256 sidecar for publication.
#
# Usage:
#   sh scripts/build-voice-runtime.sh [--verify-only] [--app APP] [--identity ID]
#   sh scripts/build-voice-runtime.sh --inputs-digest
#   sh scripts/build-voice-runtime.sh --payload-digest ARCHIVE
#   VOICE_RUNTIME_OUT=build/voice-runtime VOICE_RUNTIME_CACHE=... (optional)
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$script_dir/.." && pwd)
cd "$root"

usage() {
    printf >&2 'Usage: %s [--verify-only] [--app CAMSTUDIO_APP] [--identity CODESIGN_IDENTITY] [--inputs-digest | --payload-digest ARCHIVE]\n' "$0"
}

verify_only=0
app=${CAMSTUDIO_APP:-$root/.build/app/CamStudio.app}
identity=${CODESIGN_IDENTITY:-${CAMSTUDIO_SIGN_IDENTITY:-}}
digest_mode=""
payload_archive=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --verify-only) verify_only=1 ;;
        --inputs-digest) digest_mode=inputs ;;
        --payload-digest)
            [ "$#" -ge 2 ] || { usage; exit 2; }
            payload_archive=$2; shift ;;
        --app)
            [ "$#" -ge 2 ] || { usage; exit 2; }
            app=$2; shift ;;
        --identity)
            [ "$#" -ge 2 ] || { usage; exit 2; }
            identity=$2; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage; exit 2 ;;
    esac
    shift
done

out=${VOICE_RUNTIME_OUT:-$root/build/voice-runtime}
case "$out" in /*) ;; *) out=$root/$out ;; esac
cache=${VOICE_RUNTIME_CACHE:-$out/cache}
case "$cache" in /*) ;; *) cache=$root/$cache ;; esac
work="$out/work"
stage_root="$out/stage"
runtime="$stage_root/voice-runtime"
archive="$out/camstudio-voice-runtime-arm64.tar.gz"
archive_name=camstudio-voice-runtime-arm64.tar.gz
sha_file="$archive.sha256"
# Reproducible archive: sorted entries, uid/gid 0, empty owner names, fixed permissions/mtime,
# no xattrs or AppleDouble and gzip -n.
SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-1767225600}
archive_stamp=$(TZ=UTC date -u -r "$SOURCE_DATE_EPOCH" +%Y%m%d%H%M.%S)
# Pins: composite hash of the pinned input manifests/sources and unsigned payload hash.
# Updated only after two clean builds in separate empty output dirs match.
voice_inputs_sha=71b7c0d1a2c08217157b87220d09a1f4544172e1e973d5e714fa8d2ad949afd3
voice_payload_sha=f715bb03cd6367005bffb26aa44d52ea0abda4568491e3a01df794c25b3227c6
kit="$root/.build/checkouts/cam-kit"
lock="$root/Sources/StudioMedia/VoiceRuntime/python-arm64.lock"
requirements="$root/Sources/StudioMedia/VoiceRuntime/requirements-arm64.lock"
wheelhouse_tsv="$root/Sources/StudioMedia/VoiceRuntime/wheelhouse-arm64.tsv"
render="$root/Sources/StudioMedia/VoiceRuntime/render.py"

fail() { printf >&2 'VOICE_RUNTIME_FAIL: %s\n' "$*"; exit 1; }
note() { printf 'VOICE_RUNTIME: %s\n' "$*"; }

verify_pin() { # path bytes sha256
    [ -f "$1" ] && [ ! -L "$1" ] || return 1
    [ "$(wc -c < "$1" | tr -d '[:space:]')" = "$2" ] || return 1
    digest=$(shasum -a 256 < "$1") || return 1
    [ "${digest%% *}" = "$3" ]
}

inputs_digest() { # composite SHA-256 of the pinned input manifests and local sources
    python3 - "$root" <<'PY'
import hashlib
from pathlib import Path
import sys

root = Path(sys.argv[1])
paths = [
    "Sources/StudioMedia/VoiceRuntime/python-arm64.lock",
    "Sources/StudioMedia/VoiceRuntime/requirements-arm64.lock",
    "Sources/StudioMedia/VoiceRuntime/wheelhouse-arm64.tsv",
    "Sources/StudioMedia/VoiceRuntime/render.py",
    "Sources/StudioMedia/VoiceRuntime/COPYING.FluidR3",
]
digest = hashlib.sha256()
for rel in paths:
    path = root / rel
    if not path.is_file():
        raise SystemExit(f"missing pinned input: {rel}")
    digest.update(rel.encode("utf-8") + b"\0" + hashlib.sha256(path.read_bytes()).hexdigest().encode("ascii") + b"\n")
print(digest.hexdigest())
PY
}

payload_digest() { # runtime-root: SHA-256 of unsigned payload (Mach-O signatures stripped, fixed modes)
    python3 - "$1" <<'PY'
import hashlib
from pathlib import Path
import struct
import sys
import unicodedata

root = Path(sys.argv[1])

def strip_signature(data):
    if len(data) < 32 or data[:4] != b"\xcf\xfa\xed\xfe":
        return data
    ncmds = struct.unpack_from("<I", data, 16)[0]
    pos = 32
    for _ in range(ncmds):
        if pos + 8 > len(data):
            raise SystemExit("truncated Mach-O load command")
        cmd, cmdsize = struct.unpack_from("<II", data, pos)
        if cmdsize < 8 or pos + cmdsize > len(data):
            raise SystemExit("bad Mach-O load command")
        if cmd == 0x1d:
            dataoff, datasize = struct.unpack_from("<II", data, pos + 8)
            if dataoff > len(data) or dataoff + datasize > len(data):
                raise SystemExit("bad Mach-O code signature range")
            return data[:dataoff]
        pos += cmdsize
    return data

entries = []
for path in root.rglob("*"):
    if path.is_symlink() or not path.is_file():
        continue
    rel = unicodedata.normalize("NFD", path.relative_to(root).as_posix())
    if rel == "MANIFEST.sha256":
        continue
    entries.append((rel, path))
digest = hashlib.sha256()
for rel, path in sorted(entries, key=lambda item: item[0]):
    mode = "755" if (path.stat().st_mode & 0o111) else "644"
    body = strip_signature(path.read_bytes())
    digest.update(f"{rel}\0{mode}\0{hashlib.sha256(body).hexdigest()}\n".encode("utf-8"))
print(digest.hexdigest())
PY
}

verify_gzip_stream() { # archive: single gzip stream with normalized (zero) header mtime and no trailing data
    python3 - "$1" <<'PY'
import sys
import zlib
data = open(sys.argv[1], "rb").read()
if len(data) < 10 or data[:2] != b"\x1f\x8b" or data[4:8] != b"\x00\x00\x00\x00":
    raise SystemExit("archive gzip header is missing or not normalized")
stream = zlib.decompressobj(16 + zlib.MAX_WBITS)
stream.decompress(data)
stream.flush()
if not stream.eof or stream.unused_data:
    raise SystemExit("archive is not one complete gzip stream")
PY
}

if [ "$digest_mode" = "inputs" ]; then
    inputs_digest
    exit 0
fi
if [ -n "$payload_archive" ]; then
    [ -f "$payload_archive" ] && [ ! -L "$payload_archive" ] || fail "missing archive: $payload_archive"
    verify_gzip_stream "$payload_archive" || fail "archive gzip stream is corrupt or has trailing data"
    _pd=$(mktemp -d "${TMPDIR:-/tmp}/camstudio-voice-payload.XXXXXXXX") || fail "cannot create digest directory"
    tar -xzf "$payload_archive" -C "$_pd" >/dev/null 2>&1 || { rm -rf "$_pd"; fail "cannot extract archive for payload digest"; }
    _result=$(payload_digest "$_pd/voice-runtime") || { rm -rf "$_pd"; fail "cannot compute payload digest"; }
    rm -rf "$_pd"
    printf '%s\n' "$_result"
    exit 0
fi

fetch_pinned() { # path bytes sha256 url
    _file=$1; _bytes=$2; _sha=$3; _url=$4
    if [ -e "$_file" ]; then
        verify_pin "$_file" "$_bytes" "$_sha" || fail "cached file does not match pin: $_file"
        return 0
    fi
    mkdir -p "$(dirname "$_file")"
    _part="$_file.part.$$"
    rm -f "$_part"
    curl --fail --silent --show-error --location --max-redirs 2 \
        --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 600 \
        --max-filesize "$((_bytes + 65536))" --output "$_part" "$_url" || { rm -f "$_part"; fail "download failed: $_url"; }
    if ! verify_pin "$_part" "$_bytes" "$_sha"; then
        rm -f "$_part"
        fail "downloaded file did not match pin: $_url"
    fi
    mv "$_part" "$_file"
}

run_camkit() { # phase
    _phase=$1
    [ -d "$kit" ] || fail "missing CamKit checkout; run swift package resolve first"
    sh "$kit/scripts/check-source.sh" Sources || fail "CamKit source check ($_phase)"
    [ -f "$app/Contents/Info.plist" ] || fail "missing app at $app; run sh scripts/build-app.sh or pass --app ($_phase)"
    sh "$kit/scripts/check-app.sh" "$app" || fail "CamKit app check ($_phase)"
    note "CamKit checks passed ($_phase)"
}

verify_manifest() { # runtime-root
    _root=$1
    [ -f "$_root/MANIFEST.sha256" ] && [ ! -L "$_root/MANIFEST.sha256" ] || fail "missing MANIFEST.sha256"
    [ -x "$_root/bin/python3.12" ] || fail "missing runtime interpreter"
    "$_root/bin/python3.12" -I -B - "$_root" <<'PY' || fail "runtime file manifest mismatch"
from pathlib import Path
import hashlib
import sys
import unicodedata

root = Path(sys.argv[1])
manifest = root / "MANIFEST.sha256"
listed = {}
for line in manifest.read_text(encoding="utf-8").splitlines():
    if len(line) < 67 or line[64:66] != "  ":
        raise SystemExit("bad manifest line")
    digest = line[:64]
    if any(c not in "0123456789abcdef" for c in digest):
        raise SystemExit("bad manifest digest")
    rel = line[66:]
    if rel in listed or rel == "./MANIFEST.sha256" or not rel.startswith("./") or "/../" in rel:
        raise SystemExit(f"bad manifest path: {rel!r}")
    listed[rel] = digest

actual = set()
for path in root.rglob("*"):
    if path.is_symlink() or not path.is_file():
        continue
    rel = "./" + path.relative_to(root).as_posix()
    if rel == "./MANIFEST.sha256":
        continue
    actual.add(rel)

def norm(value):
    return unicodedata.normalize("NFD", value)

if {norm(k) for k in listed} != {norm(k) for k in actual}:
    raise SystemExit("runtime file list differs from manifest")
for rel, digest in listed.items():
    path = root / rel[2:]
    if path.is_symlink() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise SystemExit(f"hash mismatch: {rel}")
PY
}

verify_macho() { # runtime-root work-dir
    _root=$1
    _tmp=$2
    _list="$_tmp/macho.list"
    find "$_root" -type f -exec sh -c '
        for f do
            if file -b "$f" | grep -q "Mach-O"; then printf "%s\n" "$f"; fi
        done
    ' sh {} + > "$_list"
    [ -s "$_list" ] || fail "no Mach-O runtime code found"
    while IFS= read -r _f; do
        _archs=$(lipo -archs "$_f" 2>/dev/null) || fail "lipo failed for $_f"
        [ "$_archs" = "arm64" ] || fail "non-arm64 Mach-O runtime code: $_f ($_archs)"
        codesign --verify --strict "$_f" >/dev/null 2>&1 || fail "codesign verify failed: $_f"
        codesign -dvv "$_f" 2>&1 | grep -q 'flags=.*runtime' || fail "missing hardened runtime on $_f"
    done < "$_list"
    _main="$_root/bin/python3.12"
    [ -f "$_main" ] || fail "missing interpreter $_main"
    codesign -d --entitlements :- "$_main" 2>/dev/null | grep -q 'com.apple.security.cs.disable-library-validation' \
        || fail "interpreter lacks library-validation entitlement"
    note "verified signed arm64 Mach-O files: $(wc -l < "$_list" | tr -d ' ')"
}

verify_runtime_files() { # runtime-root
    _root=$1
    [ -f "$_root/render.py" ] || fail "missing render.py"
    [ -x "$_root/bin/python3.12" ] || fail "missing executable interpreter"
    [ -f "$_root/Licenses/THIRD-PARTY-NOTICES.md" ] || fail "missing THIRD-PARTY-NOTICES.md"
    grep -q 'MPL-2.0 source location: Eigen in ONNX Runtime 1.23.2' "$_root/Licenses/THIRD-PARTY-NOTICES.md" \
        || fail "missing ONNX Runtime 1.23.2 Eigen MPL-2.0 source note"
    grep -q 'https://github.com/microsoft/onnxruntime/tree/v1.23.2' "$_root/Licenses/THIRD-PARTY-NOTICES.md" \
        || fail "missing ONNX Runtime tag source URL in Eigen MPL-2.0 note"
    grep -q 'include/onnxruntime/core/platform/EigenNonBlockingThreadPool.h' "$_root/Licenses/THIRD-PARTY-NOTICES.md" \
        || fail "missing ONNX Runtime Eigen MPL-2.0 file location in note"
    grep -q 'https://github.com/eigen-mirror/eigen/tree/1d8b82b0740839c0de7f1242a3585e3390ff5f33' "$_root/Licenses/THIRD-PARTY-NOTICES.md" \
        || fail "missing Eigen upstream file-level source URL in MPL-2.0 note"
    [ -f "$_root/Licenses/GPL-AUDIT.txt" ] || fail "missing GPL-AUDIT.txt"
    [ -f "$_root/Licenses/CPython-LICENSE.txt" ] || fail "missing CPython license"
    [ -f "$_root/Licenses/VieNeu-LICENSE.txt" ] || fail "missing VieNeu model license"
    [ -f "$_root/Licenses/VieNeu-NOTICE.txt" ] || fail "missing VieNeu model notice"
    [ -f "$_root/Licenses/MOSS-Codec-MODEL-CARD.md" ] || fail "missing codec model card"
    [ -f "$_root/Licenses/tokenizers-LICENSE.txt" ] || fail "missing tokenizers license text"
    [ -f "$_root/Licenses/wheelhouse-arm64.tsv" ] || fail "missing wheelhouse lock"
    [ -f "$_root/Licenses/python-arm64.lock" ] || fail "missing Python lock"
    grep -q '^RESULT: PASS' "$_root/Licenses/GPL-AUDIT.txt" || fail "GPL audit did not pass"
    _site="$_root/lib/python3.12/site-packages"
    [ -d "$_site/vieneu" ] || fail "missing vieneu package"
    [ -d "$_site/onnxruntime" ] || fail "missing onnxruntime package"
    [ ! -e "$_site/pip" ] || fail "unused pip unexpectedly staged"
    [ ! -e "$_site/torch" ] || fail "torch unexpectedly staged"
    [ -z "$(find "$_root" -iname '*espeak*' -print -quit)" ] || fail "eSpeak file unexpectedly staged"
}

smoke_test() { # runtime-root scratch-dir
    _root=$1
    _scratch=$2
    mkdir -p "$_scratch"
    (
        cd "$_scratch"
        env -i PATH=/usr/bin:/bin HOME="$_scratch" TMPDIR="$_scratch" LANG=en_US.UTF-8 \
            HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 TRANSFORMERS_OFFLINE=1 \
            "$_root/bin/python3.12" -I -B -c '
import os, platform, sys
expected = os.path.realpath(sys.argv[1])
assert sys.version_info[:3] == (3, 12, 16), sys.version
assert platform.machine() == "arm64", platform.machine()
assert os.path.realpath(sys.prefix) == expected, (sys.prefix, expected)
import numpy, onnxruntime, tokenizers, vieneu, sea_g2p
from vieneu._v3_turbo_engine.onnx_runtime_lite import OnnxV3LiteEngine
from vieneu_utils.core_utils import strip_encoder_pad_frame
from vieneu_utils.phonemize_text import phonemize_text_with_emotions
assert os.path.realpath(vieneu.__file__).startswith(expected + os.sep)
assert phonemize_text_with_emotions("Xin chào")
try:
    import torch
except ImportError:
    pass
else:
    raise SystemExit("torch unexpectedly importable")
print("VOICE_RUNTIME_SMOKE_OK", sys.version.split()[0], platform.machine(), onnxruntime.__version__)
' "$_root"
    ) || fail "signed runtime offline smoke test failed"
}

verify_archive() { # phase runs inside callers
    [ -f "$archive" ] && [ ! -L "$archive" ] || fail "missing archive: $archive"
    [ -f "$sha_file" ] && [ ! -L "$sha_file" ] || fail "missing SHA-256 manifest: $sha_file"
    _expected_sha=$(awk 'NF == 2 { print $1 }' "$sha_file")
    _expected_name=$(awk 'NF == 2 { print $2 }' "$sha_file")
    [ "$(wc -l < "$sha_file" | tr -d '[:space:]')" = "1" ] || fail "SHA-256 manifest must have one line"
    [ "$_expected_name" = "$archive_name" ] || fail "SHA-256 manifest names the wrong archive"
    _actual_sha=$(shasum -a 256 < "$archive")
    [ "${_actual_sha%% *}" = "$_expected_sha" ] || fail "archive SHA-256 mismatch"
    verify_gzip_stream "$archive" || fail "archive gzip stream is corrupt or has trailing data"

    _v=$(mktemp -d "${TMPDIR:-/tmp}/camstudio-voice-verify.XXXXXXXX") || fail "cannot create verify directory"
    if ! (
        tar -xzf "$archive" -C "$_v" || exit 1
        _top=$(cd "$_v" && find . -mindepth 1 -maxdepth 1 -print)
        [ "$_top" = "./voice-runtime" ] || { echo "unexpected archive top level: $_top" >&2; exit 1; }
        _r="$_v/voice-runtime"
        verify_runtime_files "$_r"
        verify_macho "$_r" "$_v"
        verify_manifest "$_r"
        _payload=$(payload_digest "$_r")
        [ "$_payload" = "$voice_payload_sha" ] || { echo "unsigned payload does not match its pin" >&2; exit 1; }
        smoke_test "$_r" "$_v/smoke"
        note "archive verification passed: $_expected_sha"
    ); then
        rm -rf "$_v"
        fail "archive verification failed"
    fi
    rm -rf "$_v"
}

if [ "$verify_only" = 1 ]; then
    run_camkit "before verify"
    verify_archive
    run_camkit "after verify"
    note "verified archive: $archive"
    note "sha256: $(awk '{print $1}' "$sha_file")"
    exit 0
fi

# Build mode: determine signing identity before touching outputs.
[ "$(inputs_digest)" = "$voice_inputs_sha" ] || fail "pinned voice inputs do not match their pin"
if [ -z "$identity" ] && /usr/bin/security find-identity -v -p codesigning 2>/dev/null \
        | grep -q F13E5527F7F83774C9AB9F60534DBEF7F2A2892B; then
    identity=F13E5527F7F83774C9AB9F60534DBEF7F2A2892B
fi
if [ -z "$identity" ]; then
    printf '%s\n' 'VOICE_RUNTIME: WARNING: no stable signing identity; using ad-hoc identity' >&2
    identity=-
fi
command -v uv >/dev/null 2>&1 || fail "uv is required to install the offline wheelhouse"
[ -f "$lock" ] && [ -f "$requirements" ] && [ -f "$wheelhouse_tsv" ] && [ -f "$render" ] || fail "missing voice runtime sources/pins"

# Parse the pinned CPython archive lock.
python_version=$(sed -n 's/^version=//p' "$lock")
python_build=$(sed -n 's/^build=//p' "$lock")
python_platform=$(sed -n 's/^platform=//p' "$lock")
python_filename=$(sed -n 's/^filename=//p' "$lock")
python_bytes=$(sed -n 's/^bytes=//p' "$lock")
python_sha=$(sed -n 's/^sha256=//p' "$lock")
python_url=$(sed -n 's/^url=//p' "$lock")
[ "$python_version" = "3.12.16" ] && [ "$python_build" = "20261215" ] \
    && [ "$python_platform" = "aarch64-apple-darwin" ] \
    || fail "unexpected Python lock"
[ -n "$python_filename" ] && [ -n "$python_bytes" ] && [ -n "$python_sha" ] && [ -n "$python_url" ] \
    || fail "incomplete Python lock"

python_archive="$cache/python/$python_filename"
fetch_pinned "$python_archive" "$python_bytes" "$python_sha" "$python_url"
note "verified CPython pin $python_filename ($python_bytes bytes)"

# Fetch and verify every wheel in the TSV, then verify requirements hashes match it.
wheelhouse="$cache/wheelhouse"
mkdir -p "$wheelhouse"
wheel_count=0
while IFS="$(printf '\t')" read -r _sha _bytes _wheel _url; do
    case "$_sha" in ''|'#'*) continue ;; esac
    [ -n "$_bytes" ] && [ -n "$_wheel" ] && [ -n "$_url" ] || fail "malformed wheelhouse TSV"
    fetch_pinned "$wheelhouse/$_wheel" "$_bytes" "$_sha" "$_url"
    wheel_count=$((wheel_count + 1))
done < "$wheelhouse_tsv"
[ "$wheel_count" -ge 1 ] || fail "empty wheelhouse TSV"
req_count=$(grep -c '^[a-zA-Z0-9]' "$requirements" || true)
[ "$req_count" = "$wheel_count" ] || fail "requirements/wheelhouse count mismatch"

# Small pinned model/codec terms (weights are NOT included in this helper).
terms="$cache/terms"
fetch_pinned "$terms/VieNeu-LICENSE.txt" 11357 c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4 \
    https://huggingface.co/pnnbao-ump/VieNeu-TTS-v3-Turbo/resolve/b5daee790bf7f94da74232259b4d8388dd2b80a7/LICENSE
fetch_pinned "$terms/VieNeu-NOTICE.txt" 171 4c0d69be0767f7b813293d99c429798086fee427eb9bc90cba70bbb65d1e02d3 \
    https://huggingface.co/pnnbao-ump/VieNeu-TTS-v3-Turbo/resolve/b5daee790bf7f94da74232259b4d8388dd2b80a7/NOTICE
fetch_pinned "$terms/MOSS-Codec-MODEL-CARD.md" 4892 3c7b9e9ef1c8c5e5c829a077a1d32c1f7aea1668f2bf17ead318ff04bf1e6fe4 \
    https://huggingface.co/OpenMOSS-Team/MOSS-Audio-Tokenizer-Nano-ONNX/resolve/ceff0d0749bfb3fa2d61149794ec6feef0d1e1ae/README.md

rm -rf "$work" "$stage_root"
mkdir -p "$work/unpack" "$stage_root"
tar -xzf "$python_archive" -C "$work/unpack"
[ -d "$work/unpack/python" ] || fail "unexpected CPython archive layout"
mv "$work/unpack/python" "$runtime"
site="$runtime/lib/python3.12/site-packages"

note "installing locked wheelhouse offline"
export UV_CACHE_DIR="$work/uv-cache"
export NO_COLOR=1
if command -v uv >/dev/null 2>&1; then
    uv pip install --offline --no-index --no-progress --python "$runtime/bin/python3.12" \
        --find-links "$wheelhouse" --no-deps --require-hashes --only-binary :all: \
        --target "$site" -r "$requirements" >/dev/null
else
    "$runtime/bin/python3.12" -m pip install --no-index --no-deps --require-hashes \
        --only-binary :all: --find-links "$wheelhouse" --target "$site" -r "$requirements" >/dev/null
fi

# Drop unused build tooling and Tk that are not needed by the headless helper.
rm -rf "$site/pip" "$site"/pip-*.dist-info "$site/README.txt" \
    "$runtime/lib"/tcl9* "$runtime/lib"/tk9.0 "$runtime/lib"/itcl* "$runtime/lib"/thread3.0.7 \
    "$runtime/lib"/libtcl* "$runtime/lib"/libtk* \
    "$runtime/lib/python3.12"/tkinter "$runtime/lib/python3.12"/idlelib "$runtime/lib/python3.12"/turtledemo \
    "$runtime/lib/python3.12"/ensurepip "$runtime/lib/python3.12/lib-dynload"/_tkinter*.so \
    "$runtime/bin"/pip* "$runtime/bin"/idle3* "$runtime/bin"/pydoc3* "$runtime/bin"/2to3*
find "$runtime" -type d -name __pycache__ -prune -exec rm -rf {} + 2>/dev/null || true
find "$runtime" -type f -name '*.pyc' -delete 2>/dev/null || true
find "$runtime" -type l -delete 2>/dev/null || true

# Console entry-point shebangs embed the absolute staging path; rewrite them to a relocatable
# relative interpreter path and refresh their RECORD hashes so separate build dirs match.
"$runtime/bin/python3.12" -I -B - "$runtime" <<'PY'
import base64
import hashlib
from pathlib import Path
import sys

runtime = Path(sys.argv[1])
site = runtime / "lib/python3.12/site-packages"
shebang = (
    "#!/bin/sh\n"
    "'''exec' \"$(dirname \"$0\")/../../../../bin/python3.12\" \"$0\" \"$@\"\n"
    "' '''\n"
).encode("utf-8")
changed = {}
bin_dir = site / "bin"
if bin_dir.is_dir():
    for path in sorted(bin_dir.iterdir()):
        if not path.is_file() or path.is_symlink():
            continue
        data = path.read_bytes()
        first, sep, rest = data.partition(b"\n")
        if first.startswith(b"#!") and b"/bin/python3.12" in first and bytes(runtime) in first:
            updated = shebang + rest
            path.write_bytes(updated)
            changed[path.relative_to(site).as_posix()] = updated
for record in sorted(site.glob("*.dist-info/RECORD")):
    original = record.read_text(encoding="utf-8")
    lines = original.splitlines()
    updated_lines = []
    dirty = False
    for line in lines:
        name = line.split(",", 1)[0]
        if name in changed:
            data = changed[name]
            digest = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode("ascii")
            updated_lines.append(f"{name},sha256={digest},{len(data)}")
            dirty = True
        else:
            updated_lines.append(line)
    if dirty:
        record.write_text("\n".join(updated_lines) + ("\n" if original.endswith("\n") else ""), encoding="utf-8")
PY

cp "$render" "$runtime/render.py"
mkdir -p "$runtime/Licenses"
cp "$runtime/lib/python3.12/LICENSE.txt" "$runtime/Licenses/CPython-LICENSE.txt"
cp "$terms/VieNeu-LICENSE.txt" "$runtime/Licenses/VieNeu-LICENSE.txt"
cp "$terms/VieNeu-NOTICE.txt" "$runtime/Licenses/VieNeu-NOTICE.txt"
cp "$terms/MOSS-Codec-MODEL-CARD.md" "$runtime/Licenses/MOSS-Codec-MODEL-CARD.md"
cp "$lock" "$runtime/Licenses/python-arm64.lock"
cp "$requirements" "$runtime/Licenses/requirements-arm64.lock"
cp "$wheelhouse_tsv" "$runtime/Licenses/wheelhouse-arm64.tsv"
cp "$site/vieneu-3.8.7.dist-info/licenses/LICENSE" "$runtime/Licenses/tokenizers-LICENSE.txt"

# Audit exact licenses from installed metadata/SBOMs, fail on GPL/LGPL/AGPL,
# and generate the carried notices. Run before signing; it only reads runtime.
note "auditing installed dependency licenses"
"$runtime/bin/python3.12" -I -B - "$runtime" "$site" <<'PY'
import json
import os
from pathlib import Path
import re
import sys

runtime = Path(sys.argv[1])
site = Path(sys.argv[2])

expected = {
    "anyio": ("4.16.0", "MIT"),
    "click": ("8.5.1", "BSD-3-Clause"),
    "coloredlogs": ("15.0.1", "MIT"),
    "filelock": ("4.6.1", "MIT"),
    "flatbuffers": ("26.12.11", "Apache-2.0"),
    "fsspec": ("2026.9.0", "BSD-3-Clause"),
    "h11": ("0.16.0", "MIT"),
    "hf-xet": ("1.8.2", "Apache-2.0"),
    "httpcore2": ("2.18.1", "BSD-3-Clause"),
    "httpx2": ("2.18.1", "BSD-3-Clause"),
    "huggingface-hub": ("2.8.0", "Apache-2.0"),
    "humanfriendly": ("10.1", "MIT"),
    "idna": ("3.22", "BSD-3-Clause"),
    "mpmath": ("1.3.0", "BSD-3-Clause"),
    "numpy": ("2.5.5", "BSD-3-Clause AND 0BSD AND MIT AND Zlib AND CC0-1.0"),
    "onnxruntime": ("1.23.2", "MIT"),
    "packaging": ("26.4", "Apache-2.0 OR BSD-2-Clause"),
    "protobuf": ("7.37.0", "BSD-3-Clause"),
    "pyyaml": ("6.0.5", "MIT"),
    "sea-g2p": ("0.11.0", "Apache-2.0"),
    "sympy": ("1.14.0", "BSD-3-Clause"),
    "tokenizers": ("1.0.0", "Apache-2.0"),
    "tqdm": ("4.70.2", "MPL-2.0 AND MIT"),
    "truststore": ("0.10.5", "MIT"),
    "typing-extensions": ("4.16.0", "PSF-2.0"),
    "vieneu": ("3.8.7", "Apache-2.0"),
}
forbidden = re.compile(r"(?i)(?:\bAGPL\b|\bLGPL\b|\bGPL\b|GNU (?:AFFERO |LESSER )?GENERAL PUBLIC LICENSE)")


def canon(name):
    return re.sub(r"[-_.]+", "-", name).lower()


def parse_headers(path):
    text = path.read_text(encoding="utf-8", errors="replace")
    headers = {}
    for line in text.splitlines():
        if not line:
            break
        if ":" in line and not line.startswith((" ", "\t")):
            key, value = line.split(":", 1)
            headers.setdefault(key.strip().lower(), []).append(value.strip())
    return headers, text


installed = {}
for dist in sorted(site.glob("*.dist-info")):
    meta = dist / "METADATA"
    if not meta.is_file():
        continue
    headers, _ = parse_headers(meta)
    name = canon((headers.get("name") or [dist.name])[0])
    version = (headers.get("version") or [""])[0]
    if name in installed:
        raise SystemExit(f"duplicate installed distribution: {name}")
    installed[name] = (dist, headers, version)

if set(installed) != set(expected):
    raise SystemExit(
        f"installed distribution set differs from pinned allowlist: "
        f"extra={sorted(set(installed) - set(expected))} missing={sorted(set(expected) - set(installed))}"
    )

sbom_licenses = set()
sbom_count = 0


def scan_license(value, where):
    if isinstance(value, dict):
        for key in ("expression", "id", "name"):
            if isinstance(value.get(key), str):
                scan_license(value[key], where)
        return
    if isinstance(value, list):
        for item in value:
            scan_license(item, where)
        return
    if isinstance(value, str):
        if forbidden.search(value):
            raise SystemExit(f"GPL/LGPL/AGPL license found in SBOM {where}: {value}")
        sbom_licenses.add(value)


for sbom in sorted(site.glob("*.dist-info/sboms/*.json")):
    try:
        data = json.loads(sbom.read_text(encoding="utf-8"))
    except Exception as exc:
        raise SystemExit(f"cannot parse SBOM {sbom}: {exc}")
    sbom_count += 1
    for component in data.get("components", []):
        for lic in component.get("licenses", []):
            scan_license(lic, sbom.name)
    meta_component = data.get("metadata", {}).get("component", {})
    for lic in meta_component.get("licenses", []):
        scan_license(lic, sbom.name)

# GPL-family text in carried license notices can be a non-dependency disclaimer,
# a compatibility table or an excused runtime notice. Review every such file and
# fail on any unreviewed mention; also prove no eSpeak or GCC runtime binary is staged.
reviewed_copyleft_mentions = {
    "numpy-2.5.5.dist-info/licenses/LICENSE.txt": "GCC runtime libgfortran notice (GPL-3.0-or-later WITH GCC-exception-3.1) for non-bundled OpenBLAS; this arm64 wheel links Accelerate and ships no libgfortran/OpenBLAS binary",
    "onnxruntime/ThirdPartyNotices.txt": "MPL-2.0 Secondary License definition names GPL/LGPL/AGPL; no GPL-licensed component is listed",
    "typing_extensions-4.16.0.dist-info/licenses/LICENSE": "PSF license history table mentions GPL-compatible releases; the package is PSF-2.0",
    "Licenses/CPython-LICENSE.txt": "PSF license history mentions GPL-compatible releases and a Python 1.6.1 clause; CPython is PSF-2.0",
}
notice_files = []
for path in sorted(site.rglob("*")):
    if not path.is_file() or path.stat().st_size > 5_000_000:
        continue
    lname = path.name.lower()
    if any(key in lname for key in ("licen", "copying", "notice", "authors")):
        notice_files.append((path, str(path.relative_to(site))))
for path in sorted((runtime / "Licenses").glob("*")):
    if path.is_file() and any(key in path.name.lower() for key in ("licen", "copying", "notice", "authors")):
        notice_files.append((path, "Licenses/" + path.name))
license_text_hits = []
for path, label in notice_files:
    text = path.read_text(encoding="utf-8", errors="replace")
    if forbidden.search(text):
        license_text_hits.append(label)
unexpected_hits = sorted(set(license_text_hits) - set(reviewed_copyleft_mentions))
if unexpected_hits:
    raise SystemExit("unreviewed GPL/LGPL/AGPL text in carried license files: " + ", ".join(unexpected_hits))
for path in sorted(site.rglob("*")):
    lname = path.name.lower()
    if any(token in lname for token in ("espeak", "libgfortran", "openblas")):
        raise SystemExit(f"unexpected bundled runtime file: {path.relative_to(site)}")

rows = []
for name in sorted(expected):
    want_version, allowed = expected[name]
    dist, headers, version = installed[name]
    if version != want_version:
        raise SystemExit(f"{name} version {version} != pinned {want_version}")
    if forbidden.search(allowed):
        raise SystemExit(f"pinned allowlist marks forbidden license for {name}: {allowed}")
    declared = (
        (headers.get("license-expression") or [""])[0]
        or (headers.get("license") or [""])[0]
        or "; ".join(headers.get("classifier", []))
    )
    if name == "tokenizers":
        declared = ""
        for sbom in sorted((dist / "sboms").glob("*.json")):
            data = json.loads(sbom.read_text(encoding="utf-8"))
            root_component = data.get("metadata", {}).get("component", {})
            candidates = [root_component, *root_component.get("components", []), *data.get("components", [])]
            for component in candidates:
                lic = component.get("licenses") or []
                if component.get("name") == "tokenizers" and lic and isinstance(lic[0], dict) and lic[0].get("expression"):
                    declared = lic[0]["expression"]
                    break
            if declared:
                break
        if declared != "Apache-2.0":
            raise SystemExit(f"tokenizers SBOM license {declared!r} != Apache-2.0")
    if forbidden.search(declared):
        raise SystemExit(f"forbidden license metadata for {name}: {declared}")
    if name == "onnxruntime":
        third = site / "onnxruntime" / "ThirdPartyNotices.txt"
        if not third.is_file():
            raise SystemExit("onnxruntime ThirdPartyNotices.txt missing")
    license_files = []
    for candidate in [dist / "licenses", dist / "LICENSE", dist / "LICENSE.txt", dist / "LICENCE"]:
        if candidate.is_dir():
            for f in sorted(p for p in candidate.rglob("*") if p.is_file()):
                license_files.append(str(f.relative_to(site)))
        elif candidate.is_file():
            license_files.append(str(candidate.relative_to(site)))
    if name == "onnxruntime":
        for extra in (site / "onnxruntime" / "LICENSE", site / "onnxruntime" / "ThirdPartyNotices.txt"):
            if extra.is_file():
                license_files.append(str(extra.relative_to(site)))
    if name == "tokenizers":
        license_files.append("Licenses/tokenizers-LICENSE.txt")
    if name == "vieneu":
        for extra in ("vieneu-3.8.7.dist-info/licenses/LICENSE", "vieneu-3.8.7.dist-info/licenses/NOTICE"):
            if extra not in license_files:
                license_files.append(extra)
    rows.append((name, version, declared or "(not declared; reviewed)", allowed, len(license_files)))

audit = [
    "CamStudio voice runtime license audit (CPython 3.12.16 arm64, torch-free)",
    "Source pins: Licenses/python-arm64.lock, Licenses/requirements-arm64.lock, Licenses/wheelhouse-arm64.tsv",
    "CPython: PSF-2.0 and bundled permissive notices in Licenses/CPython-LICENSE.txt (python-build-standalone 20261215).",
    "Model: VieNeu-TTS-v3-Turbo b5daee790bf7f94da74232259b4d8388dd2b80a7, Apache-2.0 (VieNeu-LICENSE.txt, VieNeu-NOTICE.txt).",
    "Codec: MOSS-Audio-Tokenizer-Nano-ONNX ceff0d0749bfb3fa2d61149794ec6feef0d1e1ae, Apache-2.0 (MOSS-Codec-MODEL-CARD.md).",
    "Phonemizer: sea-g2p 0.11.0, Apache-2.0; self-contained Rust core; no eSpeak dependency.",
    "Weak-copyleft/permissive third-party notices retained: MPL-2.0 (Eigen in onnxruntime/ThirdPartyNotices.txt; tqdm; SBOM components); JSON license (onnxruntime/ThirdPartyNotices.txt).",
    f"SBOM files reviewed: {sbom_count}",
    "SBOM license expressions: " + ", ".join(sorted(sbom_licenses)),
    f"License-file scan: {len(set(license_text_hits))} reviewed non-dependency mentions, 0 unreviewed",
]
for label in sorted(set(license_text_hits)):
    audit.append(f"  reviewed notice: {label} - {reviewed_copyleft_mentions[label]}")
audit += [
    "Bundled binary scan: no eSpeak/eSpeak-NG, libgfortran, or OpenBLAS file is staged.",
    "",
    "Distribution\tVersion\tDeclared metadata\tReviewed license\tLicense files",
]
for row in rows:
    audit.append(f"{row[0]}\t{row[1]}\t{row[2]}\t{row[3]}\t{row[4]}")
audit += [
    "",
    "RESULT: PASS - no GPL, LGPL, or AGPL dependency is shipped; metadata, SBOM, binary-name and license-file checks passed, and reviewed mentions are non-dependencies.",
]
(runtime / "Licenses" / "GPL-AUDIT.txt").write_text("\n".join(audit) + "\n", encoding="utf-8")

notice = [
    "# CamStudio voice runtime third-party notices",
    "",
    "This archive contains the pinned torch-free arm64 VieNeu v3 Turbo helper. It carries",
    "CPython 3.12.16, the 26 wheels pinned in `Licenses/requirements-arm64.lock` and",
    "`Licenses/wheelhouse-arm64.tsv`, `render.py`, and the notices below. Model weights",
    "and codec weights are NOT in this archive; the app downloads and verifies them",
    "separately under the pinned Apache-2.0 terms in `VoicePackManifest.swift`.",
    "",
    "## Runtime dependencies",
    "",
    "| Distribution | Version | License | License evidence in archive |",
    "|---|---:|---|---|",
]
for name, version, declared, allowed, _ in rows:
    evidence = "package metadata and license files in `site-packages` (`*.dist-info/licenses/` or `LICENSE`/`LICENCE`)"
    if name == "tokenizers":
        evidence = "`Licenses/tokenizers-LICENSE.txt` (canonical Apache-2.0 text; wheel omits LICENSE file; CycloneDX SBOM component `tokenizers` says Apache-2.0)"
    elif name == "vieneu":
        evidence = "`vieneu-3.8.7.dist-info/licenses/LICENSE` + `NOTICE`; upstream preset roster Apache-2.0"
    elif name == "sea-g2p":
        evidence = "`sea_g2p-0.11.0.dist-info/licenses/LICENSE`; self-contained Rust core, no eSpeak"
    elif name == "onnxruntime":
        evidence = "MIT `onnxruntime/LICENSE`; `onnxruntime/ThirdPartyNotices.txt` (includes MPL-2.0 Eigen and JSON license notices)"
    notice.append(f"| {name} | {version} | {allowed} | {evidence} |")
notice += [
    "",
    "## Model and codec terms (downloaded separately, not in this archive)",
    "",
    "- **VieNeu-TTS v3 Turbo** revision `b5daee790bf7f94da74232259b4d8388dd2b80a7`:",
    "  Apache-2.0. The upstream model card states the bundled preset voices",
    "  (`Adam`, `Xuân Vĩnh`, and the pinned roster in `voices_v3_turbo.json`) are",
    "  distributed under Apache-2.0 and generated audio may be used commercially.",
    "  Exact license/notice are carried as `Licenses/VieNeu-LICENSE.txt` and",
    "  `Licenses/VieNeu-NOTICE.txt`. The app pins every model file at this revision",
    "  in `VoicePackManifest.swift`; all are Apache-2.0 per that license and card.",
    "- **MOSS-Audio-Tokenizer-Nano-ONNX** revision `ceff0d0749bfb3fa2d61149794ec6feef0d1e1ae`:",
    "  Apache-2.0; model card carried as `Licenses/MOSS-Codec-MODEL-CARD.md`.",
    "- **Phonemizer**: `sea-g2p` 0.11.0 Apache-2.0 Rust core is bundled as",
    "  `sea_g2p_rs.abi3.so`. No eSpeak/eSpeak-NG library or binary is included.",
    "- **Weights**: no weight files are part of this runtime archive; no cloning",
    "  encoder, reference audio, Torch, or network installer is included.",
    "",
    "## MPL-2.0 source location: Eigen in ONNX Runtime 1.23.2",
    "",
    "The bundled ONNX Runtime 1.23.2 binaries (`onnxruntime/capi/onnxruntime_pybind11_state.so`",
    "and `onnxruntime/capi/libonnxruntime.1.23.2.dylib`) contain Eigen code under MPL-2.0",
    "(see `onnxruntime/ThirdPartyNotices.txt`). ONNX Runtime version 1.23.2 source is at",
    "https://github.com/microsoft/onnxruntime/tree/v1.23.2",
    "(commit a83fc4d58cb48eb68890dd689f94f28288cf2278). The MPL-2.0 Eigen-derived source",
    "file in that tag is `include/onnxruntime/core/platform/EigenNonBlockingThreadPool.h`;",
    "Eigen headers are included via `include/onnxruntime/core/common/eigen_common_wrapper.h`.",
    "ONNX Runtime fetches Eigen at `cmake/external/eigen.cmake` using the `eigen;` entry",
    "in `cmake/deps.txt`, pinning Eigen commit",
    "https://github.com/eigen-mirror/eigen/tree/1d8b82b0740839c0de7f1242a3585e3390ff5f33",
    "(archive: https://gitlab.com/libeigen/eigen/-/archive/3.4/eigen-3.4.zip). The",
    "corresponding Eigen MPL-2.0 source files at that commit include `Eigen/Core`,",
    "`Eigen/src/Core/`, and `unsupported/Eigen/CXX11/Tensor/`, with `COPYING.MPL2`.",
    "The matching ONNX Runtime source is available from the upstream GitHub URL above.",
    "",
    "## Audit and redistribution notes",
    "",
    "No GPL, LGPL, or AGPL dependency is shipped. Four carried license texts mention",
    "GPL terms only as non-dependency notices: CPython and typing-extensions are PSF",
    "licenses with GPL-compatibility history; `onnxruntime/ThirdPartyNotices.txt` has",
    "the MPL-2.0 Secondary License definition naming GPL/LGPL/AGPL; numpy's license",
    "carries the GCC runtime libgfortran notice (GPL-3.0-or-later WITH GCC-exception-3.1)",
    "for OpenBLAS builds, but this arm64 wheel links system Accelerate and ships no",
    "libgfortran or OpenBLAS binary. No eSpeak/eSpeak-NG package, library or data",
    "file is staged; sea-g2p uses its own bundled Rust core and data table.",
    "",
    "Generated by `scripts/build-voice-runtime.sh`; see `Licenses/GPL-AUDIT.txt` for the",
    "machine-readable audit result (PASS, no GPL/LGPL/AGPL dependency). Retain the",
    "existing license files in `lib/python3.12/site-packages/` and `Licenses/` when",
    "redistributing this runtime. The helper runs offline with `HF_HUB_OFFLINE=1`.",
    "`VoicePack.runtimeQualified` stays false until listening and release checks pass.",
]
(runtime / "Licenses" / "THIRD-PARTY-NOTICES.md").write_text("\n".join(notice) + "\n", encoding="utf-8")
print("VOICE_RUNTIME_LICENSE_AUDIT_OK", len(rows), "dists,", sbom_count, "SBOMs")
PY

note "thinning and signing runtime Mach-O files"
macho_list="$work/macho.list"
find "$runtime" -type f -exec sh -c '
    for f do
        if file -b "$f" | grep -q "Mach-O"; then printf "%s\n" "$f"; fi
    done
' sh {} + > "$macho_list"
[ -s "$macho_list" ] || fail "no runtime Mach-O files found"
while IFS= read -r f; do
    archs=$(lipo -archs "$f" 2>/dev/null) || fail "lipo failed: $f"
    if [ "$archs" != "arm64" ]; then
        case " $archs " in
            *" arm64 "*)
                mode=$(stat -f %Lp "$f")
                tmp="$f.arm64.$$"
                lipo -thin arm64 "$f" -output "$tmp" || fail "lipo thin failed: $f"
                chmod "$mode" "$tmp"
                mv "$tmp" "$f"
                ;;
            *) fail "Mach-O lacks arm64 slice: $f ($archs)" ;;
        esac
    fi
done < "$macho_list"

entitlements="$work/voice-runtime.entitlements.plist"
cat > "$entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>com.apple.security.cs.disable-library-validation</key><true/>
</dict></plist>
PLIST

# Sign all libraries/extensions first, executables last (inside-out).
while IFS= read -r f; do
    case "$f" in */bin/*) continue ;; esac
    codesign --force --sign "$identity" --options runtime --timestamp=none "$f" >/dev/null 2>&1 \
        || fail "codesign failed: $f"
done < "$macho_list"
while IFS= read -r f; do
    case "$f" in */bin/*) ;; *) continue ;; esac
    if [ "$f" = "$runtime/bin/python3.12" ]; then
        codesign --force --sign "$identity" --options runtime --timestamp=none \
            --identifier com.camstudio.voice-runtime --entitlements "$entitlements" "$f" >/dev/null 2>&1 \
            || fail "codesign failed: $f"
    else
        codesign --force --sign "$identity" --options runtime --timestamp=none "$f" >/dev/null 2>&1 \
            || fail "codesign failed: $f"
    fi
done < "$macho_list"

# Re-verify all signatures before sealing the manifest and archive.
while IFS= read -r f; do
    codesign --verify --strict "$f" >/dev/null 2>&1 || fail "codesign verify failed: $f"
    codesign -dvv "$f" 2>&1 | grep -q 'flags=.*runtime' || fail "missing hardened runtime: $f"
done < "$macho_list"
codesign -d --entitlements :- "$runtime/bin/python3.12" 2>/dev/null \
    | grep -q 'com.apple.security.cs.disable-library-validation' || fail "missing interpreter entitlement"
smoke_test "$runtime" "$work/smoke"

# Seal every runtime file except the manifest itself.
"$runtime/bin/python3.12" -I -B - "$runtime" > "$work/MANIFEST.sha256" <<'PY'
from pathlib import Path
import hashlib
import sys
root = Path(sys.argv[1])
paths = sorted(
    (p for p in root.rglob("*") if p.is_file() and p.relative_to(root).as_posix() != "MANIFEST.sha256"),
    key=lambda p: p.relative_to(root).as_posix(),
)
for path in paths:
    rel = "./" + path.relative_to(root).as_posix()
    print(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {rel}")
PY
mv "$work/MANIFEST.sha256" "$runtime/MANIFEST.sha256"

run_camkit "before archive"
verify_manifest "$runtime"

note "creating archive (reproducible)"
# Normalize permissions and timestamps so two clean builds yield identical bytes.
chmod 0755 "$stage_root" "$runtime"
find "$runtime" -type d -exec chmod 0755 {} +
find "$runtime" -type f | while IFS= read -r _f; do
    if [ -x "$_f" ]; then chmod 0755 "$_f"; else chmod 0644 "$_f"; fi
done
find "$runtime" ! -type d -exec touch -h -t "$archive_stamp" {} +
find "$runtime" -type d | LC_ALL=C sort -r | while IFS= read -r _d; do
    touch -t "$archive_stamp" "$_d"
done
[ "$(payload_digest "$runtime")" = "$voice_payload_sha" ] || fail "unsigned payload does not match its pin"
tmp_archive="$out/.$archive_name.$$"
tmp_tar="$out/.$archive_name.$$.tar"
rm -f "$tmp_archive" "$tmp_tar"
(
    cd "$stage_root"
    find voice-runtime -print | LC_ALL=C sort | \
        COPYFILE_DISABLE=1 tar --no-recursion --uid 0 --gid 0 --uname "" --gname "" \
            --no-xattrs --no-mac-metadata --no-acls --no-fflags \
            -cf "$tmp_tar" -T -
) || { rm -f "$tmp_tar" "$tmp_archive"; fail "tar failed"; }
gzip -n -c "$tmp_tar" > "$tmp_archive" || { rm -f "$tmp_tar" "$tmp_archive"; fail "gzip failed"; }
rm -f "$tmp_tar"
archive_sha=$(shasum -a 256 "$tmp_archive" | awk '{ print $1 }')
printf '%s  %s\n' "$archive_sha" "$archive_name" > "$sha_file.tmp.$$"
mv "$tmp_archive" "$archive"
mv "$sha_file.tmp.$$" "$sha_file"

run_camkit "after archive"
verify_archive
note "archive: $archive"
note "bytes: $(wc -c < "$archive" | tr -d '[:space:]')"
note "sha256: $archive_sha"
