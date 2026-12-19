# 002 Scene DSL review 9a

Reviewed the round-9 commits `19e6d57` (Pi scene route) and `6a3bd54` (provider
admission recovery) at `8732580`, including the connected app/qualification paths.
Three real defects are below. No source files were edited; only this evidence file
was added.

## Findings

1. **Medium — Pi settled provider errors become an ownership block instead of a
   provider failure.** `19e6d57` — `Sources/StudioProviders/PiProfile.swift:161–163,
   191–195`; connected `6a3bd54` — `Sources/CamStudio/ProviderAdmissionText.swift:10–13`,
   `Sources/CamStudio/SceneShotView.swift:466`.

   `PiProfile.reply` throws `.unknownCompletion` for a settled `stopReason:"error"`
   unless the message mentions 429/401-style text, and it checks `exitStatus == 0`
   before reaching the error classification at all. `ProviderFailure.unknownCompletion`
   is classified as an ownership block and mapped to `SceneFailure.blocked`, so a
   model/connection failure is shown as "Provider completion could not be verified.
   Requests remain blocked until ownership is resolved." even though
   `ProviderProcess` already released admission before `finish` runs. The newer
   adapters map unknown vendor errors to `.providerUnavailable` (see
   `ProviderTerminal.codex/claude/openCode`); Pi does not.

   Concrete failing input (the same transcript shape as
   `Tests/StudioProvidersTests/PiSceneTests.swift:152–165`):

   ```
   {"type":"session"}
   {"type":"agent_start"}
   {"type":"turn_start"}
   {"type":"message_end","message":{"role":"assistant","provider":"opencode-go","model":"deepseek-v4.1-flash","stopReason":"error","errorMessage":"Connection error.","content":[]}}
   {"type":"turn_end","message":{"role":"assistant","provider":"opencode-go","model":"deepseek-v4.1-flash","stopReason":"error","errorMessage":"Connection error.","content":[]},"toolResults":[]}
   {"type":"agent_end","messages":[{"role":"assistant","provider":"opencode-go","model":"deepseek-v4.1-flash","stopReason":"error","errorMessage":"Connection error.","content":[]}],"willRetry":false}
   {"type":"agent_settled","aborted":false}
   ```

   with exit status 0. `PiProfile.reply` returns `.failure(.unknownCompletion)`;
   `SceneShotModel` turns that into `.blocked`; the pane offers Check for Stuck
   Request, and clicking it against a released admission returns `.clear` ("No stuck
   request was found. Provider requests are not blocked."). The actual evidence
   describes a live network-denied Pi run ending in an assistant connection error, so
   this is the expected failure path. Similarly, if the same terminal 429/auth
   assistant error arrives with a non-zero exit status, line 161 discards the
   quota/sign-in classification and returns unknown completion. Map settled Pi errors
   to `.providerUnavailable` (after quota/sign-in checks), and do not let an error
   transcript become a `.blocked` ownership claim.

   Fixed in d2b6ca3: `PiProfile.reply` now classifies terminal assistant errors
   before the exit-status check, returning `.providerUnavailable` for generic errors
   and keeping `.quotaBlocked`/`.signInNeeded` on non-zero 429/auth replies;
   non-error non-zero exits still return `.unknownCompletion`, and Pi regressions
   cover connection errors and non-zero 429/401 transcripts.

2. **Medium — `SceneShotModel` maps every `.unknownCompletion` to an ownership block,
   including parser failures after admission was released.** `6a3bd54` —
   `Sources/CamStudio/ProviderAdmissionText.swift:10–13`,
   `Sources/CamStudio/SceneShotView.swift:461–468`; connected
   `Sources/StudioProviders/ProviderWire.swift:237,361` and
   `Sources/StudioProviders/ProviderProcess.swift:122–133`.

   `ProviderProcess` calls `admission.persistReleased()` after `stopAndReap` succeeds
   and then runs `finish` (the transcript parser). Codex/Claude/OpenCode parsers throw
   `.unknownCompletion` when stdout lacks their terminal event (for example Codex exits
   0 with empty stdout, `ProviderTerminal.codex` line 237), even though the child was
   reaped and the admission state is already `"R"`. `isOwnershipBlocked` nevertheless
   includes `.unknownCompletion`, so `SceneShotView` shows the ownership-block message
   and the Check for Stuck Request button, which then finds no block. The fix should
   distinguish an admission/cleanup uncertainty from an unparseable provider reply (or
   only show the ownership recovery UI when admission is actually blocked).

   Concrete failing input: run a Codex scene request whose child script writes no
   stdout and exits 0 (for example `exit 0` as the fake executable with valid consent
   and authorization). `ProviderProcess` reaps it and writes state `"R"`;
   `SceneAuthoring.parseScene` returns `.failure(.unknownCompletion)`;
   `SceneShotModel` records `.blocked`; the pane's reason says "Requests remain
   blocked until ownership is resolved" and its recovery says to check the old
   process, while `ProviderAdmission.check(storage:)` reports `.clear`.

   Fixed in d2b6ca3: cleanup/admission failures in `ProviderProcess` now return
   `.ownershipUncertain`, `ProviderFailure.isOwnershipBlocked` accepts only that
   failure, and `SceneShotModel` maps generic `.unknownCompletion` to `.failed`
   without the stuck-request UI; regressions cover cleanup uncertainty and generic
   unknown completion.

3. **Low — Settings keeps a stale `admissionRecovery` result across refreshes, so the
   result text can contradict the current admission state.** `6a3bd54` —
   `Sources/CamStudio/StudioProviderSettings.swift:43–51,54–66`,
   `Sources/CamStudio/ProviderRoutesPane.swift:63–81`.

   `checkForStuckRequest()` assigns `admissionRecovery = result` and updates
   `admission`, but `refresh()` updates only `admission`; it never clears or
   synchronizes `admissionRecovery`. The pane always renders `admissionRecovery`'s text
   below the current block when it exists.

   Concrete failing input: with a stale live owned record, click Check for Stuck
   Request while the old process is still alive. `admissionRecovery` becomes
   `.blocked(.liveProcess)` and the result text says the process is still running. Kill
   the old process and trigger "Check Local Installations"/`refresh()`: `admission`
   becomes `.blocked(.staleRecord)` while `admissionRecovery` remains
   `.blocked(.liveProcess)`. The pane now shows both "The previous provider request
   can be cleared. Select Check for Stuck Request to confirm." (because
   `.liveProcess != .staleRecord`) and the old result text "A provider process from the
   previous request is still running. Requests remain blocked." The reverse also
   happens after a successful recovery: "Stuck request cleared..." remains displayed
   when a later request blocks. Clear `admissionRecovery` when refreshing/replacing the
   admission state, or render the result only for the check that produced it.

   Fixed in d2b6ca3: `StudioProviderSettings.refresh()` clears `admissionRecovery`;
   regressions cover a stale live-process result after refresh to `.staleRecord` or
   `.legacyState` and a prior recovered result clearing when a later request blocks.

## Verification

- **`19e6d57` (Pi scene route):** Traced the Pi path through
  `ProviderDetection.locate`/`status`, `ProviderRoute` (`.pi,.scene` only),
  `ProviderQualification` (`runtimeSHA256` plus model/schema binding and
  `piSceneDigest`), `NativeCLIProfile` launch, `ProviderProcess` runtime guard, and
  `SceneAuthoring` parsing. The sandbox denies process fork/exec except the signed
  arm64 Node binary, restricts read/write to scratch plus the reviewed bundle,
  package manifest, credential read and credential-lock path, passes a minimal
  environment with no inherited `NODE_OPTIONS`, writes `settings.json` with retry and
  compaction disabled, and links only `auth.json`. The installed Pi 1.10.0 catalog
  contains the exact `opencode-go/deepseek-v4.1-flash` model, and the parser checks
  both assistant provider/model and terminal events; the reviewed bundle/node digests
  are bound into `ProviderCLIIdentity`/qualification records and rechecked on use.
  Finding 1 is the only defect found in this route's code; the local baseline
  hashes/settings/qualification tests pass. No live provider call or app launch was
  made.
- **`6a3bd54` (admission recovery):** Checked the `CSR2` record offsets/checksum,
  pending/owned/unidentified encodings, `Admission` open/lock/flock/unlock paths,
  `.owned` `startTime(pgid)` plus `kill(-pgid, 0)` PID-reuse proof, legacy/unreadable
  boot-session gating, and scratch cleanup (no-follow directory walk, uid/device and
  file checks, fsync of parent). The new recovery tests and process contract tests
  pass, and the state machine is fail-closed on missing/corrupt/reused evidence. The
  two defects above are in the app-facing error mapping and recovery-result state;
  the record/proof implementation itself had no separate defect found.
- **Build and tests:** Foreground `swift build` exited 0. Foreground full `swift test`
  exited 0. No live calls, no app launch, no source edits; this commit contains only
  this evidence file.
