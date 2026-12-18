# Release QA with negative paths (T049)

Date: 2026-12-18. Lane: App/scripts. Host: Apple Silicon macOS 27 SDK, Swift 6.
No release was published, tagged, uploaded or pushed by this run (`scripts/release.sh` ran only with
`--verify-only`).

## Inputs

- App bundle: `.build/app/CamStudio.app` (0.1.0), built with `CONFIGURATION=release sh scripts/build-app.sh`.
- Pinned assets copied from the Media build (`cs-media/build/voice-runtime`, `cs-media/build/music-pack`)
  into `build/voice-runtime` and `build/music-pack`, matching the pins in `scripts/release.sh`:
  - `camstudio-voice-runtime-arm64.tar.gz` 75,377,130 bytes, `24787a05221e3c7333605fcb7a8143adbde1e6c462c0c43e99d46f296fc179b6`
  - `camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz` 14,237,906 bytes, `451b7335ff4fbd82188082f3d4fede23ab3f0846995f6ee1ee906e2d3f290867`
  - `camstudio-fluidr3-gm-pack.tar.gz` 131,823,867 bytes, `c702eeb3b4b6dcb2fbb85e943b359524a685b05b3586f1c1c0bf0b94abd660dd`

## Valid run (`--verify-only`, no publish)

Command:

```sh
sh scripts/release.sh --verify-only --app .build/app/CamStudio.app
```

Exit code: `0`. Observed tail:

```text
MUSIC_PACK_CONTENT_OK subset=0,32,48,73 bytes=15610848 presets=4 samples=101
MUSIC_PACK: verified pack archive: .../build/music-pack/camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz
MUSIC_PACK_CONTENT_OK subset=full bytes=148398306 presets=189 samples=1418
MUSIC_PACK: verified pack archive: .../build/music-pack/camstudio-fluidr3-gm-pack.tar.gz
RELEASE: CamKit checks (before archive)
CAMKIT_SOURCE_OK Sources
CAMKIT_CHECK_OK .build/app/CamStudio.app (version 0.1.0, SDK 27.2)
RELEASE: CamKit checks (after archive)
CAMKIT_SOURCE_OK Sources
CAMKIT_CHECK_OK .../build/release/.check.2j2L7u/CamStudio.app (version 0.1.0, SDK 27.2)
RELEASE: staged in .../build/release:
-rw-r--r--  1 vinhvu  staff   3271231 Dec 18 11:05 CamStudio-0.1.0-macos-arm64.zip
-rw-r--r--  1 vinhvu  staff        98 Dec 18 11:05 CamStudio-0.1.0-macos-arm64.zip.sha256
-rw-r--r--  1 vinhvu  staff  14237906 Dec 18 11:05 camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz
-rw-r--r--  1 vinhvu  staff       112 Dec 18 11:05 camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz.sha256
-rw-r--r--  1 vinhvu  staff  75377130 Dec 18 11:05 camstudio-voice-runtime-arm64.tar.gz
-rw-r--r--  1 vinhvu  staff       103 Dec 18 11:05 camstudio-voice-runtime-arm64.tar.gz.sha256
RELEASE: verified; nothing published
```

## Negative paths (temporary copies; each must fail)

Each case ran `sh scripts/release.sh --verify-only --app .build/app/CamStudio.app` with
`VOICE_RUNTIME_OUT` / `MUSIC_PACK_OUT` pointing at a temporary copy under
`$TMPDIR/cs-release-neg.*`. "Stale sidecar" leaves the published `.sha256` untouched; "sidecar
updated" rewrites the sidecar to the tampered archive so the Media verifier passes and the exact pin
check in `release.sh` is reached.

| Case | Tamper | Exit | Decisive messages |
|---|---|---|---|
| voice wrong SHA-256 (stale sidecar) | one payload byte flipped in archive | `1` | `VOICE_RUNTIME_FAIL: archive SHA-256 mismatch` / `RELEASE_FAIL: voice helper verification failed` |
| voice wrong SHA-256 (sidecar updated) | gzip header mtime byte flipped, same size | `1` | `RELEASE_FAIL: camstudio-voice-runtime-arm64.tar.gz SHA-256 does not match its pin` |
| voice wrong size (sidecar updated) | one byte appended | `1` | `RELEASE_FAIL: camstudio-voice-runtime-arm64.tar.gz size does not match its pin` |
| music subset pack wrong SHA-256 (stale sidecar) | one payload byte flipped in subset archive | `1` | `MUSIC_PACK_FAIL: pack archive SHA-256 mismatch` / `RELEASE_FAIL: subset music pack verification failed` |
| music subset pack wrong SHA-256 (sidecar updated) | gzip header mtime byte flipped, same size | `1` | `RELEASE_FAIL: camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz SHA-256 does not match its pin` |
| music subset pack wrong size (sidecar updated) | one byte appended | `1` | `RELEASE_FAIL: camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz size does not match its pin` |

All six negative asset paths failed as required. No change to `scripts/release.sh` was needed.

## Tampered app ZIP update trust check

Added `UpdateSafetyTests.tamperedAppZipFailsUpdateChecksumTrustCheck`: zips a fixture
`CamStudio.app` with `ditto`, publishes `<sha256>  <zip name>` through
`UpdatePackage.expectedDigest(checksumFile:zipName:)` and `UpdatePackage.digest(of:)`, verifies the
original zip matches, flips one byte in the zip, and verifies the recomputed digest no longer matches
the published checksum (`UpdatePackage.Failure.checksumMismatch.rawValue == "updateChecksumMismatch"`).
This is the same comparison `UpdateInstaller` performs before unpacking or verifying a bundle.

Command:

```sh
swift test --filter UpdateSafetyTests
```

Observed: 5 tests in 1 suite passed, including
`✔ Test tamperedAppZipFailsUpdateChecksumTrustCheck() passed` and
`✔ Test sharedTrustRejectsBadReleaseFixtures(_:) with 6 test cases passed` (bad signature, signer,
identity, version, checksum file and insecure HTTP asset URL).

Supplementary shell check on a temporary copy of the staged release ZIP: flipping one byte made
`shasum -a 256 -c CamStudio-0.1.0-macos-arm64.zip.sha256` exit `1` with
`CamStudio-0.1.0-macos-arm64.zip: FAILED`.

Full suite: `swift build` succeeded and `swift test` passed 51 tests in 10 suites.

## Check/download, consent, privacy, first-launch trust, manual restore

- Check and download: automatic checks default on, run at most daily, honor persisted opt-out, and
  only fetch release metadata. A download/install requires explicit user confirmation; no pre-consent
  download occurs while idle or busy (`UpdateSafetyTests`).
- Trust: only HTTPS `github.com` ZIP and `.sha256` assets are accepted; the ZIP digest must match the
  published checksum, then the unpacked bundle must pass strict `codesign`, pinned certificate leaf,
  bundle identifier and version checks (`sharedTrustRejectsBadReleaseFixtures`).
- Deferral: installing is blocked during save, render, recovery, open documents, and always while
  in-app installation is unqualified (`installationNotQualified`). Nothing is replaced on decline or
  failure.
- Provider/asset consent and privacy: cloud text routes require per-attempt consent; voice helper and
  music pack are optional, consent-gated downloads that stay out of the app ZIP and git; no cookies
  or accounts are used for update downloads. Project content stays local unless a consented provider
  attempt is approved.
- First-launch trust: builds use a project certificate, not Developer ID notarization, so macOS
  Gatekeeper warnings are expected and must not be represented as notarized. The release ZIP is
  checked before and after archiving with CamKit source/app checks and strict `codesign --verify`.
- Manual restore: see `README.md` and `SECURITY.md`; a prior app copy is preserved at
  `~/Library/Application Support/CamStudio/Update/previous/CamStudio.app` and can be moved back after
  quitting CamStudio.

## Not validated in this run

- A confirmed valid signed update and rollback swap in an isolated path was not executed: the local
  build is ad-hoc signed, not signed with the pinned release certificate, so `verifyBundle` would
  reject it as `updateSignerMismatch`. Only the invalid/fixture trust paths and the swap script's
  structure were qualified here.
- Fresh rebuilds of the voice helper and music packs produced different archive bytes/SHA-256 than
  the pins (tar metadata), so the pinned values only match the canonical Media-built archives; a
  clean rebuild cannot pass `release.sh --verify-only` without re-pinning. This is a release gate
  risk for the reproducible-build decision.
- Live provider authorization, EN/VI listening and actual Mac GUI qualification remain for T045–T050.
