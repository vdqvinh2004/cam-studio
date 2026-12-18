# T084 native UI QA result

**Follow-up:** [D1 retest](#d1-fix-retest) passed. T084 remains open; the original blocked run is preserved below.

Date: 2026-12-19 (local +07:00), macOS 27.0.1 (`26A434`), Apple Silicon (`arm64`).
**Status: attempted and blocked by a reproducible crash; T084 is NOT ticked.** The run started from main
`5256ab8` and used an offline QA-only fixture host as planned in `evidence/T084/qa-plan.md`. Step 1a passed,
Step 1b crash-blocked the accessibility check, and all later steps/matrix cells/keyboard/VoiceOver checks are
recorded as not checked. No defect was fixed in this run.

## Base, staged build and QA-only fixture host

- **Base/Task commits:** main `5256ab8` (`fix(core,app): forward pinned canon characters into continuity and
  scene pane (review-4 finding 10)`) at QA start; T052 `a709551`; shipping scene entry `81d2a88`; deterministic
  scene presentation tests `c3458b1`. Main advanced concurrently to `d197573` while the run was in progress;
  the separate live qualification attempt used a clean shipping rebuild from `5256ab8..d197573` (see
  `live-claude-qualification.md`).
- **Staged QA app:** `.build/app/CamStudio.app`, bundle id `com.camstudio.CamStudio`, built with
  `sh scripts/build-app.sh` from the QA copy. QA bundle registered once with `lsregister -f`.
- **Fixture package:** `/tmp/camstudio-t084/T084Fixture.camstudio`, generated offline with
  `ReviewFixture.makeProject(in:)` (three product-card shots, 0–900 frames, EN/VI, `Đèn Mini`, facts
  `Warm light.`/`Ánh đèn ấm.` and `Three brightness levels.`/`Ba mức độ sáng.`). Each cell used a fresh copy.
  The root canon starts unapproved, so the approval sheet honestly showed `None` for approved facts,
  character names and pose/expression IDs, and `Series canon` showed “No canon has been approved.”
- **QA-only fixture host (temporary, not committed, removed before the shipping rebuild):**
  - `Sources/StudioProviders/QAT084Provider.swift` returned ready statuses for Claude `.scene` and Codex
    `.text` using `/bin/zsh` as the identity value with version `1.2.3`; it consumed the claim consent and
    reported a fake spawn without spawning anything.
  - `Sources/CamStudio/QAT084QA.swift` built `StudioSettings` with a clean temp provider storage
    `/tmp/camstudio-t084/providers`, a fake `ReviewProviderClient` (`plan`/`still` denied; `sceneApproval`
    logs each fake call to `/tmp/camstudio-t084/receipt.log` after consuming the claim), and a fake
    `CharacterProposeClient` returning `mika`. It pre-seeded terms read, enabled fixture routes and billing
    attestations. Draft/revise replies were the plan's deterministic scene payloads; presence of
    `/tmp/camstudio-t084/force-failure` switches scene replies to raw `{"version":2}`.
  - `CamStudioApp.swift`/`SeriesView.swift`/`ReviewView.swift` were temporarily patched only for the QA host:
    inject the fake settings and character client, set `NSApp.appearance` from the QA profile key
    `studio.t084Appearance`, and wrap `ReviewView.addSceneShot()` in
    `StyleRelease.$override.withValue([.review: true])` (the same test override as tests). Shipping
    `StyleReleases.json` remained `[]`; no shipping provider switch was added.
  - `scripts/build-app.sh` needed a temporary absolute path for the `actool` icon input because the macOS icon
    helper resolved the relative path against an unrelated stale cwd (`/Users/vinhvu/Workspace/CAM/cam-notch/...`)
    and failed. The script was restored before any commit. This is a build-environment workaround, not an app fix.
- **No-live-call receipt:** the only receipt lines produced by the attempted flow were
  `launch settings language=english failureMarker=false` and `sceneApproval sceneDraft failure=false` (one fake
  draft call when Approve was clicked; no vendor binary, `ProviderProcess`, or network call). The process crashed
  before the candidate acceptance path.

## QA plan gaps / environment notes (not app fixes)

- `qa-plan.md` preflight expects the `Scene shot pane` group before Add Scene Shot, but the document window
  embeds `SceneShotView` only after a `SceneShotModel` exists (after approval). Initial AX tree has the
  `Add Scene Shot` toolbar/menu controls, no scene pane group.
- `CamLanguageChoice` raw values are `english`/`vietnamese`, not `en`/`vi`; the QA profile used
  `defaults write com.camstudio.CamStudio studio.language -string english`.
- Changing only `defaults delete -g AppleInterfaceStyle` did not change the hidden `launch_app` appearance
  (the first screenshot was still Dark). For the QA host, the requested `Light` appearance was applied to
  `NSApp.appearance` from `studio.t084Appearance`; the EN-Light-large initial screenshot is visually Light.
  System appearance was restored to Dark after the run.
- The planned `cua-driver` session label `t084` expired between early commands; each run used the matrix-style
  labels (`t084-en-light-large`, `t084-en-light-large-2`) or `live-claude-qual` for the shipping attempt.

## Per-step results (EN-Light-large, 1200×900, Light, English)

| Step | Result | Evidence / observation |
|---|---|---|
| Preflight fixture open | Passed (pane preflight expectation gap noted) | Document window `T084Fixture.camstudio` opened with fixture title, cut shots 3, toolbar `Add Scene Shot` button present; no terms modal; window frame readback matched 1200×900 at 80,80. Screenshot `screenshots/EN-Light-large-step0-initial.png`. |
| 1a Add Scene Shot → approval sheet | **Passed** | Clicking toolbar `Add Scene Shot` opened `Scene generation approval`: route `Claude Code — Scene`, cap `Up to 3 calls per shot`, data rows `Shot brief` with the fixture prompt, `Selected approved facts`/`Approved character names`/`Permitted pose and expression IDs` = `None`, enabled `Decline` and `Approve Up to 3 Calls`. No provider call was logged before Approve. Screenshot `screenshots/EN-Light-large-step1a-approval-sheet.png`. |
| 1b Approve batch → candidate | **Failed — AX crash** | Clicking `Approve Up to 3 Calls` sent exactly one fake `sceneDraft` call (receipt) and closed the sheet, but the next accessibility-tree query crashed `CamStudio`: `EXC_BAD_ACCESS` / `SIGSEGV` `KERN_PROTECTION_FAILURE` in the main-thread AX value callback, recursively through AppKit `NSAccessibilityGetObjectValueForAttribute` and SwiftUI `AccessibilityNode.labelExposedAs` → `@objc AccessibilityNode.accessibilityLabel` → `closure #4 in AccessibilityNode.applyProperties`. Diagnostic report: `~/Library/Logs/DiagnosticReports/CamStudio-2026-12-19-004033.ips`; copy in `evidence/T084/crash-ax-recursion-2026-12-19.ips`. A second launch verified the app stays alive if no AX read is made after Approve: direct click without observe, wait >3s, process still running; screenshot-only `get_window_state` with `include_accessibility_tree:false` captured the `Scene shot` pane and portrait preview. Screenshot `screenshots/EN-Light-large-step1b-draft-candidate.png`. |
| 2 Preview (EN/VI descriptions, motion, editions) | **Not checked** | Blocked by the Step 1b AX crash; no safe post-approval AX read available. |
| 3 Accept candidate | **Not checked** | Blocked by Step 1b. |
| 4 Regenerate one shot / scoped edit; 4c Revise Scene companion | **Not checked** | Blocked by Step 1b. |
| 5 Approve a character (5a–5c) | **Not checked** | Blocked by Step 1b; not attempted. |
| 6 Decline approval (6a scene, 6b character) | **Not checked** | Blocked by Step 1b; not attempted. |
| 7 Force failure and keep accepted picture | **Not checked** | Blocked by Step 1b; not attempted. |

### Matrix cells

| Cell | Result | Reason |
|---|---|---|
| EN-Light-large | Step 1a passed; Step 1b failed (blocker); Steps 2–7 not checked | AX label recursion crash after approval |
| EN-Dark-large | Not checked | Blocked by deterministic Step 1b AX crash on the first cell |
| VI-Light-large | Not checked | Blocked by deterministic Step 1b AX crash on the first cell |
| VI-Dark-large | Not checked | Blocked by deterministic Step 1b AX crash on the first cell |
| EN-Light-small (500×480) | Not checked | Blocked by deterministic Step 1b AX crash on the first cell |
| EN-Dark-small (500×480) | Not checked | Blocked by deterministic Step 1b AX crash on the first cell |
| VI-Light-small (500×480) | Not checked | Blocked by deterministic Step 1b AX crash on the first cell |
| VI-Dark-small (500×480) | Not checked | Blocked by deterministic Step 1b AX crash on the first cell |

### Keyboard path and VoiceOver / accessibility audit

- **Keyboard pass:** Not checked. The pointer flow already cannot get past the AX crash; Return/Escape checks
  and Tab order were not attempted or claimed.
- **VoiceOver / accessibility audit:** Failed as a block at Step 1b. Before Approve, the initial AX tree exposed
  145 elements and the expected toolbar/menu controls (`Add Scene Shot`, role button, id
  `camstudio.sceneShot.add`). After approval, any AX read (the driver's postcondition observation or
  `get_window_state`) triggers the recursion crash above, so identifiers such as
  `camstudio.sceneShot.preview`, `.description`, `.calls`, `.accept`, `.discard`, `.findingsEmpty` and
  VoiceOver traversal could not be verified. Spoken VoiceOver was not separately performed.

## Defects found (repro steps; not fixed)

### D1 (blocker) — AX query on the scene pane after approval crashes CamStudio with unbounded accessibility-label recursion

- **Where:** document window scene pane after approving a scene draft (`SceneShotView` / `SceneMotionPreview`
  accessibility tree), on QA host built from main `5256ab8`; reproduced twice on macOS 27.0.1 arm64.
- **Repro:**
  1. Launch the QA fixture host (or a build with a ready Claude scene route and offered review style) on a
     T084 fixture cut and open `T084Fixture.camstudio`.
  2. Click `Add Scene Shot`; the `Scene generation approval` sheet opens with route `Claude Code — Scene`.
  3. Click `Approve Up to 3 Calls` and wait for the fake draft reply (one scene call logged).
  4. Ask an accessibility client for the tree — e.g. `cua-driver call get_window_state` on the document
     window, or include an `expect`/`wait_for` AX check after the click. `run_steps` itself fails with
     `no window of app "CamStudio"` ~9.8 s later because the process crashes.
- **Observed:** `SIGSEGV` `KERN_PROTECTION_FAILURE` at the stack guard region; faulting thread repeats
  `AppKit _accessibilityGetAssociatedObjectForAttribute` → SwiftUI `AccessibilityNode.labelExposedAs` /
  `AccessibilityNode.accessibilityLabel()` → SwiftUI `applyProperties` recursively until the stack is
  exhausted. Crash report copy: `T084/crash-ax-recursion-2026-12-19.ips`.
- **Workaround observed:** clicking Approve and waiting without any AX read leaves the process alive and
  the visual pane shows a `Scene shot` preview; the crash is triggered by AX label resolution. This blocks
  VoiceOver users and all AX-based QA on the pane.

## Evidence index

- `screenshots/EN-Light-large-step0-initial.png` — initial document window (Light, 1200×900, fixture cut).
- `screenshots/EN-Light-large-step1a-approval-sheet.png` — real scene approval sheet, route/cap/data rows/actions.
- `screenshots/EN-Light-large-step1b-draft-candidate.png` — screenshot-only checkpoint after Approve, before
  any AX read, showing the embedded `Scene shot` pane and preview.
- `screenshots/live-claude-settings-providers.png` — shipping `Settings > Providers` rows (before billing
  attestation toggle): no Claude scene route row or scene qualification control.
- `screenshots/live-claude-settings-providers-attested.png` — same rows with the Claude billing-attestation
  checkbox checked.
- `crash-ax-recursion-2026-12-19.ips` — sanitized copy of the AX recursion crash diagnostic.
- `live-claude-qualification.md` — owner-approved Claude scene qualification attempt and result.

T084 remains open in `specs/002-scene-dsl/tasks.md` because the run did not pass all steps and no remaining
matrix/keyboard/VoiceOver checks were applicable without resolving D1.

## D1 fix retest

2026-12-19 (+07:00), macOS 27.0.1 (`26A434`), arm64, SDK 27.2. On the original code, Add Scene Shot and Approve both completed; the post-Approve AX read then crashed the app. A per-attribute AX walk stopped at `camstudio.sceneShot.description`. Dropping only the custom accessibility label from the selectable scene description eliminated the crash and let AppKit report the full description as the native text value. The preview retains its image label. The hosting-view regression makes a real approved batch complete against an offline reply and reads titles, descriptions and values throughout the window's AX tree. On the unfixed view it did not find the full scene description.

- **Draft candidate (EN, Dark, 1200×900):** Cua Driver `launch_app` → shipping Add Scene Shot → Approve Up to 3 Calls → `get_window_state`. The same PID returned a non-degraded, untruncated tree with the scene image and full description, a lint finding, `1 of 3 used`, and Discard, Revise and Accept actions. `cmd+q` targeted only the QA instance; its windows then disappeared. [Post-Approve screenshot](T084/screenshots/D1-post-approve-AX.png).
- **Refused reply:** A separate offline `{"version":2}` fixture also returned a usable AX tree after Approve, with the refusal reason, `At version` and the Repair action.
- **Fixture boundary:** An isolated QA copy of the app used a temporary in-memory `.sceneApproval` client and the `.review` style override, plus a fresh copy of `T084Fixture.camstudio` per launch. Each Approve used one fixture reply; no vendor subprocess or live provider call was made. The fixture injection was not shipped.
- **Not checked in this retest:** spoken VoiceOver, keyboard/focus walkthrough, the remaining appearance/language/window matrix, and the rest of the T084 end-to-end steps.
