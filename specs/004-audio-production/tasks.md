---
description: "Implementation tasks for bilingual narration, captions, music and SFX production"
---

# Tasks: Bilingual narration, captions, music and SFX production

**Input**: [spec](spec.md), [plan](plan.md) (including [Owner decisions](plan.md#owner-decisions)),
[research](research.md), [data model](data-model.md), [narration and captions](contracts/narration-and-captions.md),
[score and SFX](contracts/score-and-sfx.md), [package and edits](contracts/package-and-edits.md) and
[quickstart](quickstart.md).

**Tests**: Write each phase's tests first and prove they fail for the intended reason; then make the same
fixtures pass. Default tests use stored score replies, fake provider children, fixture line recordings, stored
helper timing, fixture cleared catalog entries and fixture pins: no live provider call, download, network, helper
execution or real user media. Live/listener checks are separate owner-approved evidence only.

## Format: `[ID] [P?] [Story] (Lane) Description`

`[P]` means the task can run beside the other `[P]` tasks in the listed wave: different files, and every task it
names after "After" is done. A task that joins lanes or needs an unfinished task is not `[P]`. Each agent gets at
most two task IDs per session; tasks are sized for one sitting.

## Path Conventions and ownership

Same lanes and exclusive write ownership as features 001/002 (see [plan.md](plan.md#project-structure)):

| Lane | Exclusive write ownership |
|---|---|
| Core | `Sources/StudioCore/`, `Tests/StudioCoreTests/` |
| Providers | `Sources/StudioProviders/`, `Tests/StudioProvidersTests/` |
| Media | `Sources/StudioMedia/`, `Sources/StudioLoudness/`, `Tests/StudioMediaTests/` |
| App + scripts | `Sources/CamStudio/`, `Tests/CamStudioTests/`, `Package.swift`, `scripts/`, `README.md` |

One writer per lane per shared file. No worker edits another lane's files. `specs/004-audio-production/evidence/`
files are owned by the one task that names each file; `contracts/score-and-sfx.md` wording is edited only by T003.
`specs/001-camstudio-foundation/` and `specs/002-scene-dsl/` are never edited here. Join tasks report other-lane
defects to the owning lane instead of editing across lanes.

## Phase 1: Owner gates and risk spikes

Open product/source choices and compatibility/timing risks are settled before dependent implementation. Spikes
write only their own evidence file (and fixtures where named); no `Sources/` change.

- [x] T001 (Owner) Confirm the [Owner decisions](plan.md#owner-decisions) OD-1–OD-6 and record the chosen options
  (or amendments) with date in `specs/004-audio-production/evidence/owner-decisions.md`; if any choice differs,
  update the affected spec/contracts/plan before dependent work starts (FR-002, FR-003, FR-006, FR-007, FR-008,
  FR-012).
- [x] T002 [P] (Core + App) Compatibility gate spike: build/use an archived pre-004 package reader fixture and
  prove whether a package with `Episode.audio`/score/music/effect references could be opened and saved with its
  audio data stripped. Choose and document the minimal guard (format-version guard or equivalent refusal) that
  protects new packages unmodified while legacy packages still open/export; record exact steps, reader behavior
  and proposed test in `specs/004-audio-production/evidence/R-08-compat.md`. No `Sources/` change (FR-009,
  SC-005). If no safe guard fits, report the blocker to the coordinator/owner before implementation.
- [x] T003 [P] (Providers + App) Score consent and schema spike: compare the proposed one-call `scoreCompose`
  consent wording in [contracts/score-and-sfx.md](contracts/score-and-sfx.md) with the 001 provider contract and
  002 scene approval wording; verify the selected text routes/capability can accept a 120 s schema request without
  a live call; record verdict, exact EN/VI wording and any needed contract edit in
  `specs/004-audio-production/evidence/R-04-score-consent.md`, and update only the consent section of
  [contracts/score-and-sfx.md](contracts/score-and-sfx.md) if confirmed (FR-006, FR-012).
- [x] T004 [P] (Media) Recording/caption timing spike: with synthetic WAV/AIFF line files and stored helper
  `narration.wav`/`timing.json`, prove decode→48 kHz stereo frames→concatenation→`AudioSampleRange`→`ReviewAudio.captions`
  →SRT milliseconds, including wrong count, empty/short line, >30 s totals and Vietnamese text. Record exact
  fixture inputs, measured frames/ranges, expected SRT and chosen bounds in
  `specs/004-audio-production/evidence/R-03-timing.md` (FR-002, FR-004). No `Sources/` change.

**Checkpoint**: Owner decisions are recorded, the compatibility guard is chosen and safe, the score consent/schema
is confirmed, and recording/caption fixture expectations are fixed. If any spike blocks, stop and report before
dependent work.

## Phase 2: Foundational (blocking Core values, schema and fixtures)

Freeze Core audio values, score schema and scope graph first; all other lanes build against these types and
fixtures. Red tests come first and fail for the intended reason.

- [ ] T005 [P] (Core) Create the score fixture corpus (valid scores plus at least 20 single-defect JSON/object
  cases: wrong version, missing/extra/unknown key, bad tempo, empty/too many tracks, bad program, empty/too many
  notes, invalid tick order/range, bad pitch/velocity, over 512 events, over 16 simultaneous notes, over 30 s,
  truncated/oversize, duplicate keys) and `ScoreSchemaTests` asserting exact closed-schema refusal reasons and
  accepted fixtures in `Tests/StudioCoreTests/Fixtures/Audio/Scores/` and
  `Tests/StudioCoreTests/ScoreSchemaTests.swift` (FR-007, SC-002).
- [x] T006 [P] (Core) Create `AudioAssemblyTests` for `EpisodeAudio`, `SoundEffectCue`, snapshot `record` digests,
  validation rules and legacy packages decoding `audio == nil`, in `Tests/StudioCoreTests/AudioAssemblyTests.swift`
  with fixtures under `Tests/StudioCoreTests/Fixtures/Audio/` (FR-009, SC-005; `Episode.audio`,
  `EpisodeAudio.scoreAssetDigest`, `.musicAssetDigest`, `.soundEffectsEnabled`, `.effectCues`, `SoundEffectCue`).
- [ ] T007 [P] (Core) Create `AudioScopedEditTests` for the three audio edit operations: target/dependent/preserved
  artifact sets, first-binding narrator permitted only when voice is nil, music replace/remove, SFX toggle, stale
  base/no-change/invalid voice/invalid music/over-cap cases, in `Tests/StudioCoreTests/AudioScopedEditTests.swift`
  (FR-010, SC-003).
- [ ] T008 [P] (Media) Add the committed media fixture corpus: short synthetic WAV (48 kHz) and AIFF line
  recordings (including a Vietnamese line pair), stored qualified-helper `narration.wav`/`timing.json`, fixture
  cleared SFX catalog/clips with valid manifest hashes, and fixture score/pack expectation data under
  `Tests/StudioMediaTests/Fixtures/Audio/`; verify tests/loaders use only fixtures and no download, real user data
  or live call (FR-002, FR-003, FR-007, FR-008, SC-001, SC-002).
- [ ] T009 (Core) After T005: implement `ScoreV1` closed decode/validation, canonical MIDI bounds and JSON schema
  text in `Sources/StudioCore/AudioScore.swift` and `Sources/StudioCore/AudioSchema.swift`; make T005 green
  (FR-007; `ScoreV1.version`, `tempo`, `tracks`, `notes` rows).
- [ ] T010 (Core) After T006, T009: implement `EpisodeAudio`, `SoundEffectCue`/plan values, `Episode.audio`
  legacy-default decoding, `Episode.record` digest inclusion, and `CutPlan` validation/provenance checks in
  `Sources/StudioCore/AudioAssembly.swift` and `Sources/StudioCore/CutPlan.swift`; make T006 green (FR-007,
  FR-009, SC-002, SC-005). Do not implement the compatibility guard before T002 records it.
- [ ] T011 (Core) After T007, T010: implement the new `setMusic`/`setSoundEffects` edit operations and
  multi-target effect/narration scope resolution in `Sources/StudioCore/ScopedEdit.swift`; make T007 green
  (FR-010, SC-003). Keep existing grade/changeNarrator/replaceScene behavior unchanged.

**Checkpoint**: Core score/audio values, validation, snapshot digests and scope graph compile and green; Media
fixtures exist; other lanes can import `ScoreV1`/`EpisodeAudio` and build against them.

## Phase 3: User Story 1 — Narrate and caption one language edition (Priority: P1) MVP

**Goal**: From an accepted plan, complete one language edition using cleared per-line recordings (or the qualified
stored-helper preset path) with measured captions and a mix; preview/export offline and preserve the other edition
and visuals. **Independent Test**: Fixture plan + cleared fixture line recordings (and separately stored helper
output) complete EN/VI, export both native editions after move/reopen, verify SRT/loudness and byte-identical
preserved artifacts.

- [ ] T012 [P] [US1] (Media) Add `NarrationAssemblyTests` for recording import (line count/order, decode to 48 kHz
  stereo, concat, measured ranges, captions/SRT exact bytes incl. Vietnamese, `.userImport`/cleared provenance,
  refusals: rights not confirmed, unreadable/unsupported/empty/short/>30 s/wrong count) and the stored-helper
  preset path (timing/count/byte/range tamper, unqualified voice refusal, System Voice never accepted) in
  `Tests/StudioMediaTests/NarrationAssemblyTests.swift` (FR-002, FR-003, FR-004, FR-012, SC-001).
- [ ] T013 [P] [US1] (App) Add `AudioCompletionFlowTests` for the editable completion flow: fixture plan ->
  recordings per edition -> readiness/preview/export offline -> save/move/reopen; stored helper path separately;
  EN/VI caption/SRT checks; other edition and all visual media byte-identical; stale/cancel/fail leaves accepted
  state; unqualified/missing pack and preview-only voice show blockers; in
  `Tests/CamStudioTests/AudioCompletionFlowTests.swift` (FR-001, FR-002, FR-003, FR-004, FR-005, FR-011, FR-013,
  SC-001, SC-006).
- [ ] T014 [P] [US1] (Media) After T012: implement per-line recording assembly, measured caption/SRT inputs and
  `.userImport` cleared narration provenance in `Sources/StudioMedia/NarrationAssembly.swift` plus the needed
  `ReviewAudio` encode/source hook; make the recording-import tests in T012 green (FR-002, FR-004).
- [ ] T015 [P] [US1] (Media) After T012: implement the qualified preset generation path over the existing
  `VoicePack.synthesize` helper contract with bounded request/output verification, exact `.preset` provenance,
  timeout/cancel/tamper refusal and unqualified fail-closed behavior in `Sources/StudioMedia/VoicePack.swift` and
  `Sources/StudioMedia/NarrationGeneration.swift`; make the preset tests in T012 green (FR-003, FR-012).
- [ ] T016 [P] [US1] (App) After T013: implement the narration/source and caption completion UI: per-line file
  selection/order, rights affirmation before read, preset/pack offer and disabled reasons, measured caption
  preview, progress/cancel, readiness blockers and recovery, complete EN/VI strings and accessibility labels in
  `Sources/CamStudio/NarrationSourceView.swift`, `Sources/CamStudio/AudioAssemblyView.swift` and
  `Sources/CamStudio/Resources/Localizable.xcstrings` (FR-001, FR-003, FR-011, FR-013, SC-006).
- [ ] T017 [US1] (Media + App join) After T014, T015, T016: wire first-time/changed narration completion through
  `ReviewSession.prepareEdit`/`confirmEdit`, `ReviewWorkspace` and `ReviewExportCommands` readiness/preview;
  make the candidate return created narration/captions/mix assets, pass measured ranges, commit only on scope/head
  match, and keep the other edition/visual bytes unchanged. Make T013 pass and record the run in
  `specs/004-audio-production/evidence/join-us1.md` (FR-001, FR-005, FR-010, FR-011, SC-001).

**Checkpoint**: Fixture EN/VI editions complete, preview and export offline with measured captions/SRT and mixes;
unqualified/missing voices fail closed; unrelated visuals/other edition stay unchanged.

## Phase 4: User Story 2 — Add locally rendered music and cleared sound effects (Priority: P2)

**Goal**: Provider-composed bounded score (one shown call) rendered with the pinned music pack, deterministic
cleared SFX plan, both mixes rebuilt and ready; no music is an explicit choice; invalid/missing/declined cases
publish nothing. **Independent Test**: Fixture edition + stored score reply/fake provider + fixture cleared SFX
catalog; inspect MIDI/music/cues/mixes/exports/loudness; repeat missing pack/unsupported program/route loss/decline/
invalid score/over-cap plan.

- [ ] T018 [P] [US2] (Providers) Add `ScoreCompositionTests` with fake child and stored replies: stdin payload/
  schema/bounds, exactly one call cap, consent data/route/cap disclosure, no attachments/tools, decline/cancel
  sends nothing, route loss/qualification loss/timeout/unknownCompletion/truncated/fence/prose/unknown-key/
  over-limit refusal, and no reuse of another purpose's consent in
  `Tests/StudioProvidersTests/ScoreCompositionTests.swift` (FR-006, FR-007, FR-012, SC-004).
- [ ] T019 [P] [US2] (Media) Add `MusicRenderTests` and `SoundEffectPlanTests`: score validation→canonical MIDI→
  verified pack render, missing/tampered/unsupported-program block, provenance, no partial render; catalog
  manifest/hash verification, deterministic ≤32 cues with fixed tags/gains/anchors and over-cut skipping, disabled
  clears, invalid/tampered/over-cap/cue-fit refusal; four mix combinations (narration, +music, +effects, +both)
  meet −23 LUFS ±0.5 and ≤−1 dBTP and ducking, in `Tests/StudioMediaTests/MusicRenderTests.swift` and
  `Tests/StudioMediaTests/SoundEffectPlanTests.swift` (FR-007, FR-008, FR-011, SC-002).
- [ ] T020 [P] [US2] (App) Add `MusicSfxFlowTests` for stored score consent/apply, explicit no-music path, pack
  offer/install/unsupported program, SFX toggle deterministic plan, both edition mixes/readiness/export offline,
  route missing/declined/uncertain/invalid score publishes nothing, in `Tests/CamStudioTests/MusicSfxFlowTests.swift`
  (FR-006, FR-007, FR-008, FR-011, SC-002, SC-004).
- [ ] T021 [P] [US2] (Providers) After T018, T009: implement the `scoreCompose` operation over the existing text
  runner using Core's closed schema/validation, add `ProviderPurpose.scoreCompose` text capability/cap-1 admission
  and exact consent fields in `Sources/StudioProviders/ScoreComposition.swift` and
  `Sources/StudioProviders/ProviderRoute.swift`; make T018 green (FR-006, FR-007; [score contract](contracts/score-and-sfx.md)).
- [ ] T022 [P] [US2] (Media) After T019, T010: implement cleared catalog manifest verification, the deterministic
  `SoundEffectPlanner` and `ReviewAudio` cue/mix hooks in `Sources/StudioMedia/SoundEffectPlan.swift` and
  `Sources/StudioMedia/ReviewAudio.swift`; make the SFX/mix tests in T019 green (FR-008, FR-011).
- [ ] T023 [P] [US2] (Media) After T019, T021: implement score/music provenance, pinned-pack/unsupported-program
  checks and the `setMusic`/SFX candidate path in `Sources/StudioMedia/ReviewScore.swift`,
  `Sources/StudioMedia/MusicPack.swift` and `Sources/StudioMedia/SelectiveRender.swift`; make `MusicRenderTests`
  green (FR-007, FR-009, FR-010).
- [ ] T024 [P] [US2] (App + scripts) After T001, T008: add the owner-approved cleared SFX catalog resources,
  manifest, per-file provenance/licence records and release verification in
  `Sources/CamStudio/Resources/SoundEffects/`, `scripts/release.sh` and evidence ownership notes; verify no
  third-party/unprovenanced asset can ship (FR-008, FR-012, SC-002, OD-3).
- [ ] T025 [US2] (App join) After T021, T022, T023, T024: implement the score consent sheet/session, music pack
  install/unsupported-program prompts, no-music action, SFX toggle, both-edition mix/readiness/preview wiring in
  `Sources/CamStudio/ScoreComposeSheet.swift`, `AudioAssemblyView.swift`, `ReviewSession.swift`,
  `ReviewWorkspace.swift` and `ReviewExportCommands.swift`; make T020 pass and record
  `specs/004-audio-production/evidence/join-us2.md` (FR-006, FR-007, FR-008, FR-011, SC-002, SC-004).

**Checkpoint**: Stored score+SFX flow updates both mixes and exports with correct loudness; missing/tampered pack,
declined/cancelled/uncertain route, invalid score and over-cap effects accept nothing and make no unauthorized
calls.

## Phase 5: User Story 3 — Change one audio part without disturbing the rest (Priority: P3)

**Goal**: Scoped narrator/music/SFX edits on a completed cut change only targets and dependents; undo/redo,
reopen/offline export and stale/cancel/fail preserve unrelated accepted bytes. **Independent Test**: Completed
two-edition fixture; apply EN narrator replacement, score replacement, music removal and SFX toggle; compare all
accepted media digests; undo/redo after save; reopen offline and export; stale/cancel/fail cases.

- [ ] T026 [P] [US3] (Media) Add `AudioSelectiveRenderTests`: EN narrator replacement preserves VI edition,
  visuals, score, music and effects byte-identically; setMusic replace/remove preserves visuals/narrations/
  captions/effects; setSoundEffects toggle preserves visuals/narrations/captions/score/music; asset dedupe same
  digest different provenance refused; stale/cancel/fail/uncertain candidate changes nothing; in
  `Tests/StudioMediaTests/AudioSelectiveRenderTests.swift` (FR-010, SC-003).
- [ ] T027 [P] [US3] (App) Add `AudioEditFlowTests`: scope preview before apply, prepare/confirm for all three
  audio edits, undo/redo after save, reopen offline readiness/export, competing save/stale window rejection,
  preserved-edition caption/SRT/mix byte identity checks in `Tests/CamStudioTests/AudioEditFlowTests.swift`
  (FR-010, FR-011, SC-003, SC-005).
- [ ] T028 [US3] (Media) After T026, T023: implement the full selective-render paths for new music/SFX operations and
  first-binding narrator completion, created-asset admission, preserved-byte checks and stale/cancel guards in
  `Sources/StudioMedia/SelectiveRender.swift`; make T026 green (FR-010, SC-003).
- [ ] T029 [US3] (App join) After T027, T028: wire audio edit scope previews and confirm/undo/redo/reopen in
  `Sources/CamStudio/PromptEditView.swift`, `ReviewSession.swift` and `ReviewWorkspace.swift`; make T027 pass and
  record `specs/004-audio-production/evidence/join-us3.md` (FR-010, FR-011, SC-003, SC-005).

**Checkpoint**: Every reference audio edit preserves unaffected media byte-for-byte; undo/redo/reopen/export
readiness are exact; stale, failed and cancelled work never publishes.

## Phase 6: User Story 4 — See clear rights, consent and blocked states (Priority: P4)

**Goal**: Every source/download/provider gate, rights affirmation, refusal reason and recovery is visible in
EN/VI, accessible, fail-closed and free of silent substitutions. **Independent Test**: Consent/rights/negative
pack/helper fixtures with zero unauthorized reads/calls, distinct reasons and unchanged accepted state.

- [ ] T030 [P] [US4] (App) Add `AudioConsentTests` for recording rights before any file read and declining
  (no read, no change), pack source/size/terms before download and decline, unqualified preset disabled, System
  Voice export block, score consent decline/cancel/route loss/timeout/unknown zero extra calls, corrupted/tampered
  pack/effect/helper refusal, distinct EN/VI text/recovery and no silent substitution in
  `Tests/CamStudioTests/AudioConsentTests.swift` (FR-003, FR-006, FR-012, FR-013, SC-004, SC-006).
- [ ] T031 [P] [US4] (Media) Add `AudioPackNegativeTests` for helper timing/count/byte/tamper/timeout, provenance
  mismatch and wrong asset kind/export use, pack changed hash/unsupported program, catalog tamper/unknown tag/
  clip overflow, and no partial asset admission in `Tests/StudioMediaTests/AudioPackNegativeTests.swift`
  (FR-003, FR-007, FR-008, FR-012, SC-004).
- [ ] T032 [US4] (Media) After T031, T015, T022, T023: implement/refine fail-closed negative validation, exact
  provenance checks and distinct recovery reasons across `NarrationAssembly.swift`, `VoicePack.swift`,
  `SoundEffectPlan.swift`, `ReviewScore.swift` and `MusicPack.swift`; make T031 green (FR-003, FR-007, FR-008,
  FR-012).
- [ ] T033 [US4] (App) After T030, T032: implement the rights/consent/pack-offer/blocked/error/recovery UI and
  complete EN/VI strings across `AudioAssemblyView.swift`, `NarrationSourceView.swift`, `ScoreComposeSheet.swift`
  and readiness views; make T030 green (FR-001, FR-012, FR-013, SC-006).
- [ ] T034 [US4] (App join) After T033: run the T030/T031 consent/rights/failure matrix plus existing
  preview/export readiness regression; confirm zero unauthorized reads/calls and no silent fallback; record
  `specs/004-audio-production/evidence/join-us4.md` (SC-004, SC-006).

**Checkpoint**: Every gate shows its exact source/route/cap/size/terms, every refusal is distinct in EN/VI and
recoverable, and fixtures prove no unauthorized read/call/substitution.

## Phase 7: Polish, measurements and release join

- [ ] T035 [P] (App + scripts) Extend release/build checks for the SFX manifest/provenance, voice/music pack pins
  and unqualified helper state, and document the audio workflow/limits/blocks for users in `scripts/release.sh`,
  `scripts/build-app.sh` (if resource list changes) and `README.md` (FR-003, FR-007, FR-008, FR-012, SC-007).
- [ ] T036 [P] (Media + App) Record target-Mac measurements for fixture recording import/caption/mix, score
  render with the opt-in real music pack, preview/export wall time and peak RSS/disk in
  `specs/004-audio-production/evidence/measurements.md`; mark unmeasured/unavailable items unverified
  (SC-002, SC-007).
- [ ] T037 (App) Run [quickstart](quickstart.md#3-native-ui-checks) native UI QA on a clean dedicated profile in
  EN/VI × Light/Dark, keyboard, focus, VoiceOver, small/large windows and empty/loading/error/disabled/cancel
  states; record actual and blocked checks in `specs/004-audio-production/evidence/native-qa.md` (FR-013,
  SC-006).
- [ ] T038 (Owner + Media) Only if separately approved, run owner-gated qualification: VieNeu signed helper
  offline arm64 EN/VI generation, exact rights/licence and native listener/intelligibility results
  (`evidence/vieneu-qualification.md`), and/or a live text route score proof with route/CLI identity, consent/call
  count and redacted structural outcome (`evidence/score-live.md`). If not run, keep the path disabled and record
  unverified; fixtures never authorize live calls or listener claims (FR-003, FR-006, FR-014, SC-004, SC-007).
- [ ] T039 (Release join) After T035–T038 and all story joins: run foreground `swift build`, full `swift test`,
  the artifact check and every [quickstart](quickstart.md) section; verify legacy packages/new format guard,
  existing 001–003 tests and export/provider/style gates stay green; list shipped, held-back and unverified items
  in `specs/004-audio-production/evidence/final.md` (SC-001–SC-007).

## Dependencies and Execution Order

- **Phase 1 first**: T001 gates all choices; T002, T003, T004 can run in parallel after T001. If T002 finds no safe
  compatibility guard, stop and report before T010/T017. T003's confirmed wording updates the score contract
  before T021/T025.
- **Phase 2**: red tests/fixtures T005–T008 can run in parallel; T009 follows T005; T010 follows T006+T009; T011
  follows T007+T010. Core values must compile before any story implementation.
- **US1**: T012/T013 tests can start after Phase 2; T014/T015/T016 run after T012/T013 prerequisites with disjoint
  files; T017 joins Media+App and is the only writer for shared session/readiness files in this phase.
- **US2**: T018–T020 tests after Phase 2; T021–T024 implement disjoint lane files after their test tasks; T025 joins
  App UI/session and is the only writer for shared App files in this phase. Run US2 after US1's T017 or in parallel
  only on disjoint files; shared `SelectiveRender.swift` waits for T017.
- **US3**: T026/T027 after US1+T023 (music path exists); T028 follows T026+T023; T029 joins App after T027+T028.
- **US4**: T030/T031 tests after their story paths exist; T032/T033 implementation in disjoint lanes; T034 joins.
- **Polish**: T035/T036 can run in parallel once implementations land; T037/T038/T039 are serial joins/evidence.

## Parallel Examples

- Phase 1: T002, T003, T004 run together in Core/App, Providers/App and Media lanes respectively.
- Phase 2: T005, T006, T007 (Core tests/fixtures) and T008 (Media fixtures) are [P]; T009 can start while Media
  fixtures are being written.
- US1: T012 (Media tests), T013 (App tests) and T016 (App view skeleton, once T013's fixture contract is agreed)
  are independent; T014/T015 write different Media files.
- US2: T018 Providers tests, T019 Media tests, T020 App tests, then T021/T022/T023/T024 on different files/lanes;
  T025 joins.
- US3/US4: test tasks run in parallel by lane before implementation; join tasks are serial.

## Implementation Strategy

### MVP First

Phases 1–2 and US1: complete an edition from cleared per-line recordings (or a separately qualified stored helper
path), measure captions/SRT, build the mix and export offline while preserving the other edition and visuals. This
is independently useful and is the minimum user-visible fix for prompt-to-video. It is not a release claim for
VieNeu quality, live provider calls or SFX/music licensing.

### Incremental Delivery

Add US2 music/SFX (stored score reply, fake provider, fixture catalog first), then US3 scoped audio edits and
reopen/undo/redo, then US4 consent/rights/failure surfaces. Finish with release checks, measurements, native QA
and owner-gated qualification. Any owner decision change updates contracts/spec first; any unverified qualification
keeps that source disabled rather than silently substituting.
