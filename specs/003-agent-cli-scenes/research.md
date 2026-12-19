# Research: SceneV1 agent CLI and skill

## R-01 — Preserve the two provider boundaries

**Decision**: Use [owner decisions 7–10](../../docs/research/DECISIONS.md) over the [exploratory research](../../docs/research/agent-cli-integration.md). The same local CLI surface works without a vendor; the user's own foreground agent is responsible for model calls. CamStudio remains a one-click app with its existing provider controls.

**Rationale**: The tool can bound its own effects, not agent prompts, tools, telemetry or billable turns. The workflow asks before sharing context, requests one shot at a time, and asks again after three authoring attempts. This is guidance, not enforced agent billing, isolation or entitlement. The existing style-release catalog still governs new candidates; it currently ships [empty](../../Sources/CamStudio/Resources/StyleReleases.json). For production, no new candidate of an unreleased style, no v1 agent performance claim, and no replacement of the current style gate. Accepted scenes remain readable/renderable. Inject an authorized test-only style record for offline qualification.

**Alternatives**: Replace provider adapters, ship a permissive CLI-only style gate, or expose MCP first. Each changes owner-approved scope or creates another policy/transport. Not selected.

## R-02 — Reuse existing ownership, caps and atomic publication

**Decision**: Extract the non-UI package and scoped scene acceptance seams to `StudioProject`; keep one set of Core checks and Media rendering. Keep SwiftUI's writer callback and explicitly acquire write coordination in the app broker before using the shared save primitive. Separate byte-validity/rendering from approval and the final commit boundary.

**Rationale and code evidence**: [`ProjectPackageIO.saveCoordinated`](../../Sources/CamStudio/ProjectPackageIO.swift) assumes its caller coordinates the write, stages a private sibling, checks `saveToken` against disk and syncs after atomic swap. It separately reports `saveDurabilityUnconfirmed` once the name has changed. Its existing `beforePublish` hook runs before final comparisons; it alone is not a grant/publication linearization point. [`StudioDocument`](../../Sources/CamStudio/StudioDocument.swift) and [`ReviewSession`](../../Sources/CamStudio/ReviewSession.swift) already pin an edit epoch and check the observed disk base. [`ScopedEdit`](../../Sources/StudioCore/ScopedEdit.swift) and [`SelectiveRender`](../../Sources/StudioMedia/SelectiveRender.swift) already preserve unrelated data and distinguish no change; use the same model. [`SceneSchema`](../../Sources/StudioCore/SceneSchema.swift) exports the shape and 128 KiB authoring cap. [`SceneDeadline`](../../Sources/StudioMedia/SceneDeadline.swift) currently defaults to 1 s/node, 2 s/frame and 90 s/shot, stricter than 002's 5 s frame maximum. Reuse runtime guard policy, not stale numeric copies. Use the guarded [`ShotRenderer`](../../Sources/StudioMedia/ShotRenderer.swift) path (including grade); the unguarded `frame(at:)` alone is not suitable.

**Alternatives**: Parse the package in the CLI, create a second renderer, or treat atomic rename without a coordinated precondition as sufficient. These would drift or risk destructive publication. Not selected.

## R-03 — Keep the approval broker and final writer together

**Decision**: One bounded local same-login session carries one candidate, an app-rendered review, a one-use grant and its redemption. The app broker stages and publishes the redeemed transaction on behalf of the CLI; it doesn't patch an open view. The observer applies the valid disk update. See [confirmation](contracts/confirmation.md) and [reload](contracts/app-reload.md).

**Rationale**: Owning the grant and final publish gate in the app removes the need for a transferable capability or a two-process commit/close handshake. `saveToken` prevents a stale write, but cannot prove user approval. Stage off-main; test native coordination and close/edit/rename ordering before exposing production acceptance. Observe the package URL, not a descriptor tied only to the pre-swap directory; recheck on activation as a fallback.

**Alternatives**: A skill-only prompt, a copyable token on disk, a CLI writer redeeming a token and publishing later, or manual reopen after each command. None meets live app control and automatic safe reconciliation with the same simplicity. No privileged agent, daemon, or transport shared with vendor tools.

## R-04 — Distribute the helper and skill as app resources

**Decision**: Signed nested helper, one bundled `SKILL.md` with install instructions and native opt-in install to known user paths, no separate updater, no PATH writes by default. Build the SwiftPM executable as `StudioCLI` and stage under the shipped name `Contents/Helpers/camstudio`: SwiftPM outputs `CamStudio` already, so two build products differing only by case would collide on a case-insensitive volume.

**Rationale**: A single versioned app bundle couples the CLI, scene contract, broker and skill. User-level `.agents/skills/camstudio/` and `.claude/skills/camstudio/` cover documented local discovery for many agents; supported install is one user-selected destination at a time. Explicit skill invocation/manual loading is the fallback. Do not install into `.camstudio`, modify agent configuration or claim all agent versions discover/read PNGs.

**Alternatives**: A separate installer/tap, self-updating helper, automatic multi-agent installation, or per-agent integrations. Not needed; adds update, trust or scope costs.

## Evidence limits

Design checked against this checkout and the cited research. The broker, safe reload binding to SwiftUI document dirtiness and signed install path are not implemented or run here. Confirm reload baseline/undo/Autosave behavior with native fixtures before release; if the framework cannot express an atomic clean apply and baseline update, block release and return to the owner rather than suppress protection. External agent discovery, billing, legal interpretation and cross-agent scene quality are unverified; live calls require separate, capped owner consent.
