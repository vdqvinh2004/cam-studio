# T063 — US4 join run (SC-008)

Date: 2026-12-18 (UTC). Branch: `main` at `dcd735f` plus the T063 test/evidence commit.
Host: Apple Silicon (`arm64`), macOS 27.0.1 (26A434). No live provider call was made; the
provider flow uses the existing fake child/stub path only. This is a local offline run, not a
cross-platform measurement.

## Commands and results

All commands ran in the foreground from the repo root.

| Task | Command | Result |
|---|---|---|
| T054 | `swift test --filter CharacterRig` | Exit 0; 10 tests in 2 suites passed (`CharacterRigFixtureTests`, `CharacterRigBehaviourTests`). Covers fixed-trait geometry across 3 poses x 3 expressions, proportions bounds, deterministic pixels and the T058/T059 catalog. |
| T055 | `swift test --filter CharacterProposeTests` | Exit 0; 6 tests in 1 suite passed. Covers bounded-choice values only, one fake child call, out-of-range refusal, draft until separate approval and one-use consent. |
| T056 / T063 | `swift test --filter CharacterCanonFlowTests` | Exit 0; 6 tests in 1 suite passed. Existing T056 tests plus the new two-episode check below. |
| T060 | `swift test --filter SceneCharacterRendererTests` | Exit 0; 5 tests in 1 suite passed (including all four styles, deterministic repeat, unknown character/pose/expression refused). |

The final foreground `swift build` passed. The full foreground `swift test` passed:
StudioProvidersTests 63 tests in 5 suites, StudioMediaTests 94/17, StudioLoudnessTests 1,
StudioCoreTests 86/8 and CamStudioTests 93/17 (including the new two-episode test). One earlier
full run hit a timing assertion in `SceneDeadlineTests.swift:323` under concurrent suite load;
`swift test --filter SceneDeadline` and the full rerun both passed.

## Two-episode check (SC-008)

Added the App test `CamStudioTests.CharacterCanonFlowTests/episodeTwoSceneDrawsApprovedCharacterIdenticallyWithoutANewCall()`
in `Tests/CamStudioTests/CharacterCanonFlowTests.swift`. It uses the existing offline
`CharacterProposeClient` stub and `/bin/zsh` identity; no child provider is launched for the
rendering check.

Steps verified by the test:

1. Propose and separately approve `mika` in episode one; the provider log has exactly one
   `characterPropose` operation, and the episode one canon revision and episode payload are
   unchanged. The approved definition is `base: host-v1`, proportions `headScale/legLength/shoulderWidth: 1`,
   palette `{accent, hair, skin, top, trousers}`, outfit `{top: jacket, bottom: trousers}`,
   poses `idle/think/walk` and expressions `focused/happy/neutral`.
2. Start episode two in the same package and read its pinned canon. The definition is exactly
   equal across episodes (base, proportions, palette, outfit, pose set and expression set), and
   the provider log is still 1 — no new call occurs.
3. For all 3 poses x 3 expressions:
   - `CharacterRig.Geometry` from the episode one approved definition and the episode two pinned
     definition are equal, and `fixedTraits` stay identical across all nine combinations;
   - a scene shot whose `character` node references `mika` at that pose/expression is prepared
     and drawn through `ShotRenderer.prepare(... characters:)` twice, once with the episode one
     approved canon and once with the episode two pinned canon; both rendered pixel buffers are
     byte-identical and repeat deterministically;
   - the three poses produce three distinct frame hashes, and the three expressions produce
     three distinct frame hashes.
4. An unapproved pose (`carry`, valid in `host-v1` but not in the approved `mika` definition) is
   refused before drawing with `SceneDecodeError`; a character node that tries to override
   fixed traits with a `palette` key is refused at decode with `unknownKey` at
   `nodes[0].palette`; the provider log remains 1 and episode one is still unchanged.

## Defect outside the App lane (reported to coordinator)

`ShotRenderer.prepare` accepts `characters:` after commit `14efabd`, and the direct renderer
check above passes. However the rest of the export plumbing still does not carry approved
characters: `Sources/StudioMedia/PortraitMovie.swift` (`FrameSource.init` and its call to
`ShotRenderer.prepare`) and `Sources/StudioMedia/ReviewExport.swift` (`export` and `renderShot`)
accept no characters map and therefore call `ShotRenderer.prepare` with its default empty
characters. Consequently an accepted episode exported through `ReviewExport.export` cannot draw
a scene containing a `character` node and will refuse it with `SceneDecodeError(.badReference)`
for the character `ref`. `Sources/CamStudio/ReviewExportCommands.swift` cannot pass
`SeriesStore.pinnedCanon(...).characters` until the Media API accepts it. This needs a Media
lane change (then the App call sites can forward pinned canon characters); no Media file was
edited in this App-lane join task.

End-to-end document-window wiring of scene generation (T035) and the pane preview's character
rendering are also not part of this join; the T063 check exercises canon plus the shipped
`ShotRenderer`/`CharacterRig` draw path directly.
