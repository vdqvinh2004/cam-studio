# Validation Quickstart: CamStudio Foundation

The foundation can stage a build-only app scaffold. The GUI and workflow checks below apply once
those features land. Use a clean dedicated Mac profile for GUI QA; do not point update tests at any
installed copy or invoke a real vendor CLI during offline testing.

## Prerequisites and commands

Apple Silicon, macOS 27.0+, current Xcode macOS 27 SDK, exact CamKit `0.9.0` document release. On a
fresh `main` checkout, select the feature explicitly because `.specify/feature.json` is local:

```sh
export SPECIFY_FEATURE_DIRECTORY=specs/001-camstudio-foundation
.specify/scripts/bash/check-prerequisites.sh --json --require-spec --require-tasks --include-tasks
```

After implementation, run from repository root:

```sh
swift package resolve
swift test
sh scripts/build-app.sh
sh scripts/measure-fixture.sh
```

Inspect `Package.resolved` for CamKit `0.9.0` at `8a0171a613592d620168f78306862c924540cf8a`.
`scripts/build-app.sh` checks the candidate bundle before staging it as `.build/app/CamStudio.app`.
To repeat the pinned checks from the repository root:

```sh
sh .build/checkouts/cam-kit/scripts/check-source.sh Sources
sh .build/checkouts/cam-kit/scripts/check-app.sh .build/app/CamStudio.app
```

Expect `CamAppKind=document` in Info.plist and the current SDK stamp in the arm64 executable.
Measurement uses the controlled fixture, not network providers. For a local release candidate use `sh scripts/release.sh --verify-only`
to sign/repack/check a staged archive without publishing. The signer and identity must match the
release qualification context; an ad-hoc QA bundle does not prove self-update trust.

## Offline fixture run (required)

Test harness chooses a fake planner and declared cleared fixture assets. Create a serialized test
project for native UI runs; do not expose a fake provider in a shipping app. Use synthetic or original
photos, two reviewed rights-cleared recordings per language for the narrator change, a bounded MIDI
score, cleared SF2 and SFX, a real-looking fictional product name and two verified product facts.

| Proof | Steps and expected results |
|---|---|
| US1 / SC-001–002 | Generate fixture plan from one brief; save/reopen offline. Preview and export `en`, then `vi`. Play both MP4s separately. Inspect dimensions, cadence/duration, mixed alternate narration and cue text/timing with AVFoundation and SRT tests. Re-measure loudness after AAC; separate EN and VI listeners repeat product name and two facts. Deny preview-only/unlicensed narration and invalid or cancelled export; no partial final directory. |
| US2 / SC-003 | Reopen accepted cut with pinned asset hashes. Confirm scene 3 grade; verify no audio/other-shot changes. Confirm narrator edit; verify unchanged visual bytes and new timing/mix as required. Undo, Redo, save/reopen. Cancel and deliver a late fixture result; force a competing stale operation and changed save base. Old good head and export remain. |
| US3 / SC-004 | Grant canon approval for identity, palette, reference and narrator. Move the package to a clean folder with originals removed from test scope. Reopen offline and create episode two. Compare canon and reused bytes, reject a conflicting candidate, confirm old episode untouched. Attempt oversized, malformed or newer package versions; assert no write. |
| US4 / SC-005–007 | Inject absent/mixed binaries, blocked subscriptions, unapproved attachments, quota, timeout, cancellation and an uncertain reply. Assert no blocked launch, no automatic retry or spend fallback. Check Settings and first-run notice with links. Run mock clock/relaunch and isolated fixture update checks; decline/busy/bad trust must not replace anything. Valid same-signer update into an explicitly isolated path leaves rollback backup. |
| Resource proof / SC-008 | Measure cold and warm fixture stage time, encoded duration divided by render time, peak memory for app plus owned children and disk/staging/cache sizes on Apple Silicon; record OS, model, RAM, SDK and pinned artifact versions. Record failures and actual intervals, not upstream results. |

## Native Mac QA and gated proofs

Launch only the staged bundle using `cua-driver` CLI with its resolved bundle ID. Verify first-run,
active-document menus, opening/moving a package, edits, undo, save/reopen and export. Repeat the main
journey and Settings in en/vi × Light/Dark. Check keyboard-only navigation, focus return, VoiceOver,
symbol/text status, small/large and multiple windows, empty/busy/error states, Reduce Motion,
Reduce Transparency and Increase Contrast. Save only needed screenshots and redact personal paths or
content. Report what was actually checked. Quit only the app instance started for QA.

Record route-specific vendor terms, billing guarantee, isolation and user consent before any authorized
live text/still qualification. Use only owned CLI and cleared synthetic refs; prove terminal/schema or
PNG handoff and resulting artifact, not just process exit. An unqualified route stays off. Qualify exact
VieNeu pack rights, activation, decoder/runtime and EN/VI listening separately before promoting it.
Keep signed-archive trust/restart proof separate from fixture tests. None of these checks authorizes
publishing a release or operating a user's account.
