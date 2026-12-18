# Validation Quickstart: CamStudio Foundation

Use the committed offline fixture and fake children for automated checks. Use a clean, dedicated Mac
profile and disposable project for native QA. Do not point update tests at an installed copy or invoke
a real vendor CLI during offline testing.

## Prerequisites and commands

Apple Silicon, macOS 27.0+, current Xcode macOS 27 SDK, and the exact CamKit document release pinned
by `Package.swift` and `Package.resolved`. On a fresh `main` checkout, select the feature explicitly
because `.specify/feature.json` is local:

```sh
export SPECIFY_FEATURE_DIRECTORY=specs/001-camstudio-foundation
.specify/scripts/bash/check-prerequisites.sh --json --require-spec --require-tasks --include-tasks
```

From the repository root, with real-provider opt-ins off:

```sh
unset CAMSTUDIO_LIVE CAMSTUDIO_LIVE_PROVIDER CAMSTUDIO_LIVE_EVIDENCE CAMSTUDIO_LIVE_CODEX_STILL_EVIDENCE
unset CAMSTUDIO_RAW_RUN CAMSTUDIO_DUMP_LAUNCH CAMSTUDIO_SCENE_TRIAL_HARNESS
swift package resolve
swift build
swift test
sh scripts/build-app.sh
sh scripts/measure-fixture.sh
```

The current CamKit pin is `0.10.0` at `ed620057d267f8927200fc60a059e72e2a4628d3`.
`scripts/build-app.sh` checks the candidate before staging it as `.build/app/CamStudio.app`.
To repeat the pinned checks from the repository root:

```sh
sh .build/checkouts/cam-kit/scripts/check-source.sh Sources
sh .build/checkouts/cam-kit/scripts/check-app.sh .build/app/CamStudio.app
```

Expect `CamAppKind=document` in Info.plist and the current SDK stamp in the arm64 executable.
Measurements use local fixtures. To verify a release archive without publishing, supply the already-built
pinned full and subset music packs (`MUSIC_PACK_OUT`) and signed voice helper (`VOICE_RUNTIME_OUT`),
and have `uvx` and the pinned `dmgbuild` dependencies available:

```sh
sh scripts/release.sh --verify-only --app .build/app/CamStudio.app
```

`--app` reuses the supplied app without modifying it. Ad-hoc QA does not prove self-update trust. A clean
checkout without release inputs can still run `sh scripts/test-release-scene-checks.sh` for synthetic preflight
and `swift test --filter UpdateSafetyTests` for update guards. Neither replaces the signed archive proof.

## Offline fixture run (required)

`ReviewFixtureTests` uses the fake planner and `ReviewFixture.makeProject(in:)`, which writes a real
synthetic `.camstudio` package. The test cleans up its copy; preserve a separate disposable package for
native QA. The default fixture uses synthetic tones for media/timing checks, not spoken narration.
For human playback and narrator review, use rights-cleared spoken recordings in both languages and
separately verify the listeners can repeat the product name and both facts.

| Proof | Offline command and expected results |
|---|---|
| US1 / SC-001–002 | `swift test --filter 'ReviewFixtureTests\|ReviewExportCommandsTests\|exportCancellationAndMissingVoiceNeverPublish'`: plan/save/reopen, local preview and EN/VI MP4/SRT export; verify cadence, cues, AAC loudness and distinct fixture audio. Invalid or cancelled exports publish nothing. Human playback/listening is separate. |
| US2 / SC-003 | `swift test --filter 'ReviewEditTests\|PromptEditTests\|scopedGradeAndNarratorPreserveUnrelatedAcceptedArtifacts\|ReviewSessionTests\|PackageIOTests'`: scoped grade and narrator changes preserve unrelated artifacts; confirm undo/redo, save/reopen, cancellation, stale results and competing saves. |
| US3 / SC-004 | `swift test --filter 'SeriesWorkflowTests\|CharacterCanonFlowTests\|continuityPreservesTheOldEpisodePointer\|PackageIOTests\|ReviewWorkflowTests'`: portable reopen without originals, approved canon reuse, intact earlier episode, rejected conflicting or malformed inputs with no write. |
| US4 / SC-005–007 | `swift test --filter 'StudioProvidersTests\|ReviewSessionTests\|SettingsTests\|UpdateSafetyTests'`: fake children cover admission, uncertainty and cancellation; fixture update regressions cover policy, consent and unsafe artifacts. A successful same-signer replacement/restart and rollback check requires a separate isolated signed candidate. |
| Resource proof / SC-008 | `sh scripts/measure-fixture.sh`: isolated cold/warm staging times and disk footprint, fixture render speed and test-runner/child RSS. Record hardware, toolchain and exact inputs. These RSS readings are not a simultaneous production GUI process-tree measurement. |

## Native Mac QA and gated proofs

Check for a running CamStudio instance with `cua-driver call list_apps` first; stop the QA run rather
than touch another session's app or preferences. On a dedicated profile, resolve the staged bundle ID
with `/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' .build/app/CamStudio.app/Contents/Info.plist`,
register the staged product with `lsregister -f` if needed, and launch it in the background with
`cua-driver call launch_app`. Verify first-run,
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
