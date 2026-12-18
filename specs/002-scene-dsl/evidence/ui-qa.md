# T084 native UI QA result

**Status:** full T084 matrix run passed on main `8d9ee4d` (2026-12-19, +07:00); **T084 is ticked**, with D3's
no-change re-acceptance path fixed in a follow-up (see [Fixed finding D3](#fixed-finding-d3) and spoken
VoiceOver left as an owner manual check (not claimed as passed). The original blocked run and the
[D1 fix retest](#d1-fix-retest) are preserved below.

Date: 2026-12-19 (local +07:00), macOS 27.0.1 (`26A434`), Apple Silicon (`arm64`), SDK 27.2.
The full run used the real `ReviewView`/`SceneShotView` document window, the shipping `Add Scene Shot` toolbar
and ⌘⇧A command, and the temporary QA-only fixture host described in the run section; no live provider was
called.

## Full T084 matrix run (main `8d9ee4d`)

- **Base/commits:** started from main `8d9ee4d` (`docs(specs): note pending scene acceptance fixes`), which
  includes D1 `19d5000`, `ac1fbf6` pending acceptance settlement, and `a15f196` preview/export blocking. The
  QA host was uncommitted and removed before the final shipping build/test. Small accessibility fix and its
  regression test are committed separately (see Defects).
- **QA-only fixture host (temporary, not committed, removed before final build):** `Sources/CamStudio/QAFakeHost.swift`
  and `Sources/StudioProviders/QAFakeProvider.swift`; temporary host-only hooks in
  `CamStudioApp.swift`/`ReviewView.swift`/`SeriesView.swift` injected clean QA defaults (bundle
  `com.camstudio.CamStudio.t084matrix`), fake `.sceneApproval`/character clients and the `.review`
  `StyleRelease` override, set Light/Dark appearance and enabled fixture routes/terms/billing attestation
  only in the isolated QA copy. `Add Scene Shot` was the shipping control and the document window mounted the
  real `SceneShotView`. The fake `sceneApproval` returned the fixture scene (draft/revise/refusal from
  `{"version":2}` when `/tmp/cs-t084-matrix/force-failure` existed), logged call purposes to
  `/tmp/cs-t084-matrix/calls.log`, and the host logged accepted head plus asset digests (render digest) and
  cancelled acceptance outcomes. `ReviewProviderClient.plan`/`.still` were denied; `CharacterProposeClient`
  returned `mika`. Zero vendor binaries, network calls or live provider calls were made; every cell receipt
  contains only fixture call purposes (`scene sceneDraft refusal=false`, `scene sceneRevise refusal=false`,
  `character`, `scene sceneDraft refusal=true`) plus accepted head/cancel lines.
- **Staged QA app:** `sh scripts/build-app.sh` from `.build/app/CamStudio.app`, copied to
  `/tmp/cs-t084-matrix/CamStudio.app`, `CFBundleIdentifier` changed to `com.camstudio.CamStudio.t084matrix`
  and ad-hoc re-signed (`codesign --verify --deep --strict` passed). All GUI actions/screenshots/AX reads used
  the `cua-driver` CLI only; local Swift helpers were read-only AX focus/identifier inspectors and image OCR.
- **Fixture package:** fresh copy of `/tmp/camstudio-t084/T084Fixture.camstudio` per cell; base head
  asset digests were the four fixture assets. Each cell used a clean defaults profile and fresh project copy.
- **Shipping check:** `swift build` and the full `swift test` on the final tree with the QA host removed
  passed (161 tests in 26 suites).

### Per-step results (all 8 cells; EN-Light-large shown, every cell ran the same checks)

| Step | Result | Evidence / observation |
|---|---|---|
| 0 Preflight | Passed | Window title `T084Fixture.camstudio`; `Review cut` and `Add Scene Shot` button/id `camstudio.sceneShot.add` present; no `Provider terms`. Large readback exactly 1200×900 at 80,80; small requested 500×480 returned outer 500×532 (52 pt title bar) with 500×480 content and was recorded as geometry note, not clipped. `previews/00-preflight.jpg`. |
| 1a Add Scene Shot → approval sheet | Passed | Approval sheet: heading `Generate a scene for this shot?`, cap `Up to 3 calls per shot`, route `Claude Code — Scene`/VI `Claude Code — Cảnh`, `Shot brief`, `Selected approved facts`, `Approved character names`, `Permitted pose and expression IDs`, Decline/Approve ids `camstudio.sceneApproval.decline`/`.approve`; provider call count stayed zero before approval. Cua renders the approval data rows as `AXUnknown`; labels are present and values are covered by view/unit checks (noted, not hidden). `previews/01-approval.jpg`. |
| 1b Approve → candidate | Passed | One fake `sceneDraft` call. Pane shows exact EN/VI preview image label and native static text description, lint finding (`Lint finding`/`Phát hiện kiểm tra tự động`, localized `title` detail), `Scene findings` outline, `Provider calls used: 1 of 3`/VI, Revise/Discard/Accept. Native AX ids: `.preview`, `.description`, `.calls`, `.accept`, `.discard`, `.followUp`, `.findings`, `.finding.0`; `.findingsEmpty`/pending ids absent. `previews/02-draft.jpg`, small scrolled visible/actions previews. |
| 2 Editions, motion | Passed | Narration and captions switched `English`→`Tiếng Việt` and back: exact VI then EN image label/value matched; VI cells ended on VI edition (also toggling EN) so all later VI postconditions were VI. Revised vs draft screenshot hashes differed; two revised-preview screenshots 1.2 s apart differed in every cell (camera motion playing with Reduce Motion off). `previews/03-edition-vi*.jpg`, `04-edition-en.jpg`, `05-motion-*.jpg`, `05-motion.json`. |
| 4c Revise Scene before accept | Passed | Revise control ran a second fixture call (`sceneRevise`), count `2 of 3`; `No scene findings`/`Không có phát hiện nào trong cảnh` text shown, findings outline gone, Revise gone, Accept/Discard remain. Native AX id `camstudio.sceneShot.findingsEmpty` present, `.findings`/`.finding.0` absent. `previews/05-revise*.jpg`, `05-revise.axids.json`. |
| 3 Accept candidate | Passed | Clicking/Return accepting candidate started pending (`Accepting scene…` busy indicator, `Cancel Scene Acceptance` id `.cancel`, Add Scene Shot disabled), then host accepted receipt committed a new head + render digest; settled pane shows accepted preview/description, no pending/accept/discard/revise, Add re-enabled. Native ids `.preview`, `.description`, `.calls`, `.add` present; `.accept`/`.discard`/`.followUp`/`.accepting`/`.cancel` absent. `previews/06-accept-pending.jpg` and settled state JSON `06-accept.json`; keyboard pending evidence is under `keyboard-EN-Dark-large/previews/10-accept-pending.jpg`. |
| 4a Scoped edit preview | Passed | Scene picker `Scene 1`/`Cảnh 1`, Grade `Neutral`→`Darker`/`Trung tính`→`Tối hơn`, Preview Change opened confirmation with heading `Apply this change?`/`Áp dụng thay đổi này?`, scope message `Only Scene 1 is regenerated. Other shots and accepted files stay unchanged, and you can undo this.`/VI and Apply/Cancel actions. `previews/08-scope.jpg`. |
| 4b Apply change | Passed | Status `Change applied. Choose Undo to revert it.`/VI shown; call count unchanged; accepted preview retained. On-disk package diff accept→apply was empty in every cell because the fixture package was not flushed from memory during the UI flow; accepted revision/render digest came from the QA host receipt, and byte-level scoped media preservation remains the Core/Media tests' coverage (recorded as a QA evidence limit). `previews/09-apply-visible.jpg` (small cells) and AX checkpoint `09-apply.json`. |
| 5a Character approval | Passed | Character provider set to `Codex`; approval sheet heading `Propose a character?`/VI, `One call`, `Data sent`, `Base character`, `Proportions`, `Palette slots`, `Outfit choices`, `Poses`, `Expressions`, Approve/Decline ids `camstudio.characterApproval.approve`/`.decline`; no character call logged before approval. `previews/10-codex.jpg`, `previews/11-character-approval.jpg`. |
| 5b Character review | Passed | Approve One Character Call ran one fixture `character` call; review sheet shows `Review Proposed Character`, `mika`, `host-v1`, `headScale`, `#F5A623`, `jacket`, `idle`, `focused`, Reject Proposal/Approve Character ids `camstudio.characterReview.reject`/`.approve`. `previews/12-character-review.jpg`. |
| 5c Character canon | Passed | Approve Character closed review; Series canon shows `Name: mika`, `host-v1`, `headScale`, `#F5A623`; review controls gone. `previews/13-character-canon*.jpg`. |
| 6a Decline scene approval | Passed | New approval sheet declined; previous accepted preview/description remained; no new scene call logged; count unchanged. `previews/14-scene-sheet.jpg` (and `14-decline-scene-visible.jpg` in small cells). |
| 6b Decline character | Passed | Character proposal declined from its approval sheet; canon still `Name: mika`; no character call logged; count unchanged. `previews/15-decline-character.jpg`. |
| 7 Forced failure | Passed | Force-failure marker produced one refused draft (`scene sceneDraft refusal=true`) at 1 of 3; localized refusal reason + recovery shown, accepted preview remained, Repair Scene action/id `.followUp` present; native `.failure`, `.failureGroup`, `.failureDetails`, `.failure.issue.0` present; `.accept`/`.discard` absent. Failure issue native AX value contains reason plus `At version`/VI `Tại version` (after this run's accessibility fix). `previews/16-refusal*.jpg`, `16-refusal.axids.json`. |

### Matrix cells

| Cell | Result | Accepted head / render digest | Evidence |
|---|---|---|---|
| EN-Light-large | All steps PASS | `68AC3FD7-2B3E-4013-AB8E-F601E59879B5` / `9df7b657…` | `run-2026-12-19/EN-Light-large/` |
| EN-Dark-large | All steps PASS | `26D63946-FE8E-47EC-B834-DBAAB24A0204` / `901d5786…` | `run-2026-12-19/EN-Dark-large/` |
| VI-Light-large | All steps PASS | `2CF2AFBB-3B04-4C69-A890-AB5E357311F6` / `c7270035…` | `run-2026-12-19/VI-Light-large/` |
| VI-Dark-large | All steps PASS | `148E8ACB-6D1B-4F2A-A2D9-C5F1F3F21CD7` / `857866c5…` | `run-2026-12-19/VI-Dark-large/` |
| EN-Light-small (500×480 content) | All steps PASS; outer 500×532 recorded | `CEFDFE76-EF0D-4DFA-B7F1-3C7B036777E6` / `5ed9796d…` | `run-2026-12-19/EN-Light-small/` |
| EN-Dark-small (500×480 content) | All steps PASS; outer 500×532 recorded | `8D1F7117-C11C-49BC-AA0B-9E8487739352` / `ed5f87f6…` | `run-2026-12-19/EN-Dark-small/` |
| VI-Light-small (500×480 content) | All steps PASS; outer 500×532 recorded | `A93659F6-B67E-44BD-81DF-3BE8BB8FD0CB` / `406cb329…` | `run-2026-12-19/VI-Light-small/` |
| VI-Dark-small (500×480 content) | All steps PASS; outer 500×532 recorded | `D00F8FC5-DBA1-4E0E-A759-F06D9B81699A` / `e573213a…` | `run-2026-12-19/VI-Dark-small/` |

Small cells scrolled the real Form before named actions and captured scrolled checkpoints for Review cut/scene
pane/actions, Scene edit, character section and refusal; all targets were reachable by scrolling (no dead/unreachable
control). Because Cua's AX frames stay content-relative while the Form scrolls, scrolling was verified with
screenshots/OCR rather than frame movement. The scroll direction note: cua-driver wheel `up` moves the form
viewport down (natural scrolling) — recorded as a tool quirk, not an app defect.
Full per-cell AX checkpoint JSON, `*.axids.json`, `calls.log`, `99-summary.json` and screenshots are in
`evidence/T084/run-2026-12-19/<cell>/` (previews are 800px JPEG conversions of the original PNG captures).

### Keyboard-only pass, focus order, undo/redo, pending acceptance (EN-Dark-large, 1200×900)

Evidence paths in this section are under `run-2026-12-19/keyboard-EN-Dark-large/`. Run after the pointer matrix flow with `Full Keyboard Access` (`AppleKeyboardUIMode`) temporarily set to 2
because the host default was 0 (Tab would skip buttons/popups); restored to 0 after the pass and verified.
Keys/shortcuts were delivered with cua-driver foreground key events; sheets were targeted by their
`list_windows` sheet window id. Popup value changes (Grade, Character provider) used the accessibility
`set_value` action, not pointer clicks; every action trigger/cancel in this pass was keyboard (⌘⇧A, Tab, Space,
Return, Escape, ⌘Z, ⇧⌘Z).

- **Sheet and candidate keyboard semantics:** ⌘⇧A opened the approval sheet; Escape declined it with zero
  calls; ⌘⇧A → Return approved the draft (one `sceneDraft`); focused candidate Return accepted it (pending then
  committed); Escape on the candidate discarded it with no additional call. Character flow: Escape declined
  the character approval sheet with no call; Return approved one character call and opened review; Escape on
  review rejected the proposal without touching canon; Return on the reopened review approved `mika` into
  canon. Two fixture `character` calls were logged total (one rejected, one approved). Receipt and step
  snapshots are in `run-2026-12-19/keyboard-EN-Dark-large/calls.log` and `99-summary.json`.
- **Observed focus order (read-only AX focus helper, every step a separate `run_steps` Tab with observe):**
  - Scene approval sheet: initial Decline (`camstudio.sceneApproval.decline`) → Tab Approve Up to 3 Calls
    (`camstudio.sceneApproval.approve`) → Tab Decline → Tab Approve → Tab Decline (logical cycle; focus ring
    screenshot `previews/02-sheet-focus-visual.jpg`).
  - Scene document pane after candidate: initial `Not selected` (Character provider) → `English` (edition) →
    `Cleared narration` → `Cleared narration` → Scene findings outline (`camstudio.sceneShot.findings`) →
    Discard scene candidate (`camstudio.sceneShot.discard`) → Revise scene from lint findings
    (`camstudio.sceneShot.followUp`) → Accept scene candidate (`camstudio.sceneShot.accept`) → `Scene 1` →
    `Neutral` → Preview Edition (`camstudio.export.preview`) → Export Edition… (`camstudio.export.export`);
    no focus trap, visible focus ring screenshot `previews/06-pane-focus-visual.jpg`.
  - Confirmation dialog: initial Cancel (`action-button-2`) → Tab Apply Change (`action-button-1`) → Tab
    Cancel → Tab Apply Change; `previews/12-dialog-focus-visual.jpg`. Escape cancelled the dialog with no
    status change and restored focus to Preview Change.
  - Character approval sheet: initial `Exact text to send` link → Tab Decline
    (`camstudio.characterApproval.decline`) → Tab Approve One Character Call
    (`camstudio.characterApproval.approve`) → Tab link (cycle).
- **Scoped edit + Undo/Redo:** Preview Change was focused via Tab and opened with Space; grade Darker was
  applied with focused Apply Change + Space; Cmd+Z produced native status
  `AXStaticText = "Change undone. Choose Redo to reapply it."` and Cmd+Shift+Z produced
  `AXStaticText = "Change applied. Choose Undo to revert it."`; the accepted preview description stayed
  present and fixture call count stayed unchanged through apply/undo/redo (`previews/15-applied.jpg`,
  `16-undone.jpg`, `17-redone.jpg`, `99-summary.json`).
- **Pending acceptance (new `ac1fbf6` behavior) verified in keyboard + native AX:** during accepted candidate
  the tree exposed `AXBusyIndicator (Accepting scene…)` and `AXButton (Cancel Scene Acceptance)` with id
  `camstudio.sceneShot.cancel`; `Add Scene Shot` rendered as a disabled button line without actions/id and
  AX identifiers `.accepting`/`.cancel`/`.add` were present while `.accept`/`.discard` were absent. Focus
  moved to `Cancel Scene Acceptance` (`camstudio.sceneShot.cancel`) during pending, then after settlement
  returned to the cut controls (`AXPopUpButton = "English"`, Narration and captions) and Add Scene Shot was
  enabled again; `.accept`/`.discard`/`.accepting`/`.cancel` were absent and `.preview`/`.description`/
  `.calls`/`.add` present (`previews/10-accept-pending.jpg`, `19-pending.jpg`, `19-settled.jpg`,
  `.axids.json`).
  Pressing Escape while pending (Cancel Scene Acceptance focused, cancelAction) produced the cancelled card
  with exact strings `Scene generation was cancelled. The shot is unchanged.` and `Start a new scene request
  when you are ready.`; the previously accepted preview/description remained, candidate/pending controls were
  gone, Add Scene Shot was enabled, focus returned to the English edition picker, and the host receipt logged
  `accepted cancelled head=<same accepted head>` with no new accepted head (`previews/21-cancelled.jpg`,
  `99-summary.json`, `calls.log`). QA fixture pending checks alternate revised/draft candidates because of
  open finding D3 below.
- **Spoken VoiceOver — owner manual check (NOT run, NOT passed):** this agent cannot verify speech output.
  Owner check on macOS 27: enable VoiceOver, repeat the scene approval/candidate/refusal/character/confirmation
  sheets with spoken output: confirm spoken roles/labels/values/order, the accepted preview image label and
  full description, localized findings-empty and failure reason/recovery text, cancel/accept/repair button
  names, the `Accepting scene…` status and `Cancel Scene Acceptance` announcement, focus announcements when
  focus moves to Cancel and returns, and the applied/undone/redo status messages. No spoken VoiceOver claim is
  made by this run.

### AX tree audit

- Per-cell native AX identifier dumps (`*.axids.json`) verified at 01-approval, 02-draft, 05-revise,
  06-accept, 11-character-approval, 12-character-review and 16-refusal for all 8 cells:
  `camstudio.sceneApproval.approve`/`.decline`, `camstudio.sceneShot`, `.preview`, `.description`, `.calls`,
  `.accept`, `.discard`, `.followUp`, `.findings`, `.finding.0`, `.findingsEmpty`, `.add`,
  `camstudio.characterApproval.approve`/`.decline`, `camstudio.characterReview.approve`/`.reject`,
  `.failure`, `.failureGroup`, `.failureDetails`, `.failure.issue.0`.
- `camstudio.sceneShot.findingsEmpty` was discoverable in the document window after Revise (and absent while
  the lint finding was present); it was also confirmed via the existing hosting-view AX walk unit test.
- Pending identifiers in keyboard pass: `camstudio.sceneShot.accepting`, `.cancel`, `.add` (disabled) while
  pending; accept/discard absent; cancelled card uses `.failure` and restores accepted ids.
- Failure issue native value after the fix contains the reason plus localized detail (`At version`/VI
  `Tại version`) and passes the updated test that checks `.value`, not only a custom label.

### Defects fixed in this run

- **Small accessibility defect — failure issue did not expose its reason/detail in the native text value.**
  `SceneShotView.failureSection` set a custom `.accessibilityLabel` on a selectable `Text` containing only
  `issueDetail`, so the native AX value lacked the reason; D1 already removed the same custom-label pattern
  from the scene description for recursion safety. Root fix in `Sources/CamStudio/SceneShotView.swift`:
  render `issueDescription(issue)` (localized reason + detail) as the selectable text and drop the custom
  label. `Tests/CamStudioTests/SceneShotAccessibilityTreeTests.swift` now walks AX values and asserts the
  failure issue `.value` contains the unsupported-version reason and `At version` (plus AXSpeech helper).
  Verified by the focused test run and full `swift test` (161 tests/26 suites passed).

### Fixed finding D3

- **Re-accepting an identical deterministic scene reported stale head instead of no change — fixed.**
  Repro: fresh fixture → Add Scene Shot → Approve draft → Accept (one accepted scene committed) → Add Scene
  Shot again → Approve the same draft → Accept. Previously the candidate was discarded and the pane showed the
  stale-head message “The project changed before this result could be applied, so the candidate was
  discarded. Generate this scene again from the current project revision.”; no new head was accepted. The
  debug host log showed `addSceneShot`, `approve`, and `onAccept` all observed the same live head, so the
  project did not change: `ReviewSession.acceptSceneShot` computed `intent.scope` before starting the job and
  caught all errors from it as `.stale`, mapping `ScopedEditError.noChange` (shot visual already equals the
  proposed scene) to staleHead.
  **Fix:** `ReviewSession.acceptSceneShot` now maps `ScopedEditError.noChange` from `intent.scope` to its own
  `SceneAcceptanceOutcome.noChange` / `SceneStatus.noChange` outcome before claiming activity or starting a
  job, so the document and accepted revision are untouched and the session batch is closed. The pane's
  `SceneShotModel.finishAcceptance(.noChange)` discards the candidate, keeps the accepted picture, closes the
  approval batch, marks the attempt `.candidate` and sets `SceneFailure.noChange`. `SceneShotView` shows an
  informational card with exactly `This scene is already accepted. Nothing changed.` (EN) /
  `Cảnh này đã được chấp nhận. Không có gì thay đổi.` (VI), exposes the same single message as its
  accessibility label, and posts it through `AccessibilityNotification.Announcement` for VoiceOver. Only a
  real head change still uses the stale-head project-changed message. Both strings were added to
  `Sources/CamStudio/Resources/Localizable.xcstrings`.
  **Regression test:** `SceneShotEntryTests/identicalSceneReacceptKeepsAcceptedCutAndShowsLocalizedNoChange`
  drives the shipping entry and `SceneShotView` twice against a real `StudioDocument` (first acceptance commits
  a revision; second identical draft produces the no-change outcome), asserting the accepted head, revision
  count, active episode, shot visual and render digest are unchanged, the candidate is discarded with no
  pending controls, `session.sceneStatus == .noChange`, exact EN/VI visible card/accessibility labels land in
  `failureCard`, and the EN/VI announcement strings match. `swift build` and the full `swift test` passed on
  the final tree. The earlier QA pending tests alternate revised/draft candidates, so they remain valid
  evidence from the matrix run; this test now covers the identical re-accept path.

### Evidence index (full run)

- `run-2026-12-19/<cell>/`: per-step AX trees, `*.axids.json`, `99-summary.json`, `calls.log` (fixture receipt
  with accepted head/cancel lines), `05-motion.json`, and downscaled JPEG previews under `previews/`.
- `run-2026-12-19/keyboard-EN-Dark-large/`: keyboard pass summary (`99-summary.json` includes focus
  sequences, pending focus, undo/redo AX text, receipt), state snapshots/AX ids and previews.
- Original full-resolution PNG captures used by the runner were retained under `/tmp/cs-t084-matrix/` during
  the run; committed previews are 800px JPEG conversions for repo size.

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
