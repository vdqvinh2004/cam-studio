#!/bin/sh
# Fetch the pinned FluidR3 GM 3.1 bank by exact HTTPS URL + SHA-256, carry
# Frank Wen's MIT notice, optionally derive a valid SF2 subset for selected GM
# programs, and publish a pack tar.gz + manifest + SHA-256 in build/.
# Archives are deterministic: sorted file list, uid/gid 0, empty owner names,
# fixed 0644/0755 modes, pinned mtime (SOURCE_DATE_EPOCH), no xattrs or
# AppleDouble, and gzip -n; the pinned full and subset archive hashes below are
# updated only after two clean builds in separate empty output dirs match.
#
# Usage:
#   sh scripts/fetch-music-pack.sh [--verify-only] [--subset PROGRAM[,PROGRAM...]]
#
# --subset accepts one or more 0-based GM programs (bank 0), e.g. --subset 0,32,48.
# The default pack is the exact full 148,398,306-byte FluidR3_GM.sf2.
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$script_dir/.." && pwd)
cd "$root"

usage() {
    printf >&2 'Usage: %s [--verify-only] [--subset PROGRAM[,PROGRAM...]]\n' "$0"
}

verify_only=0
subset=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --verify-only) verify_only=1 ;;
        --subset)
            [ "$#" -ge 2 ] || { usage; exit 2; }
            subset=$2; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage; exit 2 ;;
    esac
    shift
done

source_url=https://sources.debian.org/data/main/f/fluid-soundfont/3.1-5.3/FluidR3_GM.sf2
source_bytes=148398306
source_sha=74594e8f4250680adf590507a306655a299935343583256f3b722c48a1bc1cb0
notice_src="$root/Sources/StudioMedia/VoiceRuntime/COPYING.FluidR3"
notice_sha=2c32fec804c1a8e98975931a3f01f93e334854ac430fad0a1251086f729fd6d6

out=${MUSIC_PACK_OUT:-$root/build/music-pack}
case "$out" in /*) ;; *) out=$root/$out ;; esac
cache_dir="$out/cache"
bank_cache="$cache_dir/FluidR3_GM.sf2"
full_archive_name=camstudio-fluidr3-gm-pack.tar.gz
SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-1767225600}
archive_stamp=$(TZ=UTC date -u -r "$SOURCE_DATE_EPOCH" +%Y%m%d%H%M.%S)
subset_archive_name=camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz
subset_archive_bytes=14237704
subset_archive_sha=71ff7d7bdbc1678b5f8069bb1ca89262a064ff0b1b7a166c4ea4f11acd5057d2
full_archive_bytes=131822967
full_archive_sha=2d33ad556b82581530868cc3ecedc8ac3bbcc09d79ce935f99122982c7cf6c7e

fail() { printf >&2 'MUSIC_PACK_FAIL: %s\n' "$*"; exit 1; }
note() { printf 'MUSIC_PACK: %s\n' "$*"; }

# Owned temporary paths; EXIT always removes them, and signals clean up then exit non-zero.
part=""
tmp=""
verify_tmp=""
tmp_archive=""
tmp_tar=""
sha_tmp=""
cleanup() {
    trap - EXIT HUP INT TERM
    [ -z "${tmp:-}" ] || rm -rf "$tmp"
    [ -z "${verify_tmp:-}" ] || rm -rf "$verify_tmp"
    [ -z "${part:-}" ] || rm -f "$part"
    [ -z "${tmp_archive:-}" ] || rm -f "$tmp_archive"
    [ -z "${tmp_tar:-}" ] || rm -f "$tmp_tar"
    [ -z "${sha_tmp:-}" ] || rm -f "$sha_tmp"
}
on_exit() {
    _status=$?
    cleanup
    exit "$_status"
}
on_signal() { # name code
    printf >&2 'MUSIC_PACK_FAIL: interrupted by %s\n' "$1"
    cleanup
    exit "$2"
}
trap on_exit EXIT
trap 'on_signal INT 130' INT
trap 'on_signal TERM 143' TERM
trap 'on_signal HUP 129' HUP

command -v python3 >/dev/null 2>&1 || fail "python3 is required for manifest/SF2 checks"
python_bin=$(command -v python3)

verify_pin() { # path bytes sha256
    [ -f "$1" ] && [ ! -L "$1" ] || return 1
    [ "$(wc -c < "$1" | tr -d '[:space:]')" = "$2" ] || return 1
    digest=$(shasum -a 256 < "$1") || return 1
    [ "${digest%% *}" = "$3" ]
}

normalize_programs() {
    "$python_bin" - "$1" <<'PY'
import sys
raw = sys.argv[1]
parts = raw.split(",")
programs = []
for part in parts:
    if not part.isdigit():
        raise SystemExit(f"invalid GM program: {part!r}")
    program = int(part)
    if not 0 <= program <= 127:
        raise SystemExit(f"GM program out of range: {program}")
    if program not in programs:
        programs.append(program)
if not programs:
    raise SystemExit("empty GM program list")
print(",".join(str(x) for x in sorted(programs)))
PY
}

if [ -n "$subset" ]; then
    subset=$(normalize_programs "$subset") || fail "invalid --subset programs"
    programs_key=$(printf '%s' "$subset" | tr ',' '-')
    archive_name="camstudio-fluidr3-gm-subset-$programs_key.tar.gz"
else
    archive_name=$full_archive_name
fi
archive="$out/$archive_name"
sha_file="$archive.sha256"
pack_dir_name=FluidR3-GM-pack

fetch_bank() {
    [ -f "$notice_src" ] && [ ! -L "$notice_src" ] || fail "missing MIT notice: $notice_src"
    [ "$(shasum -a 256 < "$notice_src" | awk '{ print $1 }')" = "$notice_sha" ] \
        || fail "COPYING.FluidR3 does not match pinned MIT notice"
    if [ -e "$bank_cache" ]; then
        verify_pin "$bank_cache" "$source_bytes" "$source_sha" || fail "cached FluidR3 bank does not match pin"
        return 0
    fi
    mkdir -p "$cache_dir"
    part="$bank_cache.part.$$"
    rm -f "$part"
    note "fetching pinned FluidR3 GM 3.1 bank"
    curl --fail --silent --show-error --location --max-redirs 2 \
        --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 900 \
        --max-filesize "$((source_bytes + 65536))" --output "$part" "$source_url" \
        || { rm -f "$part"; fail "download failed: $source_url"; }
    if ! verify_pin "$part" "$source_bytes" "$source_sha"; then
        rm -f "$part"
        fail "downloaded FluidR3 GM did not match the pin"
    fi
    mv "$part" "$bank_cache"
    part=""
}

verify_internal_manifest() { # pack-root
    _root=$1
    [ -f "$_root/MANIFEST.sha256" ] && [ ! -L "$_root/MANIFEST.sha256" ] || fail "missing pack MANIFEST.sha256"
    (
        cd "$_root"
        shasum -a 256 -c MANIFEST.sha256 >/dev/null
    ) || fail "pack file manifest mismatch"
    _actual=$(cd "$_root" && find . -type f ! -name MANIFEST.sha256 -print | LC_ALL=C sort)
    _listed=$(sed 's/^[^ ]*  //' "$_root/MANIFEST.sha256" | LC_ALL=C sort)
    [ "$_actual" = "$_listed" ] || fail "pack file list differs from manifest"
}

verify_pack_contents() { # pack-root [expected-subset-csv]
    _root=$1
    _expected_subset=${2:-}
    [ -f "$_root/FluidR3_GM.sf2" ] && [ ! -L "$_root/FluidR3_GM.sf2" ] || fail "missing FluidR3_GM.sf2"
    [ -f "$_root/COPYING.FluidR3" ] && [ ! -L "$_root/COPYING.FluidR3" ] || fail "missing COPYING.FluidR3"
    [ -f "$_root/manifest.json" ] && [ ! -L "$_root/manifest.json" ] || fail "missing manifest.json"
    cmp -s "$notice_src" "$_root/COPYING.FluidR3" || fail "COPYING.FluidR3 differs from pinned MIT notice"
    "$python_bin" - "$_root" "$source_url" "$source_bytes" "$source_sha" "$notice_sha" "$_expected_subset" <<'PY'
import hashlib
import json
from pathlib import Path
import struct
import sys

root = Path(sys.argv[1])
source_url = sys.argv[2]
source_bytes = int(sys.argv[3])
source_sha = sys.argv[4]
notice_sha = sys.argv[5]
expected_subset = sys.argv[6]

manifest = json.loads((root / "manifest.json").read_text(encoding="utf-8"))
sf2 = root / "FluidR3_GM.sf2"
data = sf2.read_bytes()
actual_sha = hashlib.sha256(data).hexdigest()

if manifest.get("format") != 1 or manifest.get("name") != "FluidR3 GM 3.1":
    raise SystemExit("unexpected manifest identity")
if manifest.get("source") != {"url": source_url, "bytes": source_bytes, "sha256": source_sha}:
    raise SystemExit("manifest source pins differ")
if manifest.get("license") != "MIT" or manifest.get("notice") != "COPYING.FluidR3":
    raise SystemExit("manifest notice terms differ")
if hashlib.sha256((root / "COPYING.FluidR3").read_bytes()).hexdigest() != notice_sha:
    raise SystemExit("notice hash differs")
pack = manifest.get("pack", {})
if pack.get("file") != "FluidR3_GM.sf2" or pack.get("bytes") != len(data) or pack.get("sha256") != actual_sha:
    raise SystemExit("manifest pack bytes/hash differ")
is_subset = pack.get("subset")
programs = pack.get("programs")
if is_subset:
    if not isinstance(programs, list) or not programs or not all(isinstance(p, int) and 0 <= p <= 127 for p in programs):
        raise SystemExit("invalid subset program list")
    if expected_subset:
        want = [int(x) for x in expected_subset.split(",")]
        if programs != want:
            raise SystemExit("subset programs differ from requested --subset")
    if actual_sha == source_sha or len(data) >= source_bytes:
        raise SystemExit("subset unexpectedly equals full bank")
else:
    if expected_subset:
        raise SystemExit("verify requested subset but manifest is full bank")
    if actual_sha != source_sha or len(data) != source_bytes:
        raise SystemExit("full pack does not match pinned FluidR3 bytes/hash")

if data[:4] != b"RIFF" or data[8:12] != b"sfbk" or struct.unpack_from("<I", data, 4)[0] != len(data) - 8:
    raise SystemExit("invalid RIFF/sfbk header")

def chunks(start, end):
    pos = start
    out = []
    while pos < end:
        if pos + 8 > end:
            raise SystemExit("truncated SF2 chunk")
        tag = data[pos:pos+4]
        size = struct.unpack_from("<I", data, pos + 4)[0]
        if size > end - (pos + 8):
            raise SystemExit("oversized SF2 chunk")
        out.append((tag, data[pos+8:pos+8+size]))
        pos += 8 + size + (size & 1)
    if pos != end:
        raise SystemExit("trailing SF2 bytes")
    return out

top = chunks(12, len(data))
pdta = None
sdta = None
for tag, body in top:
    if tag == b"LIST" and body[:4] == b"pdta":
        pdta = body[4:]
    elif tag == b"LIST" and body[:4] == b"sdta":
        sdta = body[4:]
if pdta is None or sdta is None:
    raise SystemExit("missing SF2 lists")

def parse_sub(body):
    pos = 0
    out = {}
    while pos < len(body):
        if pos + 8 > len(body):
            raise SystemExit("truncated subchunk")
        tag = body[pos:pos+4]
        size = struct.unpack_from("<I", body, pos + 4)[0]
        if size > len(body) - (pos + 8):
            raise SystemExit("oversized subchunk")
        out[tag] = body[pos+8:pos+8+size]
        pos += 8 + size + (size & 1)
    if pos != len(body):
        raise SystemExit("subchunk align error")
    return out

sd = parse_sub(sdta)
pd = parse_sub(pdta)
if b"smpl" not in sd or b"shdr" not in pd or b"phdr" not in pd:
    raise SystemExit("missing required SF2 chunks")
smpl = sd[b"smpl"]
smpl_frames = len(smpl) // 2
if smpl_frames < 47 or smpl[-92:] != b"\x00" * 92:
    raise SystemExit("SF2 smpl chunk lacks the required 46 zero-padding frames")
if b"sm24" in sd and (len(sd[b"sm24"]) != smpl_frames or sd[b"sm24"][-46:] != b"\x00" * 46):
    raise SystemExit("SF2 sm24 chunk lacks matching zero padding")
for tag, rec in ((b"pbag", 4), (b"pmod", 10), (b"pgen", 4), (b"inst", 22),
                 (b"ibag", 4), (b"imod", 10), (b"igen", 4)):
    if tag not in pd or len(pd[tag]) % rec or len(pd[tag]) < rec:
        raise SystemExit(f"missing or malformed SF2 chunk {tag!r}")
shdr = pd[b"shdr"]
if len(shdr) % 46 or len(shdr) < 92:
    raise SystemExit("bad shdr size")
sample_count = len(shdr) // 46 - 1
if sample_count < 1:
    raise SystemExit("no SF2 samples")
for i in range(sample_count):
    raw = shdr[i*46:(i+1)*46]
    start, end, loop_start, loop_end = struct.unpack_from("<IIII", raw, 20)
    if not (0 <= start <= loop_start <= loop_end <= end <= smpl_frames - 46):
        raise SystemExit(f"invalid sample bounds at {i}")
    link = struct.unpack_from("<H", raw, 42)[0]
    if link != 0 and link >= sample_count:
        raise SystemExit(f"invalid sample link at {i}")

phdr = pd[b"phdr"]
if len(phdr) % 38 or len(phdr) < 76:
    raise SystemExit("bad phdr size")
preset_count = len(phdr) // 38 - 1
presets = []
for i in range(preset_count):
    raw = phdr[i*38:(i+1)*38]
    program, bank, bag = struct.unpack_from("<HHH", raw, 20)
    name = raw[:20].split(b"\0", 1)[0].decode("latin1")
    presets.append({"program": program, "bank": bank, "name": name})
inst_count = len(pd[b"inst"]) // 22 - 1
pbag_count = len(pd[b"pbag"]) // 4
pgen_count = len(pd[b"pgen"]) // 4
ibag_count = len(pd[b"ibag"]) // 4
igen_count = len(pd[b"igen"]) // 4
if any(struct.unpack_from("<HH", pd[b"pbag"], j * 4)[0] > pgen_count or
       struct.unpack_from("<HH", pd[b"pbag"], j * 4)[1] > len(pd[b"pmod"]) // 10
       for j in range(pbag_count)):
    raise SystemExit("preset bag index out of range")
if any(struct.unpack_from("<HH", pd[b"ibag"], j * 4)[0] > igen_count or
       struct.unpack_from("<HH", pd[b"ibag"], j * 4)[1] > len(pd[b"imod"]) // 10
       for j in range(ibag_count)):
    raise SystemExit("instrument bag index out of range")
for j in range(pgen_count):
    oper, amount = struct.unpack_from("<HH", pd[b"pgen"], j * 4)
    if oper == 41 and amount >= inst_count:
        raise SystemExit(f"invalid preset instrument reference {amount}")
for j in range(igen_count):
    oper, amount = struct.unpack_from("<HH", pd[b"igen"], j * 4)
    if oper in (53, 57) and amount >= sample_count:
        raise SystemExit(f"invalid instrument sample reference {amount}")

if is_subset:
    got = [p for p in presets if p["bank"] == 0 and p["program"] in programs]
    got.sort(key=lambda p: p["program"])
    if len(got) != len(programs) or sorted(p["program"] for p in got) != programs:
        raise SystemExit("subset does not contain exactly requested GM programs")
    if any(p["bank"] != 0 for p in presets):
        raise SystemExit("subset contains non-melodic bank preset")
    named = pack.get("presets")
    if not isinstance(named, list) or len(named) != len(programs):
        raise SystemExit("subset preset names missing")
    for entry, preset in zip(named, got):
        if entry != {"program": preset["program"], "bank": 0, "name": preset["name"]}:
            raise SystemExit("subset preset name/manifest mismatch")
print("MUSIC_PACK_CONTENT_OK", "subset=" + (",".join(map(str, programs)) if is_subset else "full"),
      "bytes=" + str(len(data)), "presets=" + str(len(presets)), "samples=" + str(sample_count))
PY
}

verify_archive() { # expected-subset-csv
    _expected_subset=$1
    [ -f "$archive" ] && [ ! -L "$archive" ] || fail "missing pack archive: $archive"
    [ -f "$sha_file" ] && [ ! -L "$sha_file" ] || fail "missing pack SHA-256 manifest: $sha_file"
    [ "$(wc -l < "$sha_file" | tr -d '[:space:]')" = "1" ] || fail "pack SHA-256 manifest must have one line"
    _expected_sha=$(awk 'NF == 2 { print $1 }' "$sha_file")
    _expected_name=$(awk 'NF == 2 { print $2 }' "$sha_file")
    [ "$_expected_name" = "$archive_name" ] || fail "pack SHA-256 manifest names wrong archive"
    _actual=$(shasum -a 256 < "$archive")
    [ "${_actual%% *}" = "$_expected_sha" ] || fail "pack archive SHA-256 mismatch"

    _v=$(mktemp -d "${TMPDIR:-/tmp}/camstudio-music-verify.XXXXXXXX") || fail "cannot create verify directory"
    verify_tmp=$_v
    if ! (
        tar -xzf "$archive" -C "$_v" || exit 1
        _top=$(cd "$_v" && find . -mindepth 1 -maxdepth 1 -print)
        [ "$_top" = "./$pack_dir_name" ] || { echo "unexpected pack top level: $_top" >&2; exit 1; }
        _p="$_v/$pack_dir_name"
        verify_internal_manifest "$_p"
        verify_pack_contents "$_p" "$_expected_subset"
    ); then
        rm -rf "$_v"
        fail "pack archive verification failed"
    fi
    rm -rf "$_v"
}

if [ "$verify_only" = 1 ]; then
    verify_archive "$subset"
    note "verified pack archive: $archive"
    note "sha256: $(awk '{ print $1 }' "$sha_file")"
    exit 0
fi

mkdir -p "$out"
fetch_bank
note "verified pinned FluidR3 GM bank ($source_bytes bytes, $source_sha)"

tmp=$(mktemp -d "$out/.work.XXXXXXXX") || fail "cannot create work directory"
pack_root="$tmp/root/$pack_dir_name"
mkdir -p "$pack_root"
cp "$bank_cache" "$pack_root/FluidR3_GM.sf2"
cp "$notice_src" "$pack_root/COPYING.FluidR3"

if [ -n "$subset" ]; then
    note "deriving SF2 subset for GM programs $subset"
    "$python_bin" - "$bank_cache" "$pack_root/FluidR3_GM.sf2" "$subset" <<'PY'
import struct
import sys
from pathlib import Path

source = Path(sys.argv[1]).read_bytes()
dest = Path(sys.argv[2])
programs = [int(x) for x in sys.argv[3].split(",")]


def parse_chunks(data, start, end):
    pos = start
    out = []
    while pos < end:
        if pos + 8 > end:
            raise SystemExit("truncated SF2 chunk")
        tag = data[pos:pos+4]
        size = struct.unpack_from("<I", data, pos + 4)[0]
        if size > end - (pos + 8):
            raise SystemExit("oversized SF2 chunk")
        out.append((tag, data[pos+8:pos+8+size]))
        pos += 8 + size + (size & 1)
    if pos != end:
        raise SystemExit("SF2 chunk alignment error")
    return out


def make_chunk(tag, body):
    return tag + struct.pack("<I", len(body)) + body + (b"\x00" if len(body) & 1 else b"")


def parse_sub(body):
    pos = 0
    out = []
    while pos < len(body):
        if pos + 8 > len(body):
            raise SystemExit("truncated pdta/sdta subchunk")
        tag = body[pos:pos+4]
        size = struct.unpack_from("<I", body, pos + 4)[0]
        if size > len(body) - (pos + 8):
            raise SystemExit("oversized pdta/sdta subchunk")
        out.append((tag, body[pos+8:pos+8+size]))
        pos += 8 + size + (size & 1)
    if pos != len(body):
        raise SystemExit("subchunk alignment error")
    return out


if source[:4] != b"RIFF" or source[8:12] != b"sfbk":
    raise SystemExit("not an SF2 RIFF/sfbk file")
riff_size = struct.unpack_from("<I", source, 4)[0]
if riff_size + 8 != len(source):
    raise SystemExit("unexpected SF2 RIFF size")
top = parse_chunks(source, 12, len(source))
info_body = sdta_body = pdta_body = None
for tag, body in top:
    if tag != b"LIST":
        raise SystemExit("unexpected top-level SF2 chunk")
    form = body[:4]
    if form == b"INFO":
        info_body = body[4:]
    elif form == b"sdta":
        sdta_body = body[4:]
    elif form == b"pdta":
        pdta_body = body[4:]
    else:
        raise SystemExit(f"unexpected SF2 list {form!r}")
if info_body is None or sdta_body is None or pdta_body is None:
    raise SystemExit("missing SF2 INFO/sdta/pdta list")

sd = {}
for tag, body in parse_sub(sdta_body):
    sd[tag] = body
if b"smpl" not in sd:
    raise SystemExit("missing smpl chunk")
smpl = sd[b"smpl"]
sm24 = sd.get(b"sm24")
if len(smpl) % 2:
    raise SystemExit("odd smpl length")
total_frames = len(smpl) // 2
if sm24 is not None and len(sm24) != total_frames:
    raise SystemExit("sm24 length does not match smpl")

pd = {}
for tag, body in parse_sub(pdta_body):
    if tag in pd:
        raise SystemExit(f"duplicate pdta chunk {tag!r}")
    pd[tag] = body
required = [b"phdr", b"pbag", b"pmod", b"pgen", b"inst", b"ibag", b"imod", b"igen", b"shdr"]
if any(tag not in pd for tag in required):
    raise SystemExit("missing pdta chunk")
if any(not tag in required for tag, _ in parse_sub(pdta_body)):
    raise SystemExit("unexpected pdta chunk")

phdr, pbag, pmod, pgen = pd[b"phdr"], pd[b"pbag"], pd[b"pmod"], pd[b"pgen"]
inst, ibag, imod, igen, shdr = pd[b"inst"], pd[b"ibag"], pd[b"imod"], pd[b"igen"], pd[b"shdr"]
for name, body, rec in [
    ("phdr", phdr, 38), ("pbag", pbag, 4), ("pmod", pmod, 10), ("pgen", pgen, 4),
    ("inst", inst, 22), ("ibag", ibag, 4), ("imod", imod, 10), ("igen", igen, 4), ("shdr", shdr, 46),
]:
    if len(body) % rec or len(body) < rec:
        raise SystemExit(f"bad {name} size")
if any(pmod):
    raise SystemExit("unexpected preset modulators in this FluidR3 bank (not handled)")

preset_count = len(phdr) // 38
inst_count = len(inst) // 22
sample_count = len(shdr) // 46
if preset_count < 2 or inst_count < 2 or sample_count < 2:
    raise SystemExit("missing SF2 terminal records")
if phdr[-38:-18].split(b"\0", 1)[0] != b"EOP" or inst[-22:-2].split(b"\0", 1)[0] != b"EOI" \
        or shdr[-46:-26].split(b"\0", 1)[0] != b"EOS":
    raise SystemExit("unexpected SF2 terminal records")

pbag_count = len(pbag) // 4
pgen_count = len(pgen) // 4
ibag_count = len(ibag) // 4
igen_count = len(igen) // 4
imod_count = len(imod) // 10


def u16(body, off=0):
    return struct.unpack_from("<H", body, off)[0]


def pbag_entry(i):
    if i >= pbag_count:
        raise SystemExit("pbag index out of range")
    return struct.unpack_from("<HH", pbag, i * 4)


def ibag_entry(i):
    if i >= ibag_count:
        raise SystemExit("ibag index out of range")
    return struct.unpack_from("<HH", ibag, i * 4)


wanted = set(programs)
selected = []
for i in range(preset_count - 1):
    raw = phdr[i * 38:(i + 1) * 38]
    program, bank, bag = struct.unpack_from("<HHH", raw, 20)
    if bank == 0 and program in wanted:
        name = raw[:20].split(b"\0", 1)[0].decode("latin1")
        next_bag = u16(phdr, (i + 1) * 38 + 24)
        selected.append((i, program, name, raw, bag, next_bag))
if sorted(x[1] for x in selected) != sorted(wanted):
    found = sorted(x[1] for x in selected)
    raise SystemExit(f"GM programs not found in bank 0: requested={sorted(wanted)} found={found}")
selected.sort(key=lambda x: x[0])

# Collect instrument references from selected preset zones.
old_inst_ids = set()
preset_records = []
for i, program, name, raw, bag_start, bag_end in selected:
    if not (0 <= bag_start < bag_end < pbag_count):
        raise SystemExit(f"bad preset bag range for {name}")
    gen_base = pbag_entry(bag_start)[0]
    gen_end = pbag_entry(bag_end)[0]
    mod_base = pbag_entry(bag_start)[1]
    mod_end = pbag_entry(bag_end)[1]
    if not (0 <= gen_base <= gen_end <= pgen_count) or not (0 <= mod_base <= mod_end <= imod_count):
        raise SystemExit("bad preset generator/modulator range")
    for g in range(gen_base, gen_end):
        oper, amount = struct.unpack_from("<HH", pgen, g * 4)
        if oper == 41:
            if amount >= inst_count - 1:
                raise SystemExit(f"invalid instrument reference {amount}")
            old_inst_ids.add(amount)
    preset_records.append({
        "raw": raw, "bag_start": bag_start, "bag_end": bag_end,
        "gen_base": gen_base, "gen_end": gen_end, "mod_base": mod_base, "mod_end": mod_end,
    })

# Collect instrument ranges and sample references.
inst_records = []
old_sample_ids = set()
for old_idx in sorted(old_inst_ids):
    raw = inst[old_idx * 22:(old_idx + 1) * 22]
    bag_start = u16(raw, 20)
    bag_end = u16(inst, (old_idx + 1) * 22 + 20)
    if not (0 <= bag_start < bag_end < ibag_count):
        raise SystemExit("bad instrument bag range")
    igen_base = ibag_entry(bag_start)[0]
    igen_end = ibag_entry(bag_end)[0]
    imod_base = ibag_entry(bag_start)[1]
    imod_end = ibag_entry(bag_end)[1]
    if not (0 <= igen_base <= igen_end <= igen_count) or not (0 <= imod_base <= imod_end <= imod_count):
        raise SystemExit("bad instrument generator/modulator range")
    for g in range(igen_base, igen_end):
        oper, amount = struct.unpack_from("<HH", igen, g * 4)
        if oper in (53, 57):
            if amount >= sample_count - 1:
                raise SystemExit(f"invalid sample reference {amount}")
            old_sample_ids.add(amount)
    inst_records.append({
        "raw": raw, "bag_start": bag_start, "bag_end": bag_end,
        "igen_base": igen_base, "igen_end": igen_end, "imod_base": imod_base, "imod_end": imod_end,
    })

# Include stereo link partners of selected samples.
sample_ids = set(old_sample_ids)
pending = list(sample_ids)
while pending:
    sid = pending.pop()
    if sid >= sample_count - 1:
        raise SystemExit("bad sample index")
    link = u16(shdr, sid * 46 + 42)
    if link != 0 and link < sample_count - 1 and link not in sample_ids:
        sample_ids.add(link)
        pending.append(link)
if not sample_ids:
    raise SystemExit("selected programs reference no samples")
sample_order = sorted(sample_ids)
sample_map = {old: new for new, old in enumerate(sample_order)}
inst_order = sorted(old_inst_ids)
inst_map = {old: new for new, old in enumerate(inst_order)}

new_pgen = bytearray()
new_pmod = bytearray()
new_pbag = bytearray()
new_phdr = bytearray()
for rec in preset_records:
    new_pgen_base = len(new_pgen) // 4
    new_pmod_base = len(new_pmod) // 10
    for g in range(rec["gen_base"], rec["gen_end"]):
        oper, amount = struct.unpack_from("<HH", pgen, g * 4)
        if oper == 41:
            amount = inst_map[amount]
        new_pgen += struct.pack("<HH", oper, amount)
    for m in range(rec["mod_base"], rec["mod_end"]):
        new_pmod += pmod[m * 10:(m + 1) * 10]
    new_pbag_start = len(new_pbag) // 4
    for j in range(rec["bag_start"], rec["bag_end"]):
        old_gen, old_mod = pbag_entry(j)
        new_pbag += struct.pack(
            "<HH",
            new_pgen_base + (old_gen - rec["gen_base"]),
            new_pmod_base + (old_mod - rec["mod_base"]),
        )
    new_raw = bytearray(rec["raw"])
    struct.pack_into("<H", new_raw, 24, new_pbag_start)
    new_phdr += new_raw
# Terminal pgen, pmod, pbag and EOP phdr.
new_pgen += b"\x00" * 4
new_pmod += b"\x00" * 10
terminal_gen = len(new_pgen) // 4 - 1
terminal_pmod = len(new_pmod) // 10 - 1
terminal_pbag = len(new_pbag) // 4
new_pbag += struct.pack("<HH", terminal_gen, terminal_pmod)
eop = bytearray(phdr[-38:])
struct.pack_into("<H", eop, 24, terminal_pbag)
new_phdr += eop

new_igen = bytearray()
new_imod = bytearray()
new_ibag = bytearray()
new_inst = bytearray()
for rec in inst_records:
    new_igen_base = len(new_igen) // 4
    new_imod_base = len(new_imod) // 10
    for g in range(rec["igen_base"], rec["igen_end"]):
        oper, amount = struct.unpack_from("<HH", igen, g * 4)
        if oper in (53, 57):
            amount = sample_map[amount]
        new_igen += struct.pack("<HH", oper, amount)
    for m in range(rec["imod_base"], rec["imod_end"]):
        new_imod += imod[m * 10:(m + 1) * 10]
    new_ibag_start = len(new_ibag) // 4
    for j in range(rec["bag_start"], rec["bag_end"]):
        old_gen, old_mod = ibag_entry(j)
        new_ibag += struct.pack(
            "<HH",
            new_igen_base + (old_gen - rec["igen_base"]),
            new_imod_base + (old_mod - rec["imod_base"]),
        )
    inst_raw = bytearray(rec["raw"])
    struct.pack_into("<H", inst_raw, 20, new_ibag_start)
    new_inst += inst_raw
new_igen += b"\x00" * 4
new_imod += b"\x00" * 10
terminal_igen = len(new_igen) // 4 - 1
terminal_imod = len(new_imod) // 10 - 1
terminal_ibag = len(new_ibag) // 4
new_ibag += struct.pack("<HH", terminal_igen, terminal_imod)
eoi = bytearray(inst[-22:])
struct.pack_into("<H", eoi, 20, terminal_ibag)
new_inst += eoi

new_smpl = bytearray()
new_sm24 = bytearray() if sm24 is not None else None
new_shdr = bytearray()
cursor = 0
for old_idx in sample_order:
    raw = shdr[old_idx * 46:(old_idx + 1) * 46]
    start, end, loop_start, loop_end = struct.unpack_from("<IIII", raw, 20)
    if not (0 <= start <= loop_start <= loop_end <= end <= total_frames - 46):
        raise SystemExit(f"bad sample range at {old_idx}")
    length = end - start
    if length <= 0:
        raise SystemExit(f"empty sample {old_idx}")
    new_start = cursor
    new_end = new_start + length
    new_loop_start = new_start + (loop_start - start)
    new_loop_end = new_start + (loop_end - start)
    new_smpl += smpl[start * 2:end * 2]
    if new_sm24 is not None:
        new_sm24 += sm24[start:end]
    cursor = new_end
    patched = bytearray(raw)
    struct.pack_into("<IIII", patched, 20, new_start, new_end, new_loop_start, new_loop_end)
    link = u16(raw, 42)
    if link != 0 and link in sample_map:
        struct.pack_into("<H", patched, 42, sample_map[link])
    new_shdr += patched
# SF2 requires 46 zero-valued sample frames at the end of smpl (and sm24).
new_smpl += b"\x00" * 92
if new_sm24 is not None:
    new_sm24 += b"\x00" * 46
new_shdr += shdr[-46:]

pdta_payload = (
    make_chunk(b"phdr", bytes(new_phdr))
    + make_chunk(b"pbag", bytes(new_pbag))
    + make_chunk(b"pmod", bytes(new_pmod))
    + make_chunk(b"pgen", bytes(new_pgen))
    + make_chunk(b"inst", bytes(new_inst))
    + make_chunk(b"ibag", bytes(new_ibag))
    + make_chunk(b"imod", bytes(new_imod))
    + make_chunk(b"igen", bytes(new_igen))
    + make_chunk(b"shdr", bytes(new_shdr))
)
sdta_payload = make_chunk(b"smpl", bytes(new_smpl))
if new_sm24 is not None:
    sdta_payload += make_chunk(b"sm24", bytes(new_sm24))
sfbk = (
    b"sfbk"
    + make_chunk(b"LIST", b"INFO" + info_body)
    + make_chunk(b"LIST", b"sdta" + sdta_payload)
    + make_chunk(b"LIST", b"pdta" + pdta_payload)
)
output = b"RIFF" + struct.pack("<I", len(sfbk)) + sfbk
dest.write_bytes(output)
print(f"SUBSET_OK bytes={len(output)} presets={len(selected)} instruments={len(inst_order)} samples={len(sample_order)}")
PY
    [ "$(wc -c < "$pack_root/FluidR3_GM.sf2" | tr -d '[:space:]')" -lt "$source_bytes" ] \
        || fail "subset SF2 was not smaller than source bank"
fi

"$python_bin" - "$pack_root" "$source_url" "$source_bytes" "$source_sha" "$notice_sha" "$subset" <<'PY'
import hashlib
import json
from pathlib import Path
import struct
import sys

root = Path(sys.argv[1])
source_url, source_bytes, source_sha, notice_sha, subset = (
    sys.argv[2], int(sys.argv[3]), sys.argv[4], sys.argv[5], sys.argv[6]
)
pack_file = root / "FluidR3_GM.sf2"
pack_bytes = pack_file.read_bytes()
pack_sha = hashlib.sha256(pack_bytes).hexdigest()
programs = [int(x) for x in subset.split(",")] if subset else None
presets = []
if programs is not None:
    data = pack_bytes
    def parse(body):
        out = {}
        pos = 0
        while pos < len(body):
            tag = body[pos:pos+4]
            size = struct.unpack_from("<I", body, pos + 4)[0]
            out[tag] = body[pos+8:pos+8+size]
            pos += 8 + size + (size & 1)
        return out
    pdta_body = None
    pos = 12
    while pos < len(data):
        tag = data[pos:pos+4]
        size = struct.unpack_from("<I", data, pos + 4)[0]
        body = data[pos+8:pos+8+size]
        if tag == b"LIST" and body[:4] == b"pdta":
            pdta_body = body[4:]
        pos += 8 + size + (size & 1)
    phdr = parse(pdta_body)[b"phdr"]
    for i in range(len(phdr) // 38 - 1):
        raw = phdr[i*38:(i+1)*38]
        program, bank, _ = struct.unpack_from("<HHH", raw, 20)
        name = raw[:20].split(b"\0", 1)[0].decode("latin1")
        if bank == 0 and program in programs:
            presets.append({"program": program, "bank": 0, "name": name})
    presets.sort(key=lambda p: p["program"])

manifest = {
    "format": 1,
    "name": "FluidR3 GM 3.1",
    "source": {"url": source_url, "bytes": source_bytes, "sha256": source_sha},
    "pack": {
        "file": "FluidR3_GM.sf2",
        "bytes": len(pack_bytes),
        "sha256": pack_sha,
        "subset": programs is not None,
        "programs": programs,
    },
    "license": "MIT",
    "notice": "COPYING.FluidR3",
    "noticeSha256": notice_sha,
    "rights": "Frank Wen, Copyright (c) 2000-2002, 2008; MIT notice retained verbatim.",
}
if presets:
    manifest["pack"]["presets"] = presets
(root / "manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
PY

(
    cd "$pack_root"
    find . -type f ! -name MANIFEST.sha256 -print | LC_ALL=C sort | while IFS= read -r _f; do
        shasum -a 256 "$_f"
    done
) > "$pack_root/MANIFEST.sha256"

verify_internal_manifest "$pack_root"
verify_pack_contents "$pack_root" "$subset"

note "creating pack archive (reproducible)"
# Normalize permissions and timestamps so two clean builds yield identical bytes.
chmod 0755 "$tmp/root" "$pack_root"
find "$pack_root" -type f -exec chmod 0644 {} +
find "$pack_root" ! -type d -exec touch -h -t "$archive_stamp" {} +
find "$pack_root" -type d | LC_ALL=C sort -r | while IFS= read -r _d; do
    touch -t "$archive_stamp" "$_d"
done
tmp_archive="$out/.$archive_name.$$"
tmp_tar="$out/.$archive_name.$$.tar"
rm -f "$tmp_archive" "$tmp_tar"
(
    cd "$tmp/root"
    find "$pack_dir_name" -print | LC_ALL=C sort | \
        COPYFILE_DISABLE=1 tar --no-recursion --uid 0 --gid 0 --uname "" --gname "" \
            --no-xattrs --no-mac-metadata --no-acls --no-fflags \
            -cf "$tmp_tar" -T -
) || { rm -f "$tmp_tar" "$tmp_archive"; fail "pack tar failed"; }
gzip -n -c "$tmp_tar" > "$tmp_archive" || { rm -f "$tmp_tar" "$tmp_archive"; fail "pack gzip failed"; }
rm -f "$tmp_tar"
archive_bytes=$(wc -c < "$tmp_archive" | tr -d '[:space:]')
archive_sha=$(shasum -a 256 "$tmp_archive" | awk '{ print $1 }')
case "$archive_name" in
    "$full_archive_name")
        [ "$archive_bytes" = "$full_archive_bytes" ] || { rm -f "$tmp_archive"; fail "$archive_name size does not match its pin"; }
        [ "$archive_sha" = "$full_archive_sha" ] || { rm -f "$tmp_archive"; fail "$archive_name SHA-256 does not match its pin"; }
        ;;
    "$subset_archive_name")
        [ "$archive_bytes" = "$subset_archive_bytes" ] || { rm -f "$tmp_archive"; fail "$archive_name size does not match its pin"; }
        [ "$archive_sha" = "$subset_archive_sha" ] || { rm -f "$tmp_archive"; fail "$archive_name SHA-256 does not match its pin"; }
        ;;
esac
sha_tmp="$sha_file.tmp.$$"
printf '%s  %s\n' "$archive_sha" "$archive_name" > "$sha_tmp"
mv "$tmp_archive" "$archive"
mv "$sha_tmp" "$sha_file"
sha_tmp=""
tmp_archive=""

verify_archive "$subset"
note "archive: $archive"
note "bytes: $(wc -c < "$archive" | tr -d '[:space:]')"
note "sha256: $archive_sha"
note "pack file: FluidR3_GM.sf2 ($(wc -c < "$pack_root/FluidR3_GM.sf2" | tr -d '[:space:]') bytes, $(shasum -a 256 "$pack_root/FluidR3_GM.sf2" | awk '{ print $1 }'))"
