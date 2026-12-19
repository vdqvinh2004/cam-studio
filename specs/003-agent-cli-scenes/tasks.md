---
description: "Implementation tasks for the SceneV1 agent CLI and skill"
---

# Tasks: SceneV1 agent CLI and skill

**Input**: [spec](spec.md), [plan](plan.md), [research](research.md), [data model](data-model.md),
[CLI](contracts/cli.md), [confirmation](contracts/confirmation.md), [reload](contracts/app-reload.md) and [quickstart](quickstart.md).

**Tests**: Start each behavior with a failing stored fixture or native test, then make it pass. Use only synthetic assets and no live provider/agent calls. Never execute model-authored content. A test may not grant production rights, app approval or style release.

## Format and ownership

`- [ ] Tnnn [P?] [USn?] (Lane) Action with paths`. `[P]` means listed dependencies are done and writes are disjoint from the other runnable tasks. Use the [plan ownership](plan.md#project-structure), one writer per shared file. Reserve `Package.swift` and script edits for joins. Document fixture/evidence ownership is per task below.

## Phase 1: Setup and risk gates

- [ ] T001 (Owner) Review and, if approved, ratify the [separate proposed amendment](plan.md#proposed-constitution-amendment--owner-approval-required) through normal governance in `.specify/memory/constitution.md`; record the decision in `specs/003-agent-cli-scenes/evidence/owner-gate.md`. Stop implementation if denied or pending (FR-005, FR-008, FR-010, FR-011).
- [ ] T002 [P] (App) After T001, prove the native dirty/clean baseline, undo/autosave and atomic-replacement notification behavior with synthetic `Document` fixtures in `Tests/CamStudioTests/ExternalBaselineSpikeTests.swift`; record pass/block in `specs/003-agent-cli-scenes/evidence/R-03-reload.md`. Do not implement a reload that manufactures a saved state (FR-007, FR-008, SC-005).
- [ ] T003 [P] (Project) After T001, prove coordinated publication and the final grant/revocation ordering, including before-vs-after-rename error classification, in a local fixture; record the seam and failure cases in `specs/003-agent-cli-scenes/evidence/R-03-publication.md`. Do not assume the old `beforePublish` callback is the atomic gate (FR-005, FR-006, SC-003, SC-004).

## Phase 2: Foundational seams

- [ ] T004 (Project + App join) After T002 and T003 pass, add `StudioProject` and internal `StudioCLI` executable in `Package.swift`, move `Sources/CamStudio/ProjectPackageIO.swift` to `Sources/StudioProject/ProjectPackageIO.swift`, adapt App/test imports and keep error localization in App. Run the existing package graph, save/crash and scene round-trip tests including `Tests/CamStudioTests/PackageIOTests.swift`; package bytes, pin and provider behavior must not change (FR-003, FR-006, FR-010, SC-004).
- [ ] T005 [P] (CLI + Project) After T004, write status/exit golden tests in `Tests/StudioCLITests/EnvelopeTests.swift`; implement the shared envelope and bounded/redacted errors in `Sources/StudioProject/CLIEnvelope.swift` and command dispatch in `Sources/StudioCLI/Main.swift` (FR-001, FR-011, SC-002; [data-model.md](data-model.md): `Envelope.schema`, `Envelope.ok`, `Envelope.result`, `Envelope.error`, `CommandError.code`, `CommandError.exit`, `CommandError.issues`, `CommandError.issuesTruncated`, `Issue.path`, `Issue.rule`, `Issue.limit`).
- [ ] T006 [P] (CLI) After T004, implement stable bounded file/stdin input and safe external PNG publication in `Sources/StudioCLI/CLIPath.swift`; cover oversized input, deadline, symlinks and ancestor substitution, unsafe type, existing target, private staging and no-replace race in `Tests/StudioCLITests/CLIPathTests.swift` (FR-004, FR-011, SC-002).

## Phase 3: User Story 1 — Inspect and preview without changing the project (P1, MVP)

**Independent test**: With no app running, query one saved episode, validate, lint and create EN/VI previews. Checked package bytes remain unchanged.

- [ ] T007 [P] [US1] (Project) After T004, prepare the shared two-episode bilingual package/candidate fixture builder in `Tests/StudioProjectTests/SceneFixtures.swift`; include held-back style, invalid refs and admitted pending-rights photo without real user data. Test scoped context and package refusals in `Tests/StudioProjectTests/SceneContextTests.swift` (FR-002, FR-003, FR-011, SC-001, SC-002).
- [ ] T008 [US1] (Project) After T007, implement saved target and privacy-scoped context assembly, pinned canon and style allowlist projection in `Sources/StudioProject/SceneProjectContext.swift`; keep the in-app route check unchanged (FR-002, FR-010, SC-001; [data-model.md](data-model.md): `SceneContext.target`, `SceneContext.productName`, `SceneContext.languages`, `SceneContext.lines`, `SceneContext.facts`, `SceneContext.characters`, `SceneContext.photos`, `SceneContext.shots`, `SceneContext.releasedStyles`, `Target.projectID`, `Target.episodeID`, `Target.shotID`, `Target.baseRevisionID`, `Target.saveToken`).
- [ ] T009 [P] [US1] (Media) After T007, test frame/time mapping, grade, edition, cost and cancellation first in `Tests/StudioMediaTests/SceneCLIPreviewTests.swift`; add the guarded one-frame entry point to `Sources/StudioMedia/ShotRenderer.swift`, reusing the production scene clock and grade path (FR-003, FR-004, SC-001, SC-002).
- [ ] T010 [P] [US1] (CLI) After T005 and T008, wire `context` and `scene schema` in `Sources/StudioCLI/ContextCommand.swift`. Add schema parity and omitted/default episode subprocess cases in `Tests/StudioCLITests/ContextCommandTests.swift` (FR-001, FR-002, FR-003, SC-001).
- [ ] T011 [P] [US1] (Project) After T007 and T008, implement shared strict candidate validation and lint context in `Sources/StudioProject/SceneCandidate.swift`; reuse `SceneValidator`, `SceneSchema` and `SceneLint`. Exercise the hostile-input corpus, exact reference binding, advisory lint and draft/export rights separation in `Tests/StudioProjectTests/SceneCandidateTests.swift` (FR-003, FR-004, FR-010, SC-002; [data-model.md](data-model.md): `SceneCandidate.bytes`, `SceneCandidate.sceneDigest`, `SceneCandidate.validation`).
- [ ] T012 [P] [US1] (CLI) After T005, T006 and T011, wire `scene validate` and `scene lint` in `Sources/StudioCLI/SceneCommands.swift`; test file and stdin parity and non-fatal findings in `Tests/StudioCLITests/SceneCommandsTests.swift` (FR-001, FR-003, FR-004, SC-001, SC-002).
- [ ] T013 [P] [US1] (CLI) After T006, T009 and T011, wire accepted/candidate preview and guarded no-replace publication in `Sources/StudioCLI/PreviewCommand.swift`; verify dimensions, digest, frame, target and no package bytes written in `Tests/StudioCLITests/PreviewCommandTests.swift` (FR-004, SC-001, SC-002; [data-model.md](data-model.md): `PreviewResult.path`, `PreviewResult.sha256`, `PreviewResult.width`, `PreviewResult.height`, `PreviewResult.time`, `PreviewResult.frame`, `PreviewResult.language`, `PreviewResult.target`).
- [ ] T014 [US1] (CLI join) After T010, T012 and T013, wire the read-only handlers into `Sources/StudioCLI/Main.swift`; prove the full fixture flow and all non-mutating exits in `Tests/StudioCLITests/SceneCLIFlowTests.swift` (FR-001–FR-004, FR-011, SC-001, SC-002).

## Phase 4: User Story 2 — Approve one scene change in the open app (P1)

**Independent test**: Drive a clean saved fixture with stored data and an app decision. Test the one-shot write, no-op, grant refusals and concurrent/crashed writers without depending on skill install or reload UI.

- [ ] T015 [P] [US2] (Project) After T004 and T011, add transaction tests in `Tests/StudioProjectTests/SceneTransactionTests.swift` for scoped byte identity, no-op, reused assets, stale writer, cancellation, killed writer before rename and post-rename sync fault. Use the actual package writer for publish-boundary tests (FR-006, FR-011, SC-003, SC-004).
- [ ] T016 [P] [US2] (App) After T004 and T011, add broker tests in `Tests/CamStudioTests/SceneApprovalBrokerTests.swift` for decline, explicit approval, expiry/replay, substitution, document switching/close, stale/busy rejection, peer and version mismatch, disconnect and competing requests (FR-005, FR-008, FR-011, SC-003, SC-004).
- [ ] T017 [P] [US2] (Project) After T015, implement the shared scoped render/revision transaction and guarded publication seam in `Sources/StudioProject/SceneTransaction.swift`; adopt it for app scene acceptance in a later join. Return committed/no-change/uncertain correctly (FR-006, FR-010, SC-003, SC-004; [data-model.md](data-model.md): `AcceptanceResult.outcome`, `AcceptanceResult.revisionID`, `AcceptanceResult.saveToken`, `AcceptanceResult.renderAssetDigest`, `AcceptanceResult.validation`).
- [ ] T018 [P] [US2] (App) After T005 and T016, implement the shared wire codec in `Sources/StudioProject/SceneApprovalProtocol.swift` and app broker transport, session ledger and atomic grant consumption in `Sources/CamStudio/SceneApprovalBroker.swift` as specified in [confirmation.md](contracts/confirmation.md) (FR-005, FR-010, SC-003; [data-model.md](data-model.md): `ConfirmationGrant.scope`, `ConfirmationGrant.requestID`, `ConfirmationGrant.token`, `ConfirmationGrant.deadlines`, `ConfirmationGrant.state`).
- [ ] T019 [P] [US2] (App) After T009, T011 and T016, implement `Sources/CamStudio/SceneApprovalView.swift` against the reviewed-candidate contract: app-owned preview, scope, no-op label, findings and accessible one-time native action; use stub broker decisions before wiring. Localize in T026 (FR-005, FR-008, SC-003, SC-006).
- [ ] T020 [P] [US2] (CLI) After T006, T011 and T018, implement canonical request construction, same-connection redemption and loss classification in `Sources/StudioCLI/AcceptCommand.swift`; add scripted broker fixtures covering terminal and ambiguous replies in `Tests/StudioCLITests/AcceptCommandTests.swift` (FR-001, FR-005, FR-006, SC-003, SC-004).
- [ ] T021 [US2] (App + CLI join) After T014 and T017–T020, wire the real document/window eligibility, coordinator, final grant guard and shared transaction into `Sources/CamStudio/SceneApprovalBroker.swift`, `StudioDocument.swift`, `ReviewSession.swift` and `Sources/StudioCLI/Main.swift`. Keep production publication disabled until the US3 join. Verify one-winner race and app/CLI close and cancellation ordering in `Tests/CamStudioTests/SceneApprovalIntegrationTests.swift` (FR-005, FR-006, FR-008, FR-010, SC-003, SC-004).

## Phase 5: User Story 3 — Reload without losing work (P1)

**Independent test**: Inject a valid coordinated disk replacement; verify automatic apply only for the clean idle case. Repeat with dirty/busy/corrupt windows, rapid swaps and a racing local edit. No broker or agent is required for these cases.

- [ ] T022 [P] [US3] (App) After T002 and T004, cover replacement notifications, self-save, dirty/busy/active export states, an edit during reload, corrupt/other-project replacement, stale save, duplicate/late events and multiple windows in `Tests/CamStudioTests/DocumentReloadTests.swift` (FR-007, FR-008, FR-011, SC-005).
- [ ] T023 [P] [US3] (App) After T022, implement observation, read coalescing and document reload state in `Sources/CamStudio/DocumentReload.swift`, applying identity/witness checks per [reload contract](contracts/app-reload.md) (FR-007, FR-008, SC-005; [data-model.md](data-model.md): `ReloadState.installed`, `ReloadState.pending`, `ReloadState.generation`, `ReloadState.blockers`).
- [ ] T024 [P] [US3] (App) After T022, implement pending/conflict views and explicit Copy/Reload resolution affordances in `Sources/CamStudio/DocumentConflictView.swift`; include keyboard-only paths and dirty-discard confirmation. Test failed copy and preservation in `Tests/CamStudioTests/DocumentConflictViewTests.swift`; strings land in T026 (FR-008, SC-005, SC-006).
- [ ] T025 [US3] (App join) After T021, T023 and T024, connect safe baseline replacement, tracking of unfinished work, and conflict recovery in `Sources/CamStudio/StudioDocument.swift`, `ReviewWorkspace.swift` and the reload/conflict files. Enable broker publication only with reload protection. Verify dirty/window, snapshot-pinned render/export and unchanged on-disk save behavior end-to-end in `Tests/CamStudioTests/ExternalSceneFlowTests.swift` (FR-005–FR-008, SC-004, SC-005).

## Phase 6: User Story 4 — Use the skill or keep one-click authoring (P2)

**Independent test**: Load bundled instructions and walk a stored candidate through the CLI and review. Installation is opt-in, works against a disposable home, and is unnecessary for the in-app provider path.

- [ ] T026 [P] [US4] (App + Project join) After T005, T019 and T024, implement user-selected skill install with native disclosure/confirmation in `Sources/CamStudio/StudioSettings.swift` and a bounded local copier in `Sources/StudioProject/SkillInstaller.swift` callable from App only; no `skill install` CLI command. Add EN/VI approval, conflict and install strings in `Sources/CamStudio/Resources/Localizable.xcstrings`. Test declined install, destination scope, safe known-owned update and refusal to overwrite unrelated content in `Tests/CamStudioTests/SkillInstallTests.swift` (FR-008–FR-010, SC-006).
- [ ] T027 [P] [US4] (CLI) After T014, write `skills/camstudio/SKILL.md` and `skills/camstudio/references/scene-workflow.md` for discovery/manual loading, selective sharing, claimed-vs-actual PNG inspection, three attempts before asking, native acceptance and no agent automation or direct package edits (FR-009, FR-010, SC-006).
- [ ] T028 [US4] (App + scripts) After T025–T027, stage and sign `Contents/Helpers/camstudio`, the skill and shared release evidence via `scripts/build-app.sh` and verify contents/signatures/architecture from the extracted app in `scripts/release.sh`. Verify old path remains pinned, no separate installer/updater, and bundled instructions match the CLI surface (FR-009–FR-011, SC-006).

## Phase 7: Evidence and release gates

- [ ] T029 [P] (App) After T025, T026 and T028, run native review, reload, conflict and coexistence walkthroughs in [quickstart](quickstart.md), including EN/VI in both appearances, small/large/multiple windows, keyboard, focus and VoiceOver. Record actual and unavailable checks separately in `specs/003-agent-cli-scenes/evidence/native.md` (FR-005, FR-007–FR-011, SC-005, SC-006).
- [ ] T030 [P] (App + scripts) After T028, run signed-helper and local license/provenance, no-network/provider isolation and release-catalog checks. Measure fixture preview/reload time and peak RSS; record in `specs/003-agent-cli-scenes/evidence/release.md` with no agent quality claims or live calls (FR-004, FR-009–FR-011, SC-001, SC-002, SC-006).
- [ ] T031 (Release join) After T029 and T030, run foreground `swift build` and full `swift test`, verify the existing provider flow and project/package regressions, and recheck all contracts and owner gates. Record in `specs/003-agent-cli-scenes/evidence/qualification.md`; held-back or unverified work stays explicitly blocked (FR-006, FR-010, FR-011, SC-003–SC-006).

## Dependencies and parallel examples

- T001 gates everything. Run T002/T003 together; T004 joins extraction. After the shared seams, T005/T006/T007 can run together. After fixture context lands, T009/T010/T011 are disjoint, then T012/T013 join at T014.
- US2 and US3 can start from shared fixtures without the skill. T015/T016/T022 own distinct suites; T017–T019 use separate write paths once their prerequisites land; T020 follows the shared codec in T018. T023/T024 can proceed while the broker is being built; T025 joins app state and production acceptance.
- T026/T027 can proceed on disjoint files with prerequisites met, then T028 joins distribution. Keep native and signed evidence separate even if collected in parallel.

**Incremental delivery**: US1 is useful without the open app. Do not ship CLI writes without US2 and US3 together. The full phase adds US4 and verified distribution; there is no scope increase to plans, other edits, characters, stills, exports or external-agent automation.
