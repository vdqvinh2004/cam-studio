---
description: "Implementation tasks for CamStudio Foundation"
---

# Tasks: CamStudio Foundation

**Input**: [spec](spec.md), [plan](plan.md), [research](research.md), [data model](data-model.md),
[document/UI contract](contracts/document-and-ui.md), [provider contract](contracts/provider.md),
[media contract](contracts/media.md), [quickstart](quickstart.md).

**Tests**: Write each phase's requested tests first. Prove red for the intended behavior, then green
with the same fixture. No live inference, pack downloads or real installs in default tests.

## Format: `[ID] [P?] [Story] Description`

`[P]` means independently runnable in the stated wave after its listed dependencies, on different
files. A task that joins lanes or needs an unfinished task in its wave is not marked `[P]`.

## Path Conventions

| Lane | Exclusive write ownership |
|---|---|
| Core | `Sources/StudioCore/`, `Tests/StudioCoreTests/` |
| Providers | `Sources/StudioProviders/`, `Tests/StudioProvidersTests/` |
| Media | `Sources/StudioMedia/`, `Sources/StudioLoudness/`, `Tests/StudioMediaTests/` |
| App + scripts | `Sources/CamStudio/`, `Tests/CamStudioTests/`, `Package.swift`, `Package.resolved`, `scripts/`, `README.md`, `SECURITY.md` |

One writer per lane. No worker edits another lane's files; the App/scripts lane lands shared target
changes before dispatching work that needs them. If using three workers, combine Core + Providers on
one worker and run those tasks serially for that worker.

## Phase 1: Setup (Shared Infrastructure)

**Purpose/owner**: One App/scripts writer owns setup. Wait for the external CamKit document-app tag
before certifying build checks. Do not substitute an older version or fork. T002/T003 may be prepared
before dependency resolution, but the setup checkpoint waits for all three tasks.

- [X] T001 Create Swift 6 arm64/macOS 27 targets and test targets in `Package.swift`; verify the released CamKit document app tag, pin exact `0.9.0`, resolve and commit `Package.resolved`; explicitly exclude helper/evidence paths from compilation (constitution I, Platform and Release).
- [X] T002 Prepare document identity/type, current SDK stamp and pinned source/bundle checks in `Sources/CamStudio/Info.plist` and `scripts/build-app.sh`; stage `.build/app/CamStudio.app` and record the exact 0.9.0 checker invocation (FR-001, FR-013).
- [X] T003 Create app-owned icon source and generation script using CamKit orange document-app convention in `Sources/CamStudio/Resources/AppIcon.icon` and `scripts/make-app-icon.swift` (constitution I, Platform and Release).

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose/owners**: Freeze shared types and admission boundaries. Core owns accepted values; Providers
owns subprocess trust, Media owns media admission, App owns package IO. Tests T004–T007 can start
together; T008 lands first, then T009–T011 can run together. Use temporary synthetic data only.

- [X] T004 [P] Add schema, package graph, revision and unsafe-media value tests in `Tests/StudioCoreTests/ProjectModelTests.swift` (FR-007, FR-015).
- [x] T005 [P] Add fake child cases for stdin, denied spawn, bounds, redaction, terminal/late return, cancellation, owned cleanup and blocked relaunch on uncertain ownership in `Tests/StudioProvidersTests/ProcessContractTests.swift` (FR-011, FR-012, SC-005).
- [x] T006 [P] Add import-boundary tests for decodes, misleading extensions, orientation, rights, file size and stable hashes in `Tests/StudioMediaTests/MediaAdmissionTests.swift` (FR-003, FR-004, FR-007).
- [x] T007 [P] Add malformed/newer package, path and wrapper limits, stale writer (including same-head undo/redo), interrupted save, move/reopen and undo/autosave fixture tests in `Tests/CamStudioTests/PackageIOTests.swift` (FR-001, FR-007, FR-015, SC-004).
- [X] T008 Implement shared values, package graph validation and immutable accepted revisions in `Sources/StudioCore/ProjectModel.swift` and `Sources/StudioCore/PlanModel.swift` (FR-002, FR-007, FR-015). Implement `Project.formatVersion`, `Project.id`, `Project.headRevisionID`, `Project.saveToken`, `Project.episodeIDs`, `Revision.id`, `Revision.parentID`, `Revision.snapshot`, `Asset.digest`, `Asset.kind`, `Asset.provenance` and `Asset.exportUse` as defined in [data-model.md](data-model.md).
- [x] T009 [P] Implement provider interfaces, consent gate and bounded owned child runner (stdin, fixed argv, fresh scratch, env/tool policy, concurrent drains, timeout/cancel) and persisted conservative live admission in `Sources/StudioProviders/ProviderRoute.swift` and `Sources/StudioProviders/ProviderProcess.swift`; enforce [data-model.md](data-model.md)'s `Attempt.consent`, `ProviderRoute.identity` and `ProviderRoute.availability` (FR-010–012, SC-005).
- [x] T010 [P] Implement admitted media import with byte/decode bounds, actual hashes and rights handling in `Sources/StudioMedia/MediaAdmission.swift`, applying [data-model.md](data-model.md)'s `Asset.digest`, `Asset.kind`, `Asset.provenance` and `Asset.exportUse` (FR-003, FR-004, FR-007).
- [x] T011 [P] Implement coordinated package read/snapshot/save with optimistic disk-base check, validated layout and bounded traversal in `Sources/CamStudio/StudioDocument.swift` and `Sources/CamStudio/ProjectPackageIO.swift` (FR-001, FR-007, FR-015, SC-004). Enforce [data-model.md](data-model.md)'s `Project.formatVersion`, `Project.headRevisionID`, `Project.saveToken` and `Revision.snapshot` across load and save.

**Checkpoint**: Core values and contracts compile in all lanes. Corrupt, late and untrusted inputs
cannot touch the last accepted revision. Native undo/save verification continues in US1.

## Phase 3: User Story 1 - Make a bilingual product review from a prompt (Priority: P1)

**Goal**: Preview, save and export the portrait cut in either narration language.

**Independent Test**: From the US1 prompt fixture, deliver the saved portable project and playable
MP4/SRT pair per language; prove chosen photo/native fallback and refusal for preview-only voice.

**Owners**: Core plan domain; Providers text/stills adapters; Media render/audio/export; App native
shell, prompt/cut and integration. Tests T012–T015 run together. First implementation wave is
T016/017/019/023; use foundation types and contract fakes while lane peers implement behavior.

### Tests for User Story 1

- [x] T012 [P] [US1] Test three-to-five-shot plan validation, duration, claims, malformed layers and shared locale editions in `Tests/StudioCoreTests/CutPlanTests.swift` (FR-002, FR-004, SC-001).
- [x] T013 [P] [US1] Test expected provider terminal envelopes, strict plan/intent decode and conditional Codex PNG handoff without network in `Tests/StudioProvidersTests/ProviderArtifactTests.swift` (FR-002, FR-003, FR-011, FR-012, SC-005).
- [x] T014 [P] [US1] Test media contract with synthetic stills, clearance fixtures, caption Unicode/timing, score/mix levels, pack refusal/drain and MP4/SRT publication and cancellation in `Tests/StudioMediaTests/ReviewExportTests.swift` (FR-003–006, SC-001, SC-002).
- [x] T015 [P] [US1] Test document shell open/reopen, no-provider choice, two-language export, consent, cancellation and no release fixture-provider entry in `Tests/CamStudioTests/ReviewWorkflowTests.swift` (FR-001–004, FR-006, FR-007, FR-011, FR-012, SC-001).

### Implementation for User Story 1

- [x] T016 [P] [US1] Validate product brief/claims, shots, shared timeline and editions in `Sources/StudioCore/CutPlan.swift`, enforcing [data-model.md](data-model.md)'s `Episode.id`, `Episode.brief`, `Episode.shots`, `Episode.editions`, `Shot.id`, `Shot.range` and `Shot.visual` (FR-002–004, SC-001).
- [x] T017 [P] [US1] Implement gated CLI text plan/edit adapter, independent terminal outcomes and strict candidate decoding in `Sources/StudioProviders/TextPlanning.swift` (FR-002, FR-011, FR-012, SC-005). Ineligible routes, including a route lacking supported stdin or isolation, stay off.
- [x] T018 [US1] Implement separate conditional Codex built-in still adapter and constrained PNG handoff in `Sources/StudioProviders/CodexStills.swift` (after T017; FR-003, FR-011, SC-005); block route activation pending specific proof, never use the skill's paid fallback.
- [x] T019 [P] [US1] Implement deterministic photo-motion/product templates, typed native layer rendering and photo/native-only mode in `Sources/StudioMedia/ShotRenderer.swift` (FR-002, FR-003, SC-001).
- [x] T020 [US1] Implement cleared recording stems, script cue timing, bounded MIDI to sampler, pinned FluidR3 GM and vetted sound effects, ducked mix and two-pass R128 metering in `Sources/StudioMedia/ReviewAudio.swift` and `Sources/StudioLoudness/` (after T019; FR-004, FR-005, SC-002). Apply [data-model.md](data-model.md)'s `Episode.editions`, `CaptionCue.text` and `CaptionCue.range`.
- [x] T021 [US1] Implement private-only System Voice preview and optional VieNeu v3 Turbo pack consent, pinned verification and atomic activation in `Sources/StudioMedia/VoicePack.swift`; deliver pinned arm64 torch-free ONNX CPU helper source/lock and bounded narration integration under `Sources/StudioMedia/VoiceRuntime/` (after T020; FR-004). Keep unqualified preset/runtime builds disabled. Enforce [data-model.md](data-model.md)'s `Asset.exportUse` and `Asset.provenance` at the preview/accepted-audio boundary.
- [x] T022 [US1] Implement streamed AVFoundation export, checked video/audio and SRT, declared output bounds, and atomic no-replace publication in `Sources/StudioMedia/ReviewExport.swift` (after T019–021; FR-004–006, SC-001, SC-002). Use [data-model.md](data-model.md)'s `CaptionCue.text` and `CaptionCue.range` for sidecars.
- [x] T023 [P] [US1] Add native Dock/document lifecycle, active-window commands, undo-driven autosave and prompt/cut screen with cleared media import, EN/VI edition, provider consent/progress/cancel, and private preview choice in `Sources/CamStudio/CamStudioApp.swift` and `Sources/CamStudio/ReviewView.swift` (FR-001–004, FR-012, FR-014).
- [x] T024 [US1] Wire planning, still/fallback, scoped attempt lifecycle and accepted revision commit to the document in `Sources/CamStudio/ReviewSession.swift` (after T016–T023; FR-002, FR-003, FR-007, FR-011, FR-012, FR-015). Enforce [data-model.md](data-model.md)'s `Attempt.id`, `Attempt.status`, `Attempt.consent` and `Revision.snapshot`; stale/failed jobs never publish.
- [x] T025 [US1] Wire local preview/export, audio pack consent, rights and language feedback into the active document in `Sources/CamStudio/ReviewExportCommands.swift` (after T022–T024; FR-001, FR-004–006, FR-014, SC-001–002).
- [x] T026 [US1] Run US1 app fixture from prompt through reopen and both native exports with the fixture harness in `Tests/CamStudioTests/Fixtures/ReviewFixture.swift`; record playback and preview-only denial with the checks in [quickstart.md](quickstart.md) (after T025; SC-001, SC-002, SC-004).

## Phase 4: User Story 2 - Change only the requested part (Priority: P2)

**Goal**: Validate, preview and commit a grade/voice edit, retaining unaffected bytes and safe undo.

**Independent Test**: Open a prebuilt US2 cut, run both edits, compare unrelated hashes, undo/redo and
reopen, then inject a losing or cancelled attempt. No live service or US3/US4 setup required.

**Owners**: Core invalidation, Media scoped output generation, App edit sheet and job commit.

- [x] T027 [P] [US2] Test edit ID scopes, transitive invalidation, fingerprint stability and stale commit decisions in `Tests/StudioCoreTests/ScopedEditTests.swift` (FR-008, SC-003).
- [x] T028 [P] [US2] Test native scoped re-render and no unrelated byte changes for grade/voice edits in `Tests/StudioMediaTests/SelectiveRenderTests.swift` (FR-008, SC-003).
- [x] T029 [P] [US2] Test edit confirmation, cancellation, stale-on-reopen, Undo and Redo from a prepared package in `Tests/CamStudioTests/PromptEditTests.swift` (FR-001, FR-008, FR-012, FR-015, SC-003).
- [x] T030 [P] [US2] Implement validated edit operations, scoped graph and accepted cache lookup in `Sources/StudioCore/ScopedEdit.swift` (after test wave; FR-008, SC-003). Implement [data-model.md](data-model.md)'s `EditIntent.baseRevisionID`, `EditIntent.scope`, `Artifact.fingerprint` and `Artifact.dependencies`.
- [x] T031 [P] [US2] Implement grade-only and voice-only downstream render operations behind the shared scope contract in `Sources/StudioMedia/SelectiveRender.swift` (after test wave, reuses US1 media interfaces; FR-008, SC-003).
- [x] T032 [US2] Show scoped preview/confirmation, preserve app/job epoch and disk-head checks, and register undo/redo across accepted revisions in `Sources/CamStudio/PromptEditView.swift` and `Sources/CamStudio/ReviewSession.swift` (after T030–T031; FR-001, FR-008, FR-012, FR-015, SC-003). Enforce [data-model.md](data-model.md)'s `EditIntent.baseRevisionID`, `Attempt.id` and `Revision.snapshot`.

## Phase 5: User Story 3 - Make episode two with the same canon (Priority: P3)

**Goal**: Continue from approved canon in the moved package; keep original episode and approval intact.

**Independent Test**: Start from supplied episode-one package, move it offline, generate episode two,
compare approved IDs and hashes, reject conflicting proposal, assert episode one stays unchanged.

**Owners**: Core canon and conflict rules; App workflow and portable package integration.

- [x] T033 [P] [US3] Test typed canon retrieval, conflicts, explicit approval and immutable old episode pointers in `Tests/StudioCoreTests/CanonTests.swift` (FR-007, FR-009, SC-004).
- [x] T034 [P] [US3] Test portable two-episode workflow, reject conflict and preserve the old episode by bytes in `Tests/CamStudioTests/SeriesWorkflowTests.swift` (FR-007, FR-009, SC-004).
- [x] T035 [US3] Implement approved canon retrieval, deliberate approval and conflict checks in `Sources/StudioCore/Canon.swift` (after T033; FR-009, SC-004). Implement [data-model.md](data-model.md)'s `CanonFact.id`, `CanonFact.status`, `CanonFact.value`, `Episode.canonRevisionID` and `Project.episodeIDs`.
- [x] T036 [US3] Integrate separate canon review and episode-two creation with portable snapshot IO in `Sources/CamStudio/SeriesView.swift` and `Sources/CamStudio/ProjectPackageIO.swift` (after T034–T035 and US1 package start; FR-007, FR-009, SC-004). Enforce [data-model.md](data-model.md)'s `Episode.canonRevisionID` and `CanonFact.status` at commit.

## Phase 6: User Story 4 - Know what is connected and stay up to date (Priority: P4)

**Goal**: Honest provider status and notices in CamKit Settings, complete EN/VI, safe default-on updates.

**Independent Test**: Fresh test profile with mixed CLI and update fixtures: show terms/status, daily
check then persisted opt-out, refused/busy update remains untouched, accepted candidate retains backup.

**Owners**: Providers detection/eligibility; App/scripts Settings, localization, updater and release tools.

- [x] T037 [P] [US4] Test installed/missing/old CLI detection and distinct account/capability/billing gates with no account query at discovery in `Tests/StudioProvidersTests/ProviderDetectionTests.swift` (FR-010, FR-011, SC-005).
- [x] T038 [P] [US4] Test first-run terms, localized three-provider settings, disabled/error state and keyboard-accessible navigation in `Tests/CamStudioTests/SettingsTests.swift` (FR-010, FR-014, SC-005, SC-007).
- [x] T039 [US4] Test default/persisted daily throttling, no pre-consent download, busy/deferred installs and negative release trust fixtures in `Tests/CamStudioTests/UpdateSafetyTests.swift` (FR-013, SC-006).
- [x] T040 [P] [US4] Implement trusted installed CLI discovery and fail-closed eligibility/status evidence in `Sources/StudioProviders/ProviderDetection.swift` (after T037; FR-010, FR-011, SC-005). Implement [data-model.md](data-model.md)'s `ProviderRoute.identity` and `ProviderRoute.availability`.
- [x] T041 [P] [US4] Implement CamKit document-app Settings, first-run notice plus Providers links and status using injected discovery in `Sources/CamStudio/StudioSettings.swift` (after T038; FR-010, FR-014, SC-005, SC-007). Implement [data-model.md](data-model.md)'s `AppPreferences.language`.
- [x] T042 [US4] Wire CamKit update policy, persisted prefs, install deferral, confirmation and checked fallback/rollback UI in `Sources/CamStudio/StudioUpdates.swift` (after T039, T041; FR-013, SC-006). Implement [data-model.md](data-model.md)'s `AppPreferences.autoCheckUpdates` and `AppPreferences.lastAutomaticCheck` without diverging from shared behavior.
- [x] T043 [US4] Stage the pinned optional voice helper without network installs and sign nested runtime code before the bundle in `scripts/build-voice-runtime.sh` and `scripts/release.sh`; implement `--verify-only`, archive/SHA-256 and both exact CamKit checks before and after archive (after T002, T021; FR-004, FR-013, SC-006); do not publish.
- [x] T044 [US4] Connect real detection/status to Settings without enabling unqualified routes; finish and validate English/Vietnamese strings, states, accessibility and CamLanguage in `Sources/CamStudio/StudioSettings.swift` and `Sources/CamStudio/Resources/Localizable.xcstrings` (after T040–T042; FR-010, FR-011, FR-014, SC-005, SC-007).

## Phase 7: Polish & Cross-Cutting Concerns

**Purpose/owners**: Separate lane evidence, then App/scripts verifies shipped shape. No real charges,
account work or distribution absent separate authorization. Keep persistent evidence free of secrets.

- [x] T045 [P] Add reproducible fixture measurement/inspection in `scripts/measure-fixture.sh` and `Tests/CamStudioTests/FixtureMeasurementTests.swift`; record cold/warm stage time, render speed, peak memory and disk/cache as in [quickstart.md](quickstart.md) (FR-016, SC-008). Evidence: [fixture measurement](../../Tests/CamStudioTests/Evidence/fixture-measurement.md).
- [ ] T046 [P] Record exact installed-version isolation, terms/eligibility, no-paid-extras and route evidence in `Tests/StudioProvidersTests/Evidence/provider-qualification.md`. Run separately authorized live text and still proofs only after gates; at least one text route required for live prompt claim. Leave unverifiable routes disabled (FR-003, FR-010–012, FR-016, SC-005, SC-008).
- [ ] T047 [P] Verify exact score bank, effects, labels/assets and optional preset/payload licensing, encoded loudness, bilingual listener results and real Mac playback; capture permitted measurements and rights in `Tests/StudioMediaTests/Evidence/media-qualification.md`. Do not claim unqualified voice pack support (FR-003–006, FR-016, SC-001, SC-002, SC-008).
- [ ] T048 Run native Cua-driver matrix and record staged-build screenshots and behavior evidence in `Tests/CamStudioTests/Evidence/native-qa.md` (after T044–T045 and US1–3 integration; FR-001, FR-014, FR-016, SC-007).
- [x] T049 Run isolated valid/invalid signed update and rollback qualification; document check/download, provider/asset consent, privacy, first-launch trust and manual restore in `Tests/CamStudioTests/Evidence/release-qa.md`, `README.md` and `SECURITY.md` (after T042–T043, T048; FR-011, FR-013, FR-016, SC-006).
- [ ] T050 Run final [quickstart.md](quickstart.md) regression with the pinned build, cross-check all evidence and publish only the qualification summary in `Tests/CamStudioTests/Evidence/acceptance.md`; flag every missing release gate, do not publish builds (after T045–T049; FR-016, SC-001–008).

## Dependencies & Execution Order

- **Setup → foundations → story work → acceptance.** App/scripts owns T001–T003 serially. T004–T007
  are a red test wave, T008 core vocabulary/validation, T009–T011 parallel boundary implementation.
- **US1**: four-way T012/T013/T014/T015, then T016/T017/T019/T023. Providers and Media iterate in
  their own directories before T024–T026 integration. Fixture path works without live credentials.
- **US2**: independent test waves T027/T028/T029 and two-way T030/T031, then T032. Uses US1 shared
  rendering and document contracts, but test independently from a prepared saved package.
- **US3**: T033/T034 independent red tests once foundation is in place. Core T035 need not wait for
  US2, but App T036 follows US1 and App's US2 changes if they run on the same lane. Verify from a
  prepared package, not by requiring US1 online generation or US2 execution.
- **US4**: T037 and T038 can start together after foundation; App runs T039 after T038. T040 and T041
  start independently once their tests are in place and the writers are free. T042 uses Settings and
  T044 joins real status. T043 follows the Media helper handoff. Preserve a single writer for
  App/scripts across story phases; other lanes can work ahead on disjoint paths.
- **Polish**: T045/T046/T047 are parallel; App does T048/T049 then closes with T050. Without vendor
  permission, report blocked live qualification rather than waiting or changing the route.

## Implementation Strategy

### MVP First (User Story 1 Only)

Prove the offline prompt fixture → native export → reopen path first. A fixture is a milestone, not
an authorized subscription product release. Live text, CLI status, continuity, scoped edits, actual
Mac QA and release checks remain required for the full feature.

### Incremental Delivery

Complete the scoped edit and then series canon workflows; integrate the provider/status and update
shell without coupling live calls to launch. Finish proofs before calling the feature release-ready.

### Parallel Team Strategy

Normally four lanes: Core (values, edits, canon), Providers (runner, text/stills, detection), Media
(import/render/voice/audio/export), App + scripts (document, settings, updater, build/release/QA).
Land the common contracts before parallel implementation. Merge at explicit join tasks, not by
concurrent edits to `Package.swift`, document IO or App integration files.
