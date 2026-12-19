# Feature Specification: CamStudio Agent CLI and Skill — SceneV1

**Feature**: `003-agent-cli-scenes` | **Created**: 2026-12-19 | **Status**: Revised after owner decision 12

**Input**: [Owner decisions 7–10 and 12](../../docs/research/DECISIONS.md) and the [agent CLI research](../../docs/research/agent-cli-integration.md). Keep both paths, cover scenes only, and require approval in the open app. Decision 12 supersedes CLI-induced reload: only the app writes packages.

## User Scenarios & Testing *(mandatory)*

### User Story 1 — Inspect and preview without changing the project (Priority: P1)

A creator asks their own local agent to design one shot in an existing project. The agent reads the scene inputs, checks a candidate, gets lint findings and makes a preview. The app need not be open.

**Independent Test**: On a saved two-episode fixture with the app closed, query context and schema, validate and lint a stored candidate, and produce one PNG per language. Compare the package before and after.

1. **Given** a supported package, **when** the agent selects an episode and reads context and schema, **then** it gets only saved scene-authoring context and the current SceneV1 contract.
2. **Given** a malformed, over-limit or unsupported scene, **when** it is validated, linted or previewed, **then** the tool refuses it with machine-readable diagnostics and does not draw it.
3. **Given** a valid candidate, **when** it is linted and previewed, **then** the tool reports advisory findings and can produce one native portrait frame outside the package. Neither needs confirmation.

### User Story 2 — Approve one scene change in the open app (Priority: P1)

A creator reviews the candidate in CamStudio and explicitly approves or declines replacing one shot. Approval cannot be reused or applied to another scene, shot or project. The approved result appears directly in the document and follows its usual save and undo behavior.

**Independent Test**: Drive acceptance with two local packages and an app fixture. Test decline, expiry, replay, substitution, close, busy/dirty and stale document states, normal apply/save, no-op and undo. Compare unchanged artifacts and the reopened package.

1. **Given** a validated candidate and a clean, current open document, **when** the creator approves the app's own preview and exact scope, **then** the app applies at most one new child revision to that document; only the selected shot and its render change. An identical scene reports no change.
2. **Given** a closed app/document, missing or invalid approval, an altered proposal, unsaved edits or active render/export/save/recovery, **when** acceptance is requested, **then** the app refuses or invalidates it without touching local work. It does not open or reload a document for the agent.
3. **Given** approval, **when** the accepted scene appears, **then** the app uses the usual save and Undo/Redo behavior. The CLI distinguishes application to the open document from persistence and does not retry an unconfirmed result.
4. **Given** the base becomes stale or a render fails or is cancelled before apply, **when** the operation ends, **then** no revision is applied. A failure during the app's later normal save uses the app's existing error and recovery behavior, not a CLI write or rollback.

### User Story 4 — Use the skill or keep the in-app workflow (Priority: P2)

A creator can deliberately load or install a local CamStudio skill, learn what the agent may send and who controls usage, then follow a short review loop. One-click in-app generation remains available with the same consent, caps and qualification.

**Independent Test**: Walk the bundled instructions using stored replies, with no vendor calls. Verify declined install/data sharing and run the existing provider fixture.

1. **Given** the creator chooses the skill, **when** they load or install it, **then** they are told where it goes, what context may leave the Mac and whose quota the agent uses. It is not installed or run silently.
2. **Given** one requested shot, **when** the skill validates, lints and previews, **then** it shows the result, stops after the bounded loop unless asked for more, and points the user to the native approval.
3. **Given** the creator uses one-click generation, **when** the existing provider checks run, **then** neither the skill nor the approval broker changes those checks.

### Edge Cases

- Multiple episodes, windows, or copies of a package: bind the approval to the right physical package, document session, episode and shot. Never switch the target for the user.
- Oversize input, duplicate keys or code fences, symlink paths and existing preview paths fail closed without overwriting user data.
- The app can close or accept a different edit during review or rendering. Late results never apply to the wrong state. After an app apply, a lost reply does not mean rollback.
- Until the app saves normally, subsequent CLI reads still return the prior saved snapshot. Local rendering/exporting, unsaved edits and Undo must not be interrupted or reset by the CLI.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: CamStudio MUST expose a local versioned CLI with one structured result per completed invocation, stable exit codes and redacted diagnostics.
- **FR-002**: Context MUST expose only saved scene-authoring data for one episode: revision/save witness, scoped text slots, approved references, shots and available styles. No credentials, raw prompts/replies, media bytes or unrelated episodes.
- **FR-003**: Schema discovery MUST expose the current closed SceneV1 schema and human-readable rules. Candidates MUST pass the shared scene and project checks before lint, drawing or acceptance. Never execute model-authored text.
- **FR-004**: Lint MUST use the app's advisory findings. Preview MUST use guarded native rendering for an accepted scene or validated candidate in the requested available edition, writing only a new PNG outside any package. Bound input, output and work; refuse unsafe paths and overwrites.
- **FR-005**: Acceptance MUST require one fresh explicit approval in the open matching document. Review MUST show the app's own preview and identify the project, episode, shot and effect. Bind the short-lived, one-use grant to that request, session, saved base and exact candidate; reject denial, expiry, reuse or substitution.
- **FR-006**: Only the app MAY write a package. The broker MUST use the same scoped acceptance, undo and normal native save as in-app scene authoring. Preserve accepted history and unaffected artifacts, apply at most one child revision and one distinct content-addressed render asset, and leave an identical scene unchanged. A pre-apply failure MUST NOT replace the accepted shot.
- **FR-007**: The CLI MUST distinguish applied-to-document from saved-to-disk. Read commands MUST keep reading the saved snapshot until normal app save completes. An unconfirmed acceptance MUST NOT be retried automatically.
- **FR-008**: The app MUST refuse or invalidate requests when the matching document is closed, stale, dirty or busy with render/export/save/recovery. Never discard work, interrupt it, or add a package reload for this feature. Use accessible native EN/VI controls and status.
- **FR-009**: Ship a local helper and opt-in Agent Skill. Before sharing context, disclose that the agent may send it to the vendor and use the user's quota. Ask before extra rounds or sensitive data; never schedule work, edit package files or bypass app review.
- **FR-010**: The CLI, skill installer and broker MUST NOT invoke, configure or authenticate an agent/vendor, handle provider secrets or use the network. Existing in-app provider qualification, consent, caps, isolation, cancellation, style-release and rights rules MUST stay intact.
- **FR-011**: Qualify machine behavior, acceptance and refusal, stale/conflicting requests and app save with local fixtures first. Report native and signed-build evidence separately. No live calls or claims about vendor support are authorized here.

### Key Entities

- **CLI envelope, error and issue**: Versioned success or failure with bounded machine diagnostics.
- **Scene context, target and candidate**: One saved episode, selected shot and exact validated SceneV1 bytes.
- **Preview and acceptance result**: One external PNG or an app-reported application/no-change result, not a disk-save receipt.
- **Confirmation grant**: Short-lived, one-use app authorization distinct from a save witness or provider consent.

## Success Criteria *(mandatory)*

- **SC-001**: All five read/preview commands work on a saved fixture with the app closed; both preview languages write a 1080×1920 PNG and the package stays byte-identical.
- **SC-002**: Every malformed, unsafe or over-budget fixture gets one classified failure and writes no PNG or revision. Valid scenes with findings stay eligible for approval.
- **SC-003**: No unauthorized apply occurs across missing, denied, expired, replayed, substituted or concurrent requests. A valid approval applies one change; no-op retains head and witness.
- **SC-004**: App acceptance on a mixed-shot fixture preserves the other shots, media and history. Undo/Redo works; ordinary save reopens the resulting accepted revision. Pre-apply cancellation and stale requests change neither the document nor disk.
- **SC-005**: Dirty and busy documents reject without losing edits, Undo or render/export progress. An approved edit is visible without reload, and CLI context sees it only after a normal save. Lost replies do not trigger a retry.
- **SC-006**: Stored-reply skill flow reaches native approval with zero vendor calls. Verify EN/VI, keyboard and VoiceOver; existing provider consent and caps remain green.

## Assumptions and Boundaries

- Reuse features 001 and 002: package format, episode plan, SceneV1 data, scoped edits, guarded renderer and rights. No package format change.
- Only existing admitted media and pinned canon; a candidate can replace the picture of one eligible existing shot. No CLI package writer, external publication, file observer or reload.
- No CLI plan, general edit, character or still authoring; no init, export, MCP, cloud agent, background service or provider replacement. No new style release or agent qualification implied.
