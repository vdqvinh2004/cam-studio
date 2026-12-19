#!/usr/bin/env python3
"""Deterministic CamStudio SFX catalog generator and release verifier (spec 004 T024, OD-3).

Generates the four owner-approved cleared sound effects (closed tags transition, productIntro, claim,
closing) as 48 kHz stereo 16-bit PCM WAV sine tones using only the Python standard library. No downloads,
third-party samples, models or network calls are involved.

Usage:
  python3 scripts/generate-sfx-catalog.py            # write clips + manifest.json into Resources/SoundEffects
  python3 scripts/generate-sfx-catalog.py --verify DIR  # verify a source or app-bundle SoundEffects directory

The verifier fails closed on any unexpected/extra, symlinked, corrupted, unprovenanced or third-party asset.
"""
import hashlib
import json
import math
import struct
import sys
from pathlib import Path

SAMPLE_RATE = 48_000
CHANNELS = 2
SAMPLE_BITS = 16
BITRATE = SAMPLE_RATE * CHANNELS * SAMPLE_BITS // 8
FRAMES = 12_000  # 0.25 s, well under the 144,000-frame / 3 s cap
AMPLITUDE = 3000

LICENCE = "CamStudio repository license (see PROVENANCE.md)"
SOURCE = "CamStudio original tone synthesized by scripts/generate-sfx-catalog.py"
PROVENANCE = "Original CamStudio work, no third-party source"

SPECS = [
    {
        "id": "sfx-transition", "tag": "transition", "file": "transition.wav", "tone_hz": 330.0,
        "sha256": "72bc78c6bc9fd3bfdb54bf647c335ee34bb31152c33de1d5b785878594253c0a",
    },
    {
        "id": "sfx-product-intro", "tag": "productIntro", "file": "product-intro.wav", "tone_hz": 440.0,
        "sha256": "4312e4046d6e7d44daf383932cd120e7aab2fdbd56e7bf16a5ee242a3b3a5b47",
    },
    {
        "id": "sfx-claim", "tag": "claim", "file": "claim.wav", "tone_hz": 550.0,
        "sha256": "f11523b8ce83c153a90f3d5a91f65a8f314c9d7351769f9f9798a16410726cc8",
    },
    {
        "id": "sfx-closing", "tag": "closing", "file": "closing.wav", "tone_hz": 660.0,
        "sha256": "82e4ae36ff31977f10a8fe40a89b6c3693229b259321726e1dbf5be421e0f1e7",
    },
]
CLOSED_TAGS = [spec["tag"] for spec in SPECS]
ENTRY_KEYS = {"id", "tag", "file", "bytes", "sha256", "licence", "source", "provenance"}
PROVENANCE_FILE = "PROVENANCE.md"
MANIFEST_FILE = "manifest.json"
FORBIDDEN = ("http://", "https://", "kenney", "opengameart", "creative commons", "cc-by", "cc0",
             "freesound", "third-party pack", "third-party asset")


def fail(message: str) -> "NoReturn":
    print(f"SFX_CATALOG_FAIL: {message}", file=sys.stderr)
    raise SystemExit(1)


def wav_bytes(frequency: float) -> bytes:
    data = bytearray()
    for index in range(FRAMES):
        sample = int(AMPLITUDE * math.sin(2 * math.pi * frequency * index / SAMPLE_RATE))
        packed = struct.pack("<h", sample)
        data += packed + packed
    header = (
        b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVEfmt "
        + struct.pack("<IHHIIHH", 16, 1, CHANNELS, SAMPLE_RATE, BITRATE, CHANNELS * 2, SAMPLE_BITS)
        + b"data" + struct.pack("<I", len(data))
    )
    return header + bytes(data)


def expected_clips() -> dict[str, bytes]:
    result = {}
    for spec in SPECS:
        data = wav_bytes(spec["tone_hz"])
        digest = hashlib.sha256(data).hexdigest()
        if digest != spec["sha256"]:
            fail(f"deterministic generator drifted for {spec['file']}: {digest} != {spec['sha256']}")
        result[spec["file"]] = data
    return result


def expected_manifest() -> dict:
    clips = expected_clips()
    return {
        "version": 1,
        "entries": [
            {
                "id": spec["id"],
                "tag": spec["tag"],
                "file": spec["file"],
                "bytes": len(clips[spec["file"]]),
                "sha256": spec["sha256"],
                "licence": LICENCE,
                "source": SOURCE,
                "provenance": PROVENANCE,
            }
            for spec in SPECS
        ],
    }


def check_regular(path: Path, label: str) -> None:
    if path.is_symlink() or not path.is_file():
        fail(f"{label} must be a regular non-symlink file")


def verify_provenance(directory: Path) -> None:
    path = directory / PROVENANCE_FILE
    check_regular(path, PROVENANCE_FILE)
    try:
        text = path.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as error:
        fail(f"cannot read {PROVENANCE_FILE}: {error}")
    lower = text.lower()
    if "original camstudio work, no third-party source" not in lower:
        fail(f"{PROVENANCE_FILE} lacks the CamStudio original-work statement")
    if "license" not in lower and "licence" not in lower:
        fail(f"{PROVENANCE_FILE} lacks a licence statement")
    for forbidden in FORBIDDEN:
        if forbidden in lower:
            fail(f"{PROVENANCE_FILE} contains forbidden third-party/network marker {forbidden!r}")
    for name in [MANIFEST_FILE] + [spec["file"] for spec in SPECS]:
        rel = f"`Sources/CamStudio/Resources/SoundEffects/{name}`"
        if rel not in text:
            fail(f"{PROVENANCE_FILE} does not record {name}")


def verify_manifest(directory: Path) -> dict:
    path = directory / MANIFEST_FILE
    check_regular(path, MANIFEST_FILE)
    try:
        manifest = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        fail(f"malformed {MANIFEST_FILE}: {error}")
    if not isinstance(manifest, dict) or set(manifest.keys()) != {"version", "entries"}:
        fail(f"{MANIFEST_FILE} must contain exactly version and entries")
    if manifest["version"] != 1:
        fail(f"{MANIFEST_FILE} version must be 1")
    entries = manifest["entries"]
    if not isinstance(entries, list) or len(entries) != len(SPECS):
        fail(f"{MANIFEST_FILE} must contain exactly {len(SPECS)} entries")
    if [entry.get("tag") for entry in entries if isinstance(entry, dict)] != CLOSED_TAGS:
        fail(f"{MANIFEST_FILE} tags must be the closed set {CLOSED_TAGS}")
    expected = expected_manifest()["entries"]
    for actual, wanted in zip(entries, expected):
        if not isinstance(actual, dict) or set(actual.keys()) != ENTRY_KEYS:
            fail(f"{MANIFEST_FILE} entry has missing/unknown keys")
        for key in ENTRY_KEYS:
            if actual.get(key) != wanted[key]:
                fail(f"{MANIFEST_FILE} entry {wanted['id']} has invalid {key}")
        for key in ("licence", "source", "provenance"):
            text = actual[key].lower()
            for forbidden in FORBIDDEN:
                if forbidden in text:
                    fail(f"{MANIFEST_FILE} entry {wanted['id']} has forbidden marker {forbidden!r}")
    if len({entry["id"] for entry in entries}) != len(SPECS):
        fail(f"{MANIFEST_FILE} entry IDs must be unique")
    return manifest


def verify(directory: Path) -> None:
    if directory.is_symlink() or not directory.is_dir():
        fail(f"catalog directory {directory} must be a regular non-symlink directory")
    clips = expected_clips()
    allowed = {MANIFEST_FILE, PROVENANCE_FILE, *clips.keys()}
    actual = set()
    for child in directory.iterdir():
        if child.is_symlink():
            fail(f"unexpected symlink in catalog: {child.name}")
        if child.is_dir():
            fail(f"unexpected directory in catalog: {child.name}")
        actual.add(child.name)
    if actual != allowed:
        missing = sorted(allowed - actual)
        extra = sorted(actual - allowed)
        detail = []
        if missing:
            detail.append("missing " + ", ".join(missing))
        if extra:
            detail.append("unexpected " + ", ".join(extra))
        fail("catalog directory must contain exactly the approved files (" + "; ".join(detail) + ")")
    for spec in SPECS:
        path = directory / spec["file"]
        check_regular(path, spec["file"])
        data = path.read_bytes()
        if data != clips[spec["file"]]:
            fail(f"{spec['file']} bytes do not match the CamStudio original generated clip")
        if len(data) > 144_000 * 2 * 2:
            fail(f"{spec['file']} exceeds the 3 second clip cap")
    verify_manifest(directory)
    verify_provenance(directory)
    print(f"SFX_CATALOG: verified {len(SPECS)} CamStudio-owned clips in {directory}")


def write_default() -> None:
    root = Path(__file__).resolve().parent.parent
    directory = root / "Sources/CamStudio/Resources/SoundEffects"
    if directory.is_symlink():
        fail("catalog directory must not be a symlink")
    directory.mkdir(parents=True, exist_ok=True)
    clips = expected_clips()
    for spec in SPECS:
        path = directory / spec["file"]
        if path.is_symlink():
            fail(f"{spec['file']} must not be a symlink")
        path.write_bytes(clips[spec["file"]])
    manifest_path = directory / MANIFEST_FILE
    if manifest_path.is_symlink():
        fail(f"{MANIFEST_FILE} must not be a symlink")
    manifest_path.write_text(json.dumps(expected_manifest(), indent=2) + "\n", encoding="utf-8")
    if not (directory / PROVENANCE_FILE).exists():
        fail(f"missing {PROVENANCE_FILE}; commit the per-file provenance/licence record")
    print(f"SFX_CATALOG: wrote {len(SPECS)} clips and {MANIFEST_FILE} to {directory}")


def main(argv: list[str]) -> int:
    if len(argv) == 1:
        write_default()
        return 0
    if len(argv) == 3 and argv[1] == "--verify":
        verify(Path(argv[2]))
        return 0
    print(f"Usage: {argv[0]} [--verify DIR]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
