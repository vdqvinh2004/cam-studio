# Feature Specification: CamStudio Agent CLI and Skill — SceneV1

**Feature**: `003-agent-cli-scenes` | **Created**: 2026-12-19 | **Status**: Draft for owner review

**Input**: [Owner decisions 7–10](../../docs/research/DECISIONS.md#owner-decisions-on-agent-cli--skill-integration-2026-12-19) and [agent CLI research](../../docs/research/agent-cli-integration.md). Where they differ, the decisions govern: keep both paths, start with scenes, require in-app confirmation for package writes, and auto-reload safely.

## User Scenarios & Testing *(mandatory)*

### User Story 1 — Inspect and preview a scene without changing the project (Priority: P1)

A creator asks their own local agent to design one shot in an existing project. The agent can learn which scene inputs are available, validate a candidate, get lint findings and make a preview. The creator can review the result before deciding whether to keep it. The app need not be open.

**Why this priority**: It gives creators a useful, non-mutating workflow before exposing any write capability.

**Independent Test**: On a saved two-episode fixture with the app closed, query context and schema, validate and lint a stored candidate, and produce one PNG per language. Compare the package before and after.

1. **Given** a supported package, **when** the creator selects an episode and the agent reads context and schema, **then** it gets only the saved scene-authoring context and current SceneV1 contract. It does not read package internals directly.
2. **Given** a malformed, over-limit or unsupported scene, **when** it is validated, linted, or previewed, **then** the tool refuses it with machine-readable diagnostics and does not draw it.
3. **Given** a valid candidate, **when** it is linted and previewed, **then** the tool reports advisory findings and can produce one native portrait frame outside the package. Neither requires confirmation.

### User Story 2 — Approve exactly one scene change in the open app (Priority: P1)

A creator reviews the proposed scene in the open CamStudio document and explicitly approves or declines replacing one shot. Approval cannot be reused or applied to another scene, shot, or project.

**Why this priority**: A skill instruction or chat approval alone cannot authorize a package write.

**Independent Test**: Drive acceptance with a local fixture and a real or simulated app decision. Try decline, expiry, replay, substitution, concurrent writes, a no-op, and a successful publish. Compare revision count and unrelated artifacts.

1. **Given** a validated candidate and a clean, current open document, **when** the creator approves the app's own preview and exact scope, **then** at most one new child revision is published; only the selected shot and its render change. An identical scene reports no change.
2. **Given** a closed app/document, no approval, a declined, expired or reused confirmation, or altered scope, **when** acceptance is requested, **then** nothing is published.
3. **Given** another save won the race, a render failed, or the operation was cancelled before publication, **when** acceptance ends, **then** the attempt does not replace the last good accepted shot. If publication cannot be confirmed after the commit boundary, the tool reports uncertainty, not rollback.

### User Story 3 — See a CLI change without losing local work (Priority: P1)

A creator sees the approved scene in a clean, idle open document without reopening it. A dirty or busy document keeps its working state and shows what happened on disk.

**Why this priority**: Both authoring paths must be usable without stale windows or surprise data loss.

**Independent Test**: Publish a fixture update, observing clean, dirty, rendering and exporting windows independently. Repeat with a corrupt replacement and a local edit made while reload is in flight.

1. **Given** a clean, idle window on the same package, **when** a new valid snapshot is published, **then** it appears automatically without reopening the document or creating another save.
2. **Given** unsaved edits or an active render or export, **when** a newer snapshot arrives, **then** the window keeps its state, shows a conflict, and does not interrupt the work. A dirty window never switches heads without explicit resolution.
3. **Given** an incompatible, corrupt or superseded replacement, **when** reload is attempted, **then** the last good snapshot stays visible and no stale or invalid result is applied.

### User Story 4 — Use the skill or keep the in-app workflow (Priority: P2)

A creator can deliberately install or load a local CamStudio skill, learn which project data the agent may send and who controls usage, then follow a short review loop. A creator who prefers one-click in-app generation keeps it, with the same consent, limits and qualification rules.

**Why this priority**: Discovery and safe defaults matter, but the deterministic tool must also work without an agent.

**Independent Test**: Walk a stored-reply workflow using the bundled instructions and a local fixture, without contacting a vendor. Verify that declining skill install/data sharing is respected and the existing in-app provider fixture still works.

1. **Given** the creator chooses the skill, **when** they load or install it, **then** they are told where it goes, what context may leave the Mac and whose quota the agent uses; it is not installed or run silently.
2. **Given** a requested shot, **when** the skill uses context, validates, lints and previews, **then** it shows the result, stops after the bounded review loop unless the user asks for more, and points them to native confirmation for acceptance.
3. **Given** the creator uses one-click generation, **when** the existing provider checks run, **then** neither CLI confirmation nor the skill changes any of those checks or their scope.

### Edge Cases

- Multiple episodes or windows: the resolved episode and shot must be unambiguous; a dirty window cannot be used to grant confirmation for a different window or package.
- Oversize input, a duplicate key or code fence, stale save state, multi-request races, symlink paths, and existing preview files fail closed without overwriting user data.
- The app can close, quit, change document, or acquire unsaved edits while approval or reload is pending. Late results must not override current state.
- A renderer or export remains pinned to its original snapshot if the package changes on disk. It must not complete into an unintended new revision.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: CamStudio MUST expose a local, versioned command interface with one structured result per completed invocation, stable success and failure codes, and diagnostics that do not echo raw input, project text or confirmation secrets.
- **FR-002**: Context MUST expose saved scene-authoring data for one episode: current revision/save witness, scoped text slots, approved references, shot information and available styles. It MUST NOT expose credentials, raw prompts/replies, media bytes or unrelated episodes.
- **FR-003**: Schema discovery MUST expose the current closed SceneV1 schema and its human-readable rules. All candidates MUST pass the same strict scene and project checks as the app before lint, drawing or acceptance. The CLI MUST NOT execute model-authored text.
- **FR-004**: Offline lint MUST use the app's fixed findings and remain advisory. Preview MUST use guarded native rendering for an accepted scene or validated candidate, in the requested available edition, writing only a new PNG outside any project package. The CLI MUST enforce bounded inputs, outputs and work; verify paths and refuse links, unsafe targets and overwrites.
- **FR-005**: An acceptance MUST require one fresh explicit decision by the user in the open matching app document. Review MUST show an app-generated preview of the exact candidate and name the project, episode, shot and one-shot effect. The system MUST bind the single-use grant to that request, document identity, saved base and candidate, and reject denial, reuse, expiry, mismatches and loss of the live approval session before publication.
- **FR-006**: Acceptance MUST recheck the current head and save witness at atomic publication, preserve accepted history and unaffected artifacts, and append at most one revision and one content-addressed render asset for the selected shot. Reaccepting the same scene MUST leave history unchanged. Failure and cancellation before publication MUST not change the package; ambiguous publication MUST be reported without automatic retry.
- **FR-007**: The app MUST observe changes to an open package and automatically install a validated new snapshot only while the document remains clean, idle and current. It MUST reconcile the saved baseline, guard against late results and not turn reload into a save.
- **FR-008**: With unsaved edits or an active render/export/save/recovery, the app MUST keep its local state and show a conflict or pending change. It MUST NOT discard unsaved work or interrupt active work. A stale save MUST NOT silently overwrite external changes. Conflict, resolution and confirmation controls MUST use native accessible UI in English and Vietnamese.
- **FR-009**: CamStudio MUST ship a local `camstudio` helper and discoverable Agent Skill. Skill installation MUST be user-directed. Before sharing project context, users MUST be told that their agent may send it to its vendor and consume quota. The skill MUST request approval before extra rounds or additional sensitive data, require app review for a write, and never schedule work or edit package files directly.
- **FR-010**: The CLI, skill installer and approval broker MUST NOT invoke, configure or authenticate an agent/vendor, handle provider secrets or use the network. The existing in-app provider path MUST retain its current three-part call gate, call caps, isolation, cancellation and style-release rules. Existing media and rights admission MUST NOT weaken.
- **FR-011**: Feature qualification MUST use local fixtures first for every command, refusal, race and reload state. Report native and signed-build evidence separately from fixture evidence; no live agent usage or vendor support claims are authorized by this spec.

### Key Entities

- **CLI envelope, error and issue**: Versioned success or failure result, with bounded machine diagnostics.
- **Scene context, target and candidate**: One saved episode, a selected shot, and exact validated SceneV1 candidate bytes.
- **Preview result and acceptance result**: One external frame, or the outcome of a scoped revision publication.
- **Confirmation grant**: Short-lived, single-use app authorization for that exact operation, not a save witness or provider consent.
- **Document reload state**: Loaded disk baseline, pending newer snapshot, and conditions that block replacing local state.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: All five non-mutating commands work with the app closed on the same saved fixture; both preview languages write a 1080×1920 PNG and all package members remain byte-identical.
- **SC-002**: Every defined malformed, unsafe or over-budget fixture gets one classified failure and publishes no preview or revision. Valid scenes with findings remain acceptable.
- **SC-003**: Across missing, denied, expired, swapped, replayed and concurrent confirmation cases, zero unauthorized writes occur. A valid approval publishes exactly one eligible change; a no-op leaves the original head and save witness intact.
- **SC-004**: In concurrent-writer and interrupted-save fixtures the visible package is the old or complete new snapshot, never a mix. Unaffected accepted artifacts and history are unchanged. Post-commit uncertainty does not cause automatic retry.
- **SC-005**: All clean/dirty/rendering/exporting/reloading/corrupt and racing-edit cases preserve the documented state. Clean, idle documents show the valid update without a manual reopen, and active work completes without interruption.
- **SC-006**: A local stored-reply walkthrough can install/load the skill, validate, lint, preview and reach in-app review with zero vendor calls. Native review and conflict recovery are verified in both languages with keyboard and VoiceOver; the existing provider consent and caps remain green in fixture tests.

## Assumptions and Boundaries

- Features 001 and 002 supply the package format, episode plan, SceneV1 data model, native renderer, scoped edits and rights rules. This adds no package format or general-purpose editing protocol.
- Preview and validation may use only existing admitted media and pinned canon; context never imports assets. A scene may replace the picture of one existing eligible shot under the app's existing scene scope rules.
- No CLI plan, edit, character or still authoring; no init, export, MCP, cloud agent, background worker or provider replacement. Export confirmation is future work, not a hidden command.
- Product policy for style release stays intact; the skill is not provider endorsement, billing enforcement or a sandbox for a user-installed agent.
