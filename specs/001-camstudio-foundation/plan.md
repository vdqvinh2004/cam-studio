# Implementation Plan: CamStudio Foundation

**Branch**: `main` (Spec Kit feature `001-camstudio-foundation`) | **Date**: 2026-12-17 | **Spec**: [spec.md](spec.md)

**Input**: [Feature specification](spec.md) and [owner decisions](../../docs/research/DECISIONS.md)

## Summary

Build a macOS document app that turns one prompt into the same 30-second portrait review in two
language editions. Prove offline rendering and portable project recovery with fixtures first. Put
live CLI planning, Codex stills and optional VieNeu presets behind independent gates. Separate
revision, provider and media logic so four workers can implement against small contracts.

## Technical Context

- **Language/Version**: Swift 6 language mode, one SwiftPM package; build with the current Xcode SDK
  (local inspection: macOS 27.2 SDK, 27.0.1 runtime, arm64).
- **Primary Dependencies**: CamKit **exact `0.9.0`** with a committed `Package.resolved`, no older
  pin or local-path substitute; released tag points to `8a0171a`. Apple SwiftUI, AppKit, Foundation, UniformTypeIdentifiers, Core
  Graphics/Core Text, ImageIO, AVFoundation/AVFAudio, VideoToolbox, CryptoKit. MIT `libebur128`
  v1.2.6 metering source in `StudioLoudness`, private to `StudioMedia`; verify exact upstream source
  and notices. App-managed optional VieNeu v3 Turbo ONNX CPU engine runs in a bundled signed helper;
  qualify the exact pinned helper, pack and payload before distribution. User-installed vendor CLIs are separately qualified integrations, not dependencies
  to ship or install. No hosted app service, FFmpeg, browser renderer or user-managed Python.
- **Storage**: Versioned `.camstudio` file package; validated value snapshots and hashed accepted
  media. App Support holds approved data packs; temporary jobs and rebuildable preview cache stay
  outside the document. User credentials stay with the vendor CLI.
- **Testing**: Swift Testing for Core, Provider and Media; app integration, synthetic package/trust
  cases and in-process export inspection; native Cua-driver QA and isolated same-signer update QA.
  Default automated tests make no vendor requests, downloads, charges or real installs.
- **Target Platform**: Apple Silicon macOS 27.0+. Use the new SwiftUI `Document` with `DocumentGroup`
  first, native coordination and undo registration for each accepted edit so autosave tracks dirtiness.
- **Project Type**: Regular Dock/document macOS desktop app; direct GitHub distribution.
- **Performance Goals**: 30 seconds ± one 30 fps frame, 1080×1920, 3–5 shots; validate decoded output
  and loudness. Record cold/warm stage timings, render speed, process-tree peak memory and cache/disk
  use on target hardware; do not publish latency claims before measurement. Stream frames using a
  bounded pool and keep IO/rendering off the main actor. Return progress and responsive cancellation.
- **Constraints**: One cloud attempt at a time across the app, exact-operation consent, no automatic
  live retry or fallback, isolated private scratch, no project path in provider calls. Validate all
  input/output at boundaries with version, size, graph and rights checks. Release requires at least
  one qualified subscription text route; image and optional TTS availability are independent.
- **Scale/Scope**: Solo/local project, two episode acceptance proof, up to two language editions per
  cut. Initial writer can rewrite bounded packages; no database, collaboration engine, speculative
  local inference framework or general-purpose timeline in feature 001.

## Constitution Check

| Gate | Before research | After design |
|---|---|---|
| I. Native/CamKit/en+vi | Pass: regular Mac app, Apple APIs first | Pass: document group, undo/coordination, pinned kit, menus and accessibility matrix |
| II. User-owned providers | Pass: no borrowed auth or paid fallback | Pass: route qualification and consent, stdin only, bounded attempt, schema/domain checks and no code execution |
| III. Rights and exports | Pass: synthetic/cleared media first | Pass: asset provenance, exact pack qualification and activation, private voice separated from render inputs |
| IV. Package and canon | Pass: files travel, revisions and scope preserved | Pass: file/graph bounds, snapshot compare-and-commit, approve canon separately, old episode remains |
| V. Tests and evidence | Pass: fixtures before live work | Pass: quickstart distinguishes offline, actual Mac, authorized route and release evidence |
| Release | Pass in design; external pin was pending at start | CamKit `0.9.0` released; build and install still require executed document checks and signed release evidence |

No exceptions. This is design compliance, not runtime qualification or permission to run live work.

## Project Structure

### Documentation (this feature)

```text
specs/001-camstudio-foundation/
├── spec.md
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── checklists/requirements.md
├── contracts/
│   ├── document-and-ui.md
│   ├── provider.md
│   └── media.md
└── tasks.md
```

### Source Code (repository root; proposed, not present yet)

```text
Package.swift / Package.resolved
Sources/
├── StudioCore/        # Typed snapshots and validation, plan/revision/canon, invalidation
├── StudioProviders/   # Detection, safe CLI adapter gates and attempt protocol
├── StudioMedia/       # Native visuals, voice/music/mix, captions and export
│   └── VoiceRuntime/   # Engine helper source and pinned arm64 dependency lock; Media lane
├── StudioLoudness/    # Private metering C target; StudioMedia lane owns it
└── CamStudio/         # Per-document jobs and IO, native UI, CamKit Settings/updates/resources
Tests/
├── StudioCoreTests/
├── StudioProvidersTests/
├── StudioMediaTests/
└── CamStudioTests/    # Fixture app integration and isolated environment; no real account
scripts/               # Build/sign/verify, render measurement and repeatable QA
```

**Structure Decision**: Provider and Media consume core value types but do not depend on each other.
App owns coordination and atomic document commit; only it imports CamKit. Core is independent of
SwiftUI, process APIs and rendering. The App/scripts worker owns the shared SwiftPM manifest and
lockfile; no other lane edits them during parallel tasks. Exclude evidence and helper source/lock
paths from Swift compilation; only explicit fixture resources enter test bundles. Use synthetic providers and media at
integration seams, never hidden fixture providers in a release build.

**Execution**: Phase 0 resolves choices in [research.md](research.md) from owner decisions and R1–R3;
no research sub-dispatch on this assignment. Phase 1 defines [data model](data-model.md), [document/UI](contracts/document-and-ui.md),
[provider](contracts/provider.md), [media](contracts/media.md), and [validation](quickstart.md).
Implementation is deferred to the [task phases](tasks.md).
