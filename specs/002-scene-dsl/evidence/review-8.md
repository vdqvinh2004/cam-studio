# 002 Scene DSL review 8

Reviewed the round-7 fixes at `8d9ee4d`: `3a67dea` (7a finding 4), `ed10587` (7a finding 1),
`3dcc314` (7a findings 5 and 6), `a15f196` (7b finding 4), and `ac1fbf6` (7b findings 1, 2, 3, and 5)
against the recorded counterexamples and connected code. One real regression is below. No source files
were edited; only this evidence file was added.

## Findings

1. **Low/Medium — Every supported save again pays an unconditional pre-staging parent `F_FULLFSYNC` barrier, and the inode-order test was changed to accept it.** `3dcc314` — `Sources/CamStudio/ProjectPackageIO.swift:306–312`, `Tests/CamStudioTests/PackageIOTests.swift:264–315,319–352`.

   `saveCoordinated` now flushes the destination parent inode with `F_FULLFSYNC` immediately after computing
   `parent`, before creating staging, before checking cancellation again, and before learning whether the save
   will even pass the later token/conflict checks. This is the exact unconditional extra barrier review 7a
   finding 6 asked to avoid: "avoid replacing the deleted redundant APFS barrier with an unconditional extra
   barrier on every supported save." `ac635b5` had removed this whole-volume flush from every save for that
   reason; `3dcc314` restores it unconditionally, not conditionally per volume or on first use.

   Concrete failing input: save `packageWithPhoto()` (or any package) to a new `Photo.camstudio` URL in a
   supported local APFS directory with an injected `sync` spy that records `(inode, F_FULLFSYNC)` and succeeds.
   Observed order at HEAD: parent inode once **before staging exists** (the restored probe), then every staged
   file/directory, then parent inode again after `renameatx_np` — parent flushed twice, `stagedCount + 2` total
   `F_FULLFSYNC` calls. Expected under 7a finding 6: for a supported save, staged entries once and the parent
   once after publication (`stagedCount + 1` total); any capability check must not add an unconditional
   whole-volume flush to every supported save. The same extra barrier also runs on a stale-token save that will
   later fail `.saveConflict`, or when cancellation was set during the final validation step before the probe
   (the next `Task.checkCancellation()` is only at line 312, after the flush).

   The tests now mask this rather than catch it. `flushesEveryStagedEntryBeforeRenameAndParentAfter` adds
   `parentProbeCount` and returns from the first parent sync without appending it to `flushed`, then asserts
   `parentProbeCount == 1` inside `beforePublish`; `distinguishesSyncFailureBeforeAndAfterRename` now expects
   `parentSyncs == 2` after publication (and `1` before publication, which is the probe). Review 7a's
   verification explicitly relied on that inode-order test to detect reintroducing the early parent barrier.
   Keep the parent-only refusal before staging, but obtain it without a whole-volume flush on every supported
   save (for example, cache/probe capability per volume or query it once), and restore the test to assert that a
   supported save has no pre-staging parent sync.

   Fixed in 00e622e: the destination parent `F_FULLFSYNC` capability is probed once per volume using `statfs f_fsid` with a process-local thread-safe cache, so supported volumes skip later probes, refused volumes fail before staging, and cancellation is checked before the probe; the inode-order test again asserts no pre-staging parent sync on a supported save.

## Verification

- **`3a67dea` (7a finding 4):** `ProjectPackage.validate`, `PackageGraph.validate`, and `validateCanon` default
  `checkingCancellation` to `false`; `saveCoordinated` passes `true` for both validations and staging `scan` still
  checks cancellation because `sync` is non-nil only on the write path. `StudioDocument.Reader.read` rethrows
  `CancellationError` before the catch-all. The saved empty-package reader regression passes. Edge checked: a
  package containing an MP4 shotRender still hits the pre-existing `Task.checkCancellation()` in
  `MediaAdmission.inspectShotMovie`, which rethrows `CancellationError`; the reader now propagates that as
  cancellation instead of mapping it to `.invalidLayout`, which is the alternative allowed by 7a finding 4. No
  defect found.
- **`ed10587` (7a finding 1):** `CanonRevision.continuing(with:in:)` now passes
  `requirePairedScriptLines: episode.hasSceneShot`. Legacy package open and re-save (`ProjectPackage.validate`),
  readiness (`ReviewExportCommands`), and selective render/export remain relaxed. The New Episode button and
  `ReviewWorkspace.saveBrief` only admit empty drafts; the preplanned `SeriesStore.startEpisodeTwo(_:)` path goes
  through `continuing` and rejects the mismatched VI line UUID/factID with `CutPlanError.invalidEditions`. The
  added regression covers the reported input. No defect found.
- **`3dcc314` (7a findings 5 and 6):** `ENOTTY` is classified as `unsupportedSaveVolume`; `EIO` remains a distinct
  `POSIXError(.EIO)`, and no weaker flush fallback was added. The parent-only `ENOTSUP` regression is refused
  before staging or swap, as 7a finding 6 required. The separate regression above covers the unconditional
  barrier. EINVAL note: the cited XNU tuple (`ENOTTY`, `ENOTSUP`, `EINVAL`) is for promoting `F_BARRIERFSYNC` to
  `F_FULLFSYNC`, not for a direct `F_FULLFSYNC` call, so the classifier is somewhat broader than the citation;
  however EINVAL is still a refusal before publication, `EIO` stays distinct, and I found no supported-volume
  input where treating direct EINVAL as unsupported changes a previously successful save, so it is not reported
  as a separate defect. Staged unsupported and staged `EIO` behavior matches the tests.
- **`a15f196` (7b finding 4):** `ProjectPackage.sceneShotIssues` now runs export-mode validation only after
  stored-report and draft validation pass, recording `.unclearedScenePhoto` solely for the export rights
  difference. Both `ReviewExportController.readiness(in:workspace:)` and the static `readiness(for:...)` return
  `.blocked(.unclearedScenePhoto(scene:))` with the scene index, reason, and recovery; `ReviewWorkspace.exportRequest`
  returns nil; Preview and Export both refuse before creating output; `SceneShotEntry.acceptedScene` preserves the
  otherwise valid scene picture; package open/re-save and draft validation are unchanged. The bilingual saved
  package regression passes. No defect found.
- **`ac1fbf6` (7b findings 1, 2, 3 and 5):** Acceptance outcome is settled inside the document commit accessor
  before the job's defer clears `sceneTask`; `cancelSceneGeneration` is a no-op once `sceneAcceptance.finish` is
  nil, and `SceneShotModel.finishAcceptance` clears `acceptanceTicket` before any late callback, so a same-turn
  Cancel cannot overwrite a committed result and the pane shows the new image. A document-scoped
  `isAcceptingScene` lease is acquired before the task and released in its defer; Add Scene Shot (toolbar, menu,
  entry methods, `canAddShot`) and approval (sheet guard and entry guard) stay closed through drain, and a queued
  second approval is cancelled with zero calls. Cancellation clears the candidate and findings for both first and
  prior scenes. Pending state shows the localized progress label and AX identifier, hides the empty-state text,
  renames the cancel action, and posts the announcement; hosted AX tests cover pending and cancelled trees and the
  restoration callback. No source defect found. Native keyboard/VoiceOver focus outcomes remain with T084 and were
  not verified here because this task forbids launching the app.

## Build and tests

- Foreground `swift build`: exit 0.
- Foreground full `swift test`: exit 0; 454 tests in 59 suites passed (73 provider/5 suites, 126 media/20, 1
  loudness/0, 93 core/8, 161 app/26), including configured skips.
- No app launch, no live provider calls, no source edits; commit contains only this file.
