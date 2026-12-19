# Implementation Plan: SceneV1 agent CLI and skill

**Target**: `main` (Spec Kit feature `003-agent-cli-scenes`) | **Date**: 2026-12-19 | **Spec**: [spec.md](spec.md)

**Input**: [owner decisions 7–10](../../docs/research/DECISIONS.md), [integration study](../../docs/research/agent-cli-integration.md), [feature 002](../002-scene-dsl/spec.md) and [design research](research.md).

## Summary

Add an offline `camstudio` tool for agents working on existing SceneV1 shots, without changing the one-click provider workflow. Share the existing package, scene validation and scoped render/commit code. Accept requests through the open app: the app shows its own preview, grants a one-use confirmation and publishes only a redeemed, still-current request. Open documents reconcile disk changes automatically only when safe. Ship the tool and one opt-in skill with the signed app.

## Technical Context

- **Language/platform**: Swift 6 language mode, SwiftPM, Apple Silicon macOS 27+, current repo CamKit pin. No new dependency, vendor integration or persistent background service.
- **Dependencies**: StudioCore owns SceneV1, style/validation data, package graph and edit scope. StudioMedia owns lint, the guarded native renderer and selective render. Extract the package/scene transaction seam as `StudioProject`; neither it nor the CLI imports `StudioProviders`, CamKit or SwiftUI. The App still depends on existing providers and CamKit. Localized package errors stay at the UI boundary, not library dependencies.
- **Storage**: Unchanged `.camstudio` layout and format version. The broker uses in-memory grant state, not a token file, database or status inside the package. A preview writes a single no-replace PNG outside any package; the skill installs only where the user selects.
- **Testing**: Swift Testing subprocess/fixtures, stored SceneV1 replies, package race and kill/fault fixtures, native document/reload/confirmation checks, and signed-bundle extraction checks. Agent discovery, quality and usage are not inferred from fixture passes; no live provider calls under this plan.
- **Performance/constraints**: One candidate/shot/frame per request, existing scene cost and draw guards, bounded transport/input/coordination. Retain the 002 typical frame goal (under 0.5 s for a suitable fixture on Apple Silicon, measured, not an SLA). Record preview/reload wall time and peak RSS for a representative two-episode package separately from release thresholds. Do not loosen caps to meet a performance target.
- **Release policy**: Preserve 002 OD-3 and the exact existing route-specific style gate. Use the union of passing shipped style records for the new candidate allowlist as product release evidence, not as qualification of external agents. With an empty catalog read-only diagnostics and accepted-scene preview still work; do not claim a production new-scene workflow until a style is released through the existing owner gate. Separate development fixture policy from production.

## Constitution Check

| Gate | At scope review | After design |
|---|---|---|
| I. Native macOS/CamKit | Keep Dock/document workflow | Native approval and conflict recovery, accessible EN/VI labels and keyboard flow. CLI and skill do not replace the UI. |
| II. User-owned providers and bounded effects | No changes to app-initiated provider gates; constitution is silent on a bundled skill for a user-run agent | **Owner approval required before implementation** to make this boundary explicit. Local helper/broker make zero provider calls, don't run model text, and don't claim to control agent usage. |
| III. Rights-clean media | No new import, asset, provider or export | Existing admission remains authoritative; draft success confers no export clearance. |
| IV. Portable packages, approved canon and scoped regeneration | One user-approved scene replacement; no canon change | Propose explicit cross-process confirmation and safe reconciliation language. Exact disk witness + validated atomic publish; no unrelated change or destructive merge. |
| V. Evidence | Offline fixtures before live checks | Propose explicit CLI/agent evidence boundary. Fault, process, native and signed-build proof tracked separately. |
| Platform and release | No independent CLI updater | Nested helper and skill travel with verified app release; preserve signature, pin and update activity gates. |

No waiver: artifact review can proceed, but T001 blocks implementation until the owner approves and ratifies any necessary amendment separately. Pre-release compliance is rechecked in the final phase.

## Proposed constitution amendment — owner approval required

Proposed **2.2.0** (minor, adds rules for a new path; no existing gate removed). Do not edit the constitution as part of this feature spec. Text below appends to the named principles; existing text, including II(a)–(c) and provider/style release requirements, stays in force.

**Principle II — add:**

> The three-part provider call gate and runtime qualification apply to all provider calls initiated by CamStudio, including its one-click workflow. CamStudio MAY also ship a local deterministic CLI and an opt-in skill for an agent the user starts and controls separately. That CLI, the skill installer and the app's agent-facing bridge MUST NOT launch, configure, authenticate, proxy or schedule agents or vendor CLIs, contact vendors or handle provider credentials. They MUST NOT execute model-authored text. The trust boundary is bounded, strictly validated local input. Before sharing project context, the skill MUST disclose that the user's agent can send it to its vendor and use the user's plan quota. CamStudio does not qualify, meter or sandbox that external agent. A skill instruction or an agent's consent prompt is not CamStudio authorization.

**Principle IV — add:**

> Any CLI-requested package mutation MUST require explicit, short-lived, single-use user approval in the open matching document, bound to the exact operation, inputs, scope and current saved state. Publish atomically through the shared package validation and history checks; rejected, stale or cancelled work MUST NOT overwrite accepted data. An open document MUST reconcile valid external publications when clean and idle; it MUST preserve unsaved edits and let active render/export work finish, showing a conflict rather than overwriting or discarding local state. An unconfirmed publication MUST NOT trigger a silent retry.

**Principle V — add:**

> For agent-facing commands, qualify the machine contract, refusal paths, single-use approval, concurrent writes, interrupted publication and reload with local fixtures before any live trial. Report native UX and signed helper verification separately. Offline fixtures do not qualify an agent, establish vendor entitlement, or prove external-agent quality or usage limits.

**Rationale and transition**: Codify coexistence and clarify which software owns each effect under decisions 7–10. Affected artifacts: 003 contracts and qualification, 002 provider/style gates (unchanged), release checks and product/skill notice. No project migration or provider re-qualification is inferred. Unshipped styles remain held back; separately authorize any later live trial, export contract, or change to style policy.

## Project Structure

### Documentation (this feature)

```text
specs/003-agent-cli-scenes/
├── spec.md
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── checklists/requirements.md
├── contracts/{cli,confirmation,app-reload}.md
└── tasks.md
```

### Proposed source layout (implementation only)

```text
Sources/StudioProject/         # ProjectPackageIO, SceneProjectContext, SceneCandidate, SceneTransaction,
                               # CLIEnvelope, SceneApprovalProtocol and SkillInstaller
Sources/StudioCLI/             # Main.swift, ContextCommand.swift, SceneCommands.swift,
                               # PreviewCommand.swift, AcceptCommand.swift and CLIPath.swift
Sources/CamStudio/             # StudioDocument and ReviewSession integration; SceneApprovalBroker.swift,
                               # SceneApprovalView.swift, DocumentReload.swift, DocumentConflictView.swift;
                               # localized resources and opt-in install in StudioSettings.swift
Sources/StudioMedia/           # guarded scene-frame entry point, shared with the native app
Tests/StudioProjectTests/      # SceneContextTests.swift, SceneTransactionTests.swift, package fixtures
Tests/StudioCLITests/          # envelopes, path/preview, subprocess and installer fixtures
Tests/CamStudioTests/         # broker, reload and native flow; migrate affected package IO imports only
skills/camstudio/              # SKILL.md and references/scene-workflow.md (not installed during build)
Package.swift                  # shared target and StudioCLI product; install helper as camstudio
scripts/{build-app,release}.sh  # bundle, sign nested helper first, verify extracted app/helper/skill
```

**Ownership**: Project lane owns `StudioProject` and its test files, app lane owns `Sources/CamStudio`, app tests, build/release manifests and scripts, Media owns `Sources/StudioMedia` and its tests, CLI owns `StudioCLI`, its tests and the skill. The extraction is an explicit one-writer join for moved app files and their test imports. No Providers/Core behavior work in this feature; share any existing private interfaces with minimal visibility changes. Use one shared catalog projection; app route logic remains unchanged. No source or constitution edits belong to this documentation task.

## Delivery and verification

1. **Design/spikes**: Owner gate, native external-baseline/undo feasibility and broker publication ordering, with recorded evidence. Fail closed if dirty state or final publication cannot be guarded by the supported framework/OS.
2. **US1**: Extract package and context seams, then ship the offline read/validate/lint/preview slice. Interface contract and invalid corpus prove the protected floor before a writable path is enabled.
3. **US2 + US3**: Prototype broker and reload separately on fixtures; join only after both pass. Race app saves, CLI requests and local dirty/busy transitions. Put uncertainty and restart tests on the full shared save path, not a mock rename alone.
4. **US4 + release**: Package the signed helper and opt-in skill, prove prompt/argument isolation and unchanged provider controls, then record native and signed-build evidence. After any unresolved spike or missing release evidence, do not enable the affected path silently.

## Complexity Tracking

No unapproved exception. The one shared target avoids two package writers with diverging rules; the in-process broker keeps approval and the atomic publication gate together. There is no new daemon, packaging format, agent runtime or provider stack.
