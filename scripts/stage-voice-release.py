"""Authenticate a private voice candidate before materializing any archive member."""

import gzip
import hashlib
import io
import os
from pathlib import Path, PurePosixPath
import stat
import struct
import subprocess
import sys
import tarfile
import tempfile
import unicodedata
import zlib


MIB = 1024 * 1024
ROOT = "voice-runtime"
MANIFEST = f"{ROOT}/MANIFEST.sha256"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def unsigned(body):
    if body[:4] != b"\xcf\xfa\xed\xfe":
        return body
    pos = 32
    for _ in range(struct.unpack_from("<I", body, 16)[0]):
        cmd, size = struct.unpack_from("<II", body, pos)
        require(size >= 8 and pos + size <= len(body), "invalid Mach-O command")
        if cmd == 0x1D:  # LC_CODE_SIGNATURE; match build-voice-runtime.sh's unsigned digest.
            offset, length = struct.unpack_from("<II", body, pos + 8)
            require(size == 16 and pos + size <= offset < len(body) == offset + length,
                    "invalid Mach-O signature range")
            return memoryview(body)[:offset]
        pos += size
    raise ValueError("unsigned Mach-O member")


def authenticate(source, raw, expected):
    with os.fdopen(os.open(source, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as src:
        info = os.fstat(src.fileno())
        require(stat.S_ISREG(info.st_mode) and 0 < info.st_size <= 96 * MIB, "invalid compressed size or file type")
        snapshot = src.read(96 * MIB + 1)
        require(len(snapshot) == info.st_size, "archive size changed during copy")
    with gzip.GzipFile(fileobj=io.BytesIO(snapshot)) as gz:
        for block in iter(lambda: gz.read(MIB), b""):
            require(raw.tell() + len(block) <= 272 * MIB, "expanded archive exceeds limit")
            raw.write(block)
    raw.seek(0)
    archive = tarfile.open(fileobj=raw, mode="r:", errors="strict")
    files, directories, seen = {}, set(), set()
    for member in archive:
        name = unicodedata.normalize("NFD", member.name)
        parts = name.split("/")
        key = name.casefold()
        require(len(seen) < 6000 and key not in seen and len(name.encode()) <= 256
                and parts[0] == ROOT and not {"", ".", ".."}.intersection(parts)
                and all(c.isprintable() and c != "\\" for c in name)
                and set(member.pax_headers) <= {"path"}, "unexpected archive member path or metadata")
        seen.add(key)
        if member.type == tarfile.DIRTYPE:
            require(member.mode == 0o755 and member.size == 0, "unexpected directory metadata")
            directories.add(name)
        else:
            require(member.type == tarfile.REGTYPE and 1 < len(parts) and 0 <= member.size <= 64 * MIB
                    and member.mode in (0o644, 0o755), "unexpected file type, mode, or size")
            files[name] = member
    require(MANIFEST in files, "voice manifest missing")
    files.pop(MANIFEST)
    require(directories == {parent.as_posix() for name in files for parent in PurePosixPath(name).parents
                            if parent != PurePosixPath('.')}, "unexpected directory layout")
    digest = hashlib.sha256()
    for name, member in sorted(files.items()):
        body = archive.extractfile(member).read()  # Bytes only; never use extract() or extractall().
        stripped = unsigned(body)
        rel = name[len(ROOT) + 1:]
        digest.update(f"{rel}\0{member.mode:o}\0{hashlib.sha256(stripped).hexdigest()}\n".encode())
    require(digest.hexdigest() == expected, "unsigned payload does not match its pin")
    return archive, files, directories


def stage(source, destination, expected, certificate):
    with tempfile.TemporaryFile() as raw:
        archive, files, directories = authenticate(source, raw, expected)
        # The unsigned digest deliberately omits CMS bytes. Require the real release leaf before
        # handing binaries to the verifier that runs the offline smoke test.
        with tempfile.TemporaryDirectory(dir=Path(destination).parent) as temp:
            code = Path(temp) / "binary"

            def entry(out, name, mode, body=None):
                info = tarfile.TarInfo(name)
                info.mode = mode
                info.mtime = 1767225600
                if body is None:
                    info.type = tarfile.DIRTYPE
                    out.addfile(info)
                else:
                    info.size = len(body)
                    out.addfile(info, io.BytesIO(body))

            # Re-encode admitted entries so the downstream BSD tar cannot interpret untrusted headers.
            with open(destination, "xb") as output, gzip.GzipFile(filename="", fileobj=output, mode="wb", mtime=0) as gz, \
                    tarfile.open(fileobj=gz, mode="w|", format=tarfile.PAX_FORMAT) as clean:
                manifest = []
                for name in sorted(directories):
                    entry(clean, name, 0o755)
                for name, member in sorted(files.items()):
                    body = archive.extractfile(member).read()
                    if body[:4] == b"\xcf\xfa\xed\xfe":
                        code.unlink(missing_ok=True)
                        code.write_bytes(body)
                        subprocess.run(["/usr/bin/codesign", "--verify", "--strict",
                                        f'-R=certificate leaf = H"{certificate}"', str(code)], check=True)
                    manifest.append(f"{hashlib.sha256(body).hexdigest()}  ./{name[len(ROOT) + 1:]}\n")
                    entry(clean, name, member.mode, body)
                entry(clean, MANIFEST, 0o644, "".join(manifest).encode())


if __name__ == "__main__":
    try:
        stage(*sys.argv[1:])
    except (OSError, ValueError, EOFError, struct.error, tarfile.TarError, zlib.error, subprocess.CalledProcessError) as error:
        sys.exit(f"VOICE_ARCHIVE_FAIL: {error}")
