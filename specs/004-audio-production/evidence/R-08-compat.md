# R-08 compatibility: pre-004 reader vs audio-bearing package (T002)

- Last pre-004 commit: `ccff0dc9fd525dc35ec94baa4dd95fd536dc8cb3` (`main` before 004 implementation).
- Method: scratch Swift Testing probe compiled against that commit's unchanged `Sources/`; probe file was
  removed after the run. Commands: `swift build` then `swift test --filter R08CompatSpikeTests`. Fixture retained
  only in `/tmp/cs-s004-R08/`; nothing under `Sources/` changed.

## Fixture

Built a valid format-1 EN/VI fixture package with `exportFixturePackage()`, then added three cleared assets to
its manifest/media and the new `Episode.audio` object to the head episode JSON:

- score: canonical MIDI from `ReviewScore`, `.mid`, digest `47807f648335ad33b0a9cde252950cd8faf5ac8167d5a7ee2c27e92216f37b5f`
- music: 48 kHz WAV, `.wav`, digest `0da72100fe77c4f0b595040b6f1ed5f3f075347009d73d0a71a66f0c9bde068c`
- effect: 48 kHz WAV, `.wav`, digest `fcacec131faf473ff2a9d15fd16e8a6d8cc055ea96cd6fbdf67f1ba9ee0d92c0`
- `Episode.audio`: `{scoreAssetDigest, musicAssetDigest, soundEffectsEnabled: true, effectCues: [{assetDigest,
  startSample: 48000, gain: 0.25, tag: "transition"}]}`.

Three copies were read/saved by the pre-004 reader: `legacy-v1.camstudio` (format 1, no audio),
`audio-v1.camstudio` (format 1 with `Episode.audio`, as if written without a guard), and `audio-v2.camstudio`
(same bytes with `manifest.json` `formatVersion` changed to 2, simulating the proposed guard). Pre-004
`ProjectPackageIO.read`/`save` are the app's `recoverPackage` and package writer paths.

## Result

### Legacy format-1 package

- `read`: ok, `formatVersion=1`, 1 episode.
- Package bytes unchanged by read: true.
- Episode JSON has no `audio` key.

### Audio-bearing format-1 package: silently stripped

- `read`: ok, 1 episode; the unknown `audio` key is ignored by pre-004 `Episode` Codable and `scanEpisodeJSON`
  does not reject it.
- Package bytes unchanged by read: true.
- Decoded `EpisodeRecord.assetDigests` contains audio digests: `[]` (pre-004 `Episode.record` does not include
  `Episode.audio` references).
- `save` over the same package: ok, `saveTokenChanged=true`.
- Episode JSON before save contains `"audio"`: true; after save: false.
- Episode file digest changed from `0c726fcd9b24c233798ee55ddbc0c9e9079e01a52710efbb10b8bc49bbbad13c` to
  `b68d0bf32743ce356f8a504dc1a2a64c1d22c85a72ed3dd1e4a6439ff4c0aa3a` (identical to the legacy fixture episode).
- Score/music/effect digests remain in `assets/manifest.json` and all 7 media files remain, but the accepted
  `Episode.audio` binding is gone; re-reading the saved package succeeds with audio state lost.

### Audio-bearing format-2 package: refused unmodified

- `read`: refused with `ProjectPackageIO.Issue.unsupportedVersion` from the existing manifest guard
  (`ProjectPackageReader.read(in:includingMedia:)` checks `project.formatVersion == Project.currentFormatVersion`
  before decoding assets or episodes).
- Every package file byte-identical before and after the refused read: true.
- Old reader `save` of a format-2 `ProjectPackage`: refused with
  `ProjectValidationError.unsupportedFormat(2)` in `validate()` before staging; target directory absent.

## Chosen guard

Use the existing format-version guard; no new mechanism is needed. **Audio-bearing packages use
`formatVersion` 2; legacy packages stay 1.** The pre-004 reader already hard-refuses any version other than 1
at read (`unsupportedVersion`) and at validation/save (`unsupportedFormat`), so it cannot open-and-strip a
version-2 package. No blocker.

Minimal new-reader/writer rules to implement in Core/App:

- New reader accepts `formatVersion` 1 and 2; anything else is `unsupportedVersion`.
- Format 1 is legacy-only: reject a format-1 package containing a non-nil `Episode.audio` (fail closed rather
  than accept an unprotected or stripped audio package).
- Format 1 audio-free packages keep opening/exporting unchanged and remain format 1 when saved (no forced
  migration; `ProjectPackage.selecting` must preserve the package version instead of resetting it to the
  default). New audio-free packages also write 1.
- Any package saved with an audio-bearing stored episode (current or historical revision) writes
  `formatVersion` 2 and stays 2 once it is 2, including after music/effects are later removed, because old
  accepted revisions must stay protected. Compute the write version before validation and stage/write, e.g.
  from `episodes.values.contains { $0.audio != nil }`.
- Update the existing version checks that currently assume only the current version is acceptable:
  `ProjectPackageReader.read` manifest guard, `PackageGraph.validate`, and
  `StudioDocument.captureDiskBase`/`commit` disk-manifest checks (otherwise a format-1 legacy package opened
  in the new app cannot save; accept both 1 and 2 while rejecting others).
- Existing tests that use `formatVersion: 2` as the "newer version" (`PackageIOTests.aNewerCompleteManifestGetsItsOwnError`,
  `ProjectModelTests` newer-manifest case) must use 3 once 2 is supported.

## Proposed tests (Core/App)

Add permanent compatibility tests (for example `Tests/CamStudioTests/AudioPackageCompatTests.swift` plus Core
version validation cases):

1. Save/read a legacy audio-free package at format 1; verify open, export readiness, unchanged bytes on read,
   and saving it keeps `formatVersion == 1`.
2. Save a package with `Episode.audio` (score/music/effect digests) and verify `manifest.json`
   `formatVersion == 2`; move and reopen offline with `Episode.audio` and all assets/provenance intact; save
   again after removing audio and verify it stays 2.
3. Hand-edit a format-1 package to add `Episode.audio`; new reader refuses it without modifying any file.
4. Manifest `formatVersion` 3 is refused as `Issue.unsupportedVersion` without modifying any file.
5. Keep the archived pre-004 reader proof above as evidence; optionally add a fixture assertion that a
   format-2 package refuses under a hardcoded format-1 guard.
