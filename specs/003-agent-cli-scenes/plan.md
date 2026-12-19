# Implementation Plan: SceneV1 agent CLI and skill

**Target**: `main` | **Date**: 2026-12-19 | **Spec**: [spec.md](spec.md)

**Input**: [Owner decisions 7–10 and 12](../../docs/research/DECISIONS.md), [feature 002](../002-scene-dsl/spec.md) and [design research](research.md). Decision 12 replaces the reload part of decision 10.

## Summary

The offline helper reads and validates saved packages, lints SceneV1 and creates external preview PNGs. `scene accept` requests review in the already-open app. After one-use approval, the app applies the change through its existing scoped accept, Undo/Redo and normal save; no separate publication or reload. One-click provider behavior stays unchanged.

## Technical Context

- Swift 6, SwiftPM, Apple Silicon macOS 27+, current CamKit pin and no new dependency. `StudioProject` owns the existing bounded package read/validate seam. It can depend on `StudioCore` and `StudioMedia`; it must not depend on CamKit, SwiftUI or StudioProviders. `StudioCLI` depends on the read-side library and cannot link or call the app's package writer. Use `StudioCLI` as the internal product name to avoid colliding with `CamStudio` on case-insensitive volumes.
- Keep app staging, package writes, `F_FULLFSYNC`, normal native document save, edit handling and localized errors in `CamStudio`. Share path/format/validation primitives where needed. No second writer or package format change. The broker handles volatile approval only; do not add a synchronous save to its result contract.
- Test with stored SceneV1 and synthetic media. Keep the existing scoped render, render budget, package save/crash and SceneV1 interoperability tests. Verify separately: command contract, native approve/undo/save/dirty and busy handling, and signed app extraction. Measure preview time/RSS on a representative package; 002's under-0.5-s typical-frame goal is not a deadline or a reason to loosen guards.
- Preserve 002 OD-3 and route-specific style release. Candidate availability uses the union of passing shipped records, not qualification of the external agent. With no releases, read-only context/schema and accepted-scene preview still work. Only synthetic test fixtures may inject test releases.

## Constitution Check

| Gate | Design |
|---|---|
| I. Native macOS/CamKit | Review, normal Undo/Redo and save stay in the document UI. App review, installation and refusals are accessible in EN/VI. |
| II. User-owned providers and bounded effects | Constitution 2.2.0 distinguishes app-initiated calls from the user-run agent. No new calls or provider handling in the helper, broker or installer. |
| III. Rights-clean media | No import or export change; existing admission stays authoritative. |
| IV. Portable packages and scoped regeneration | Exact in-app approval, stale guards and normal validated save remain. No CLI-induced external publication exists to reconcile. Preserve unsaved work and leave active renders/exports alone. |
| V. Evidence | Prove one-use approval, concurrent/late requests and normal save locally. Reload is not exercised by this feature. Native and signed-build evidence stays separate. |
| Platform and release | Ship the signed helper/skill with the app, never with an independent updater. |

### Constitution amendment 2.2.0 — approved text

The owner ratified [Constitution 2.2.0](../../.specify/memory/constitution.md) on 2026-12-19; see [T001](evidence/owner-gate.md) and the [original approved wording in the plan](https://github.com/vdqvinh2004/cam-studio/blob/4b24104/specs/003-agent-cli-scenes/plan.md#constitution-amendment-220--approved-text). Decision 12 narrows 003 to normal app-only saves rather than changing the constitution or waiving its safeguards for any other feature.

### Risk gate after decision 12

[T002](evidence/R-03-reload.md) did not qualify SwiftUI baseline replacement. [T003](evidence/R-03-publication.md) proved the standalone swap/gate but did not qualify app reload or normal save. Neither is a prerequisite for extracting a read-only seam. **T004 is unblocked** after T001; no shared writer or external publication/reload dependency remains. Normal native scene apply/save must still be proved before shipping `scene accept`; the autosave anomaly in T002 is evidence to check against the actual app workflow, not proof of a shipping regression. Block accept if native save fails; don't add another save/reload path as a workaround.

## Project Structure

```text
specs/003-agent-cli-scenes/   # spec, plan, research, data model, quickstart, tasks and evidence
                              # contracts/cli.md and contracts/confirmation.md
Sources/StudioProject/        # ProjectPackage, ProjectPackageReader, shared package checks and wire DTOs
Sources/StudioCLI/            # Main and CLI command handlers, bounded external PNG output
Sources/CamStudio/            # ProjectPackageIO writer and localized errors; existing StudioDocument,
                              # ReviewSession and future SceneApprovalBroker/SceneApprovalView
Sources/StudioMedia/          # guarded preview frame entry point
Tests/StudioProjectTests/     # read-only/package validation fixture and future scene context tests
Tests/CamStudioTests/         # normal accept/save, broker and native fixtures
Tests/StudioCLITests/         # future command/subprocess tests
skills/camstudio/             # opt-in Agent Skill and workflow reference
Package.swift                 # StudioProject and internal StudioCLI product
scripts/{build-app,release}.sh # future helper signing and extraction smoke checks
```

**Ownership**: Project lane owns the library and its tests; App lane keeps the writer, native document, App tests, installer and script/package joins. CLI owns the helper, its tests and the skill; Media owns guarded draw. T004 is a one-writer extraction join. No Providers/Core behavior changes.

## Delivery and verification

1. T004 adds the read-side foundation and an internal CLI build product with no commands enabled. Verify that the executable's own dependency graph excludes the app and write API and existing package/save behavior remains intact.
2. US1 delivers read, validate, lint and preview. US2 reuses in-app acceptance and normal save, with separate native proof required before enabling the bridge. US4 adds the skill and verified distribution. Story/task numbers are retained; old US3 reload tasks are retired.

## Complexity Tracking

One shared reader and one app-owned writer. No new daemon, package format, provider stack, save coordinator or reload path.
