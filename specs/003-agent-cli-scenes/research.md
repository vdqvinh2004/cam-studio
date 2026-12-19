# Research: SceneV1 agent CLI and skill

## R-01 — Preserve the two provider boundaries

**Decision**: Follow [owner decisions 7–10 and 12](../../docs/research/DECISIONS.md) over the [exploratory research](../../docs/research/agent-cli-integration.md). CamStudio retains one-click authoring. The user's separately started foreground agent owns its own usage. Local helper/broker/installer do not contact a vendor.

**Rationale**: The tool can bound its own effects, not an agent's prompts, other tools or billable turns. Ask before sharing context and extra rounds; no unattended automation. Candidate styles still require the shipped release catalog; use a test-only synthetic catalog for offline qualification. Do not infer new vendor or agent qualification from style evidence.

## R-02 — Share the reader, not the writer

**Decision**: Extract the existing bounded, coordinated reader and project validation into `StudioProject`. The app keeps `ProjectPackageIO`'s write implementation, staging, history protection, explicit disk flush and localized errors. A lightweight CLI product uses only the reader. Reuse Core and Media for scenes; use the guarded [`ShotRenderer`](../../Sources/StudioMedia/ShotRenderer.swift) path, not unguarded `frame(at:)` alone. Retain runtime caps rather than copying constants from 002's spec.

**Alternatives rejected**: A parallel package format, duplicated decoder, or a shared write entry point that the CLI can call. Only package reads and validation need reuse.

## R-03 — App-owned acceptance and normal save

**Decision**: [Decision 12](../../docs/research/DECISIONS.md) retires the external publisher and reload design. [T003](evidence/R-03-publication.md) proved coordinated atomic swap and pre-/post-swap ordering in a standalone fixture. [T002](evidence/R-03-reload.md) could not establish a supported SwiftUI dirty/saved baseline after replacement and observed a native revert hang. Those findings led to app-only writing, not a new reload workaround.

**Rationale**: The open app can directly review, apply and undo the change once, then use normal document save. Keep one live local request and put the final liveness check at actual in-app apply, not a second disk swap. Confirm only what happened in the app; CLI reads remain saved-state only until save. T002's separately observed native save anomaly must be checked against the actual app through the implementation release gate, not used to weaken the writer.

## R-04 — Ship the helper and skill with the app

**Decision**: Signed nested `Contents/Helpers/camstudio`, staged from internally named `StudioCLI`, and opt-in install of one bundled skill. No separate updater or implicit PATH writes. User-level `.agents/skills/camstudio/` or `.claude/skills/camstudio/` are documented local options; explicit loading is the fallback. No agent auto-install/configuration or `.camstudio` package changes.

**Evidence limits**: T002/T003 are historical spike evidence. The real broker/consent path, native acceptance followed by normal save, signed helper, agent discovery, billing, legal interpretation and cross-agent quality are not qualified by those spikes. No live calls are authorized here.
