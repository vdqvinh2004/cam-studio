#!/usr/bin/env python3
"""Release checks for scene styles, shipped art provenance and third-party art packs (T085).

A style is shipped only when a StyleRelease record claims release and passes the exact
OD-3 gate: 20 prompts, firstTryValid >= 16, afterFollowUpsValid >= 19 (and <= 20, and
firstTryValid <= afterFollowUpsValid), an eligible scene route and the committed prompt
digest. Records for styles that do not claim release are reported as held back. The app's
own `SceneStyleRelease.swift` prompt digests must match the committed prompt files, and
the shipped `StyleReleases.json` is a CamStudio bundle resource the app reads.

Shipped resources under `Sources/**/Resources` must have a provenance record in the format
of Sources/StudioMedia/CharacterRigProvenance.md: a Markdown record that states
"Original CamStudio work, no third-party source" and names the repository license. Every
shipped resource file must be named by such a record, except explicit list-only app files.

Version 1 ships no third-party art pack (OD-1), so any Kenney/OpenGameArt or art/asset pack
path under shipped sources fails the release.
"""
import hashlib
import json
import re
import sys
from pathlib import Path

STYLES = ("pixel", "flat", "motion", "review")
ELIGIBLE_SCENE_ROUTES = {"claude", "codex"}
STYLE_KEYS = {
    "style", "route", "prompts", "firstTryValid", "afterFollowUpsValid",
    "promptSetDigest", "released",
}
RELEASE_SWIFT = "Sources/CamStudio/SceneStyleRelease.swift"
# Non-art app files that live in Resources but are not shipped scene/character art.
RESOURCE_ALLOWLIST = {
    "Sources/CamStudio/Resources/Localizable.xcstrings",
    "Sources/CamStudio/Resources/StyleReleases.json",
}
RESOURCE_ALLOWLIST_PREFIXES = ("Sources/CamStudio/Resources/AppIcon.icon/",)


class CheckError(Exception):
    pass


def app_prompt_digests(root: Path) -> dict[str, str]:
    path = root / RELEASE_SWIFT
    if not path.is_file():
        raise CheckError(f"missing app style release source {RELEASE_SWIFT}")
    text = path.read_text(encoding="utf-8")
    block = re.search(
        r"var\s+committedPromptDigest\s*:\s*String\s*\{(?P<body>.*?)\n\s*\}",
        text,
        re.S,
    )
    if not block:
        raise CheckError("SceneStyleRelease.swift has no committedPromptDigest property")
    digests = {}
    for style in STYLES:
        match = re.search(
            rf"case\s+\.{style}\s*:\s*\"([0-9a-fA-F]{{64}})\"",
            block.group("body"),
        )
        if not match:
            raise CheckError(
                f"SceneStyleRelease.swift is missing a committed prompt digest for '{style}'"
            )
        digests[style] = match.group(1).lower()
    return digests


def check_styles(root: Path) -> None:
    app_digests = app_prompt_digests(root)
    file_digests = {}
    for style in STYLES:
        prompt_file = root / "scripts/scene-trial/prompts" / f"{style}.txt"
        if not prompt_file.is_file():
            raise CheckError(f"committed prompt set for scene style '{style}' is missing")
        digest = hashlib.sha256(prompt_file.read_bytes()).hexdigest()
        if digest != app_digests[style]:
            raise CheckError(
                f"scene style '{style}' committed prompt digest in SceneStyleRelease.swift "
                f"does not match scripts/scene-trial/prompts/{style}.txt"
            )
        file_digests[style] = digest

    records_path = root / "Sources/CamStudio/Resources/StyleReleases.json"
    records = []
    if records_path.exists():
        if not records_path.is_file():
            raise CheckError("StyleReleases.json is not a regular file")
        try:
            data = json.loads(records_path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as error:
            raise CheckError(f"StyleReleases.json is malformed: {error}") from error
        raw = data if isinstance(data, list) else [data]
        for item in raw:
            if not isinstance(item, dict):
                raise CheckError("StyleReleases.json contains a malformed record")
            missing = STYLE_KEYS - item.keys()
            if missing:
                raise CheckError(
                    "StyleReleases.json record is missing " + ", ".join(sorted(missing))
                )
            if item["style"] not in STYLES:
                raise CheckError(f"StyleReleases.json has unknown style {item['style']!r}")
            if not isinstance(item["route"], str) or not isinstance(item["promptSetDigest"], str):
                raise CheckError("StyleReleases.json record has a non-string route or digest")
            for key in ("prompts", "firstTryValid", "afterFollowUpsValid"):
                if isinstance(item[key], bool) or not isinstance(item[key], int):
                    raise CheckError(f"StyleReleases.json record has a non-integer {key}")
            if not isinstance(item["released"], bool):
                raise CheckError("StyleReleases.json record has a non-boolean released")
            records.append(item)

    released = {style: False for style in STYLES}
    for record in records:
        if not record["released"]:
            continue
        style = record["style"]
        problems = []
        if record["route"] not in ELIGIBLE_SCENE_ROUTES:
            problems.append("route is not eligible for scene generation")
        if record["prompts"] != 20:
            problems.append("prompts must be exactly 20")
        if not 16 <= record["firstTryValid"] <= 20:
            problems.append("first-try valid must be 16 to 20 of 20")
        if not 19 <= record["afterFollowUpsValid"] <= 20:
            problems.append("within-cap valid must be 19 to 20 of 20")
        if record["firstTryValid"] > record["afterFollowUpsValid"]:
            problems.append("first-try valid cannot exceed within-cap valid")
        if record["promptSetDigest"] != file_digests[style]:
            problems.append("prompt-set digest does not match the committed prompts")
        if problems:
            raise CheckError(
                f"shipped scene style '{style}' lacks a passing StyleRelease record "
                f"({'; '.join(problems)})"
            )
        released[style] = True

    for style in STYLES:
        if released[style]:
            print(f"RELEASE: scene style '{style}' has a passing StyleRelease record")
        else:
            print(f"RELEASE: scene style '{style}' held back (no passing StyleRelease record)")


def is_provenance_record(path: Path) -> bool:
    name = path.name.lower()
    return name == "provenance.md" or name.endswith("provenance.md")


def valid_provenance_text(text: str) -> bool:
    lower = text.lower()
    return "original camstudio work, no third-party source" in lower and "license" in lower


def is_allowlisted_resource(relative: str) -> bool:
    return relative in RESOURCE_ALLOWLIST or any(
        relative.startswith(prefix) for prefix in RESOURCE_ALLOWLIST_PREFIXES
    )


def shipped_resource_assets(root: Path) -> list[Path]:
    assets: list[Path] = []
    sources = root / "Sources"
    if not sources.is_dir():
        return assets
    seen: set[Path] = set()
    for resources in sorted(sources.rglob("*")):
        if not resources.is_dir() or resources.name not in {"Resources", "SceneResources"}:
            continue
        for candidate in sorted(resources.rglob("*")):
            if not candidate.is_file() or is_provenance_record(candidate):
                continue
            relative = candidate.relative_to(root).as_posix()
            if is_allowlisted_resource(relative) or candidate in seen:
                continue
            seen.add(candidate)
            assets.append(candidate)
    return assets


def shipped_rig_assets(root: Path) -> list[Path]:
    assets: list[Path] = []
    media = root / "Sources/StudioMedia"
    if not media.is_dir():
        return assets
    rig_dir = media / "CharacterRig"
    if rig_dir.is_dir():
        assets.extend(p for p in rig_dir.rglob("*") if p.is_file() and not is_provenance_record(p))
    for child in media.iterdir():
        if not child.is_file() or not child.name.startswith("Character"):
            continue
        if is_provenance_record(child) or child.suffix.lower() in {".swift", ".md"}:
            continue
        assets.append(child)
    return sorted(set(assets))


def check_provenance(root: Path) -> None:
    records: list[tuple[Path, str, bool]] = []
    sources = root / "Sources"
    if sources.is_dir():
        for candidate in sorted(sources.rglob("*")):
            if candidate.is_file() and is_provenance_record(candidate):
                try:
                    text = candidate.read_text(encoding="utf-8")
                except OSError:
                    text = ""
                records.append((candidate, text, valid_provenance_text(text)))

    media = root / "Sources/StudioMedia"
    rig_sources = []
    if media.is_dir():
        rig_sources = [
            p for p in media.iterdir()
            if p.is_file() and p.suffix.lower() == ".swift" and p.name.startswith("CharacterRig")
        ]
        rig_dir = media / "CharacterRig"
        if rig_dir.is_dir():
            rig_sources.extend(p for p in rig_dir.rglob("*.swift") if p.is_file())
    rig_record = media / "CharacterRigProvenance.md"
    if rig_sources:
        matching = [rec for rec in records if rec[0] == rig_record]
        if not matching or not matching[0][2]:
            raise CheckError("shipped character rig lacks recorded provenance")

    def recorded(asset: Path) -> bool:
        rel = asset.relative_to(root).as_posix()
        for _, text, valid in records:
            if not valid:
                continue
            if asset.name in text or rel in text:
                return True
        return False

    for asset in shipped_rig_assets(root) + shipped_resource_assets(root):
        if not recorded(asset):
            rel = asset.relative_to(root).as_posix()
            raise CheckError(f"shipped asset '{rel}' lacks recorded provenance")


def check_third_party_packs(root: Path) -> None:
    scan_roots = [root / "Sources", root / "Resources"]
    for base in scan_roots:
        if not base.is_dir():
            continue
        for path in sorted(base.rglob("*")):
            rel = path.relative_to(root).as_posix()
            for part in rel.lower().split("/"):
                if "kenney" in part or "opengameart" in part or "art-pack" in part \
                        or "art_pack" in part or "asset-pack" in part or "asset_pack" in part \
                        or "artpack" in part or "assetpack" in part or "third-party-art" in part:
                    raise CheckError(f"third-party art pack is present: {rel}")
    # Also catch a pack placed directly at the repository root.
    for entry in sorted(root.iterdir()):
        lowered = entry.name.lower()
        if any(marker in lowered for marker in (
            "kenney", "opengameart", "art-pack", "art_pack", "artpack",
            "asset-pack", "asset_pack", "assetpack", "third-party-art",
        )):
            raise CheckError(f"third-party art pack is present: {entry.name}")


def main() -> int:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    try:
        if not root.is_dir():
            raise CheckError(f"check root does not exist: {root}")
        check_styles(root)
        check_third_party_packs(root)
        check_provenance(root)
    except CheckError as error:
        print(f"RELEASE_FAIL: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
