# 002 Scene DSL review 10

Reviewed `main` at `ccff0dc` for `4a8899c`, `f4f19e7` (including its implementation in `d4d38e5`), `6db7306`,
`d2b6ca3`, `ccff0dc`, `d18edc8`, and `1f79047`. The findings use repository fixtures, source traces, and
documented platform behavior. No live provider calls or app launches.

## Findings

1. **High — A pre-existing hard-linked destination is accepted as a native save handoff** (`4a8899c`).
   `StudioDocument.Writer` opts into the exception for every native write. A populated destination qualifies
   by paired file layout, token, and history alone. The existing writer test supplies a pair created entirely
   by the fixture, and both that fixture and its separate-directory variant are accepted and replaced. A
   leftover pair made while the base still had the expected token has the same proof. The stale-token and
   history regressions cover changed tokens and rewritten history, respectively. Add a fixture with a
   pre-existing pair that shares the current token and require refusal before replacement.
   [Writer](../../../Sources/CamStudio/StudioDocument.swift#L150), [handoff
   admission](../../../Sources/CamStudio/ProjectPackageIO.swift#L166), [writer
   test](../../../Tests/CamStudioTests/PackageIOTests.swift#L631)

   **Fixed in the coordinated native save witness change.** The file presenter records the live package
   while it is still singly linked. The snapshot carries a one-use ticket for that coordination. The writer
   verifies the live directory, file identities, two-link pairing, token, and history before replacement.
   Fixtures refuse a pre-existing pair and an expired ticket, and accept a new pair created during the
   witnessed coordination. On macOS 27.0.1, the native document fixture persisted the File > Save action,
   Save As to a new package, and timer-driven autosave. Save As left the original token intact. The fixture
   used a one-second autosave delay.

2. **High — Preview publication can report success for bytes other than the staged PNG** (`f4f19e7`). `stage`
   verifies, flushes, and closes the stage, then returns only its name. `publishPNG` passes that name to
   `renameatx_np` without binding it to the verified file. `RENAME_EXCL` protects the destination name. A
   fixture with an absent `preview.png`, staged bytes `A`, and a different regular file containing `B` at the
   stage name when publication begins would return success for `B`. The current race test covers a competing
   destination. The required invariant is that success publishes the verified stage and that failure cleanup
   only removes the writer's own stage. [Stage](../../../Sources/StudioCLI/CLIPath.swift#L264),
   [publication](../../../Sources/StudioCLI/CLIPath.swift#L85), [race
   test](../../../Tests/StudioCLITests/CLIPathTests.swift#L217)

   Fixed in 4f6a35c: `stage` keeps the verified descriptor open, records its identity, and
   publication rechecks that identity before and after `renameatx_np`; cleanup unlinks a stage name
   only while it still matches the writer's inode. Regressions cover a stage replaced before
   publication (foreign file preserved, destination absent) and between the final check and rename
   (publication fails without deleting the foreign file).

3. **High — Moving the output parent can put a preview inside a package** (`f4f19e7`). `publishPNG` checks the
   parent's physical path once, then stages and publishes using the pinned directory descriptor.
   `verifyParentChain` checks the supplied path separately from rename. If the same parent directory moves
   from `out/` to `Saved.camstudio/out/` after the last check, the descriptor remains valid. Publication would
   write inside the package and return the old path. A move between the initial check and staging can also put
   the temporary write inside the package, even when the later check refuses publication. The existing
   ancestor test only checks refusal when the parent moves before the final check and after staging.
   [Publication](../../../Sources/StudioCLI/CLIPath.swift#L69), [parent
   check](../../../Sources/StudioCLI/CLIPath.swift#L167), [ancestor
   test](../../../Tests/StudioCLITests/CLIPathTests.swift#L242)

   Fixed in 4f6a35c: `publishPNG` checks the physical parent is outside any package before staging,
   immediately after staging, before rename, and after rename, publishes through the pinned parent
   descriptor, rechecks the parent chain and staged inode after rename, and removes only its own
   published inode when a post-rename check fails. Regressions move the parent into a package before
   staging and after the final check, and swap the parent path before rename; all leave the
   package and parent directories empty.

4. **High — Read-only `context` can trigger a native save and disclose the previously unsaved edit**
   (`d18edc8`, FR-002). `ContextCommand.context` reaches `ProjectPackageReader.read` through
   `SceneProjectContext.read`. The shared reader uses default coordination options. Foundation asks the
   relevant presenter to save unsaved changes when `.withoutChanges` is absent. AppKit's document presenter
   uses autosave for this callback. The failing input is a package with saved product name `Saved` and open,
   unsaved name `Draft`, where autosave succeeds. The read can advance the on-disk token and expose `Draft`.
   Cover this with a fixture presenter that records save requests and a test that asserts the old witness and
   bytes survive `context`. [Context command](../../../Sources/StudioCLI/ContextCommand.swift#L25), [shared
   reader](../../../Sources/StudioProject/ProjectPackageReader.swift#L111), [Foundation reading
   options](https://developer.apple.com/documentation/foundation/nsfilecoordinator/readingoptions/withoutchanges?changes=latest_major),
   [AppKit document autosave
   callback](https://developer.apple.com/documentation/appkit/nsdocument/willnotpresenterror%28_%3A%29?changes=__3)

   **Fixed in the saved-package reader.** Reads use `.withoutChanges`. A dirty-presenter regression checks
   that `context` returns the saved product name and token, makes zero save requests, and preserves the bytes.

5. **High — The package read is detached from the directory whose identity was checked** (`d18edc8`, FR-002).
   `withValidatedPackage` opens the supplied path without following links and passes a reconstructed URL to
   the body. The shared reader opens the coordinated URL afresh. Its root open applies `O_NOFOLLOW` to the
   last component of a multi-component pathname. The CLI compares the original descriptor with the pathname
   after the read. In a controlled fixture, the first and last path checks can both observe package `A` while
   the coordinated read opens a different valid package `B`. `context` would return `B`'s text and witness.
   The identity assertion belongs on the descriptor that supplies the bytes, inside the coordinated read.
   [Path admission](../../../Sources/StudioCLI/ContextCommand.swift#L108), [shared
   reader](../../../Sources/StudioProject/ProjectPackageReader.swift#L111), [root
   open](../../../Sources/StudioProject/ProjectPackageReader.swift#L362)

   **Fixed in the saved-package reader.** CLI callers keep the admitted directory open. The shared reader
   opens the coordinated URL with no symlinks, checks that descriptor's identity, and reads through that same
   descriptor. The regression supplies two valid packages and checks that the reader refuses the mismatch.

6. **Medium — `context` can wait beyond its 30-second deadline** (`d18edc8`, CLI limits).
   `withValidatedPackage` checks the clock on either side of the body. The shared reader can wait
   synchronously in `NSFileCoordinator` for a presenter or coordinated writer, without a deadline or
   cancellation path at that wait. A fixture presenting a valid saved package and holding coordinated access
   past an injected 100 ms budget can only produce `deadlineExceeded` after the hold ends. If coordination
   never completes, no envelope is emitted. Test elapsed time with a presenter holding access past the command
   deadline. [Clock checks](../../../Sources/StudioCLI/ContextCommand.swift#L130), [shared
   reader](../../../Sources/StudioProject/ProjectPackageReader.swift#L111), [Foundation coordinated read
   behavior](https://developer.apple.com/documentation/foundation/nsfilecoordinator/coordinatereadingitematurl%3Aoptions%3Aerror%3Abyaccessor%3A?changes=la_1_1_8_9_8&language=objc)

7. **Medium — A validated candidate can be linted using a different saved target** (`6db7306`).
   `SceneCandidate.validate(_:in:)` drops the target when it delegates. `findings(in:)` takes any context and
   uses that context's text and media while the original passing validation remains attached to the candidate.
   In the existing two-episode fixture, a text node referencing `secondLineID` passes validation for episode
   two. Passing the episode-one target to `findings(in:)` returns ordinary findings even though validation
   under that target rejects the same node with `badReference`. Cover cross-episode lint and same-episode lint
   with a different save witness. [Candidate data
   model](../../003-agent-cli-scenes/data-model.md#candidate-preview-and-acceptance), [candidate
   API](../../../Sources/StudioProject/SceneCandidate.swift#L46), [two-episode
   fixture](../../../Tests/StudioProjectTests/SceneCandidateTests.swift#L240)

8. **Medium — Completion failure still tells users that provider ownership is blocked** (`d2b6ca3`,
   `ccff0dc`). A review request with a cleaned-up provider and a missing terminal completion reaches
   `ReviewSession.status` as `.failure(.unknownCompletion)`. The shared `ProviderFailure.displayLabel` says
   requests remain blocked while provider admission is clear. Qualification and character controls also reuse
   this label. Cover `.unknownCompletion` and `.ownershipUncertain` at the shared English and Vietnamese
   display boundary. [Review state](../../../Sources/CamStudio/ReviewSession.swift#L313), [shared
   label](../../../Sources/CamStudio/ReviewProviderControls.swift#L133)

9. **Medium — Pi mistakes digits in a transport diagnostic for HTTP status** (`d2b6ca3`). `PiProfile.reply`
   now classifies nonzero settled errors using the existing substring checks for `429` and `401`. A settled
   exit-1 assistant error with `errorMessage: "Connection closed after 1429 ms"` becomes `.quotaBlocked`.
   `"Connection closed after 1401 ms"` becomes `.signInNeeded`. Both describe generic transport errors and
   should produce `.providerUnavailable`. Add non-status numeric diagnostics to the positive 429/401 fixtures.
   [Pi classification](../../../Sources/StudioProviders/PiProfile.swift#L188)

10. **Low — A terminal `/.` is silently stripped from file paths** (`f4f19e7`). `CLIPath.parse` removes every
    dot component before choosing the leaf. With a regular `candidate.json`, `readInput("candidate.json/.")`
    reads its bytes even though the supplied path requires a directory. With an absent `preview.png`,
    `publishPNG` given `preview.png/.` creates `preview.png`. Refuse terminal dot paths for file arguments and
    keep the normal semantics of interior `./` components. [Path
    parser](../../../Sources/StudioCLI/CLIPath.swift#L112)

   Fixed in 4f6a35c: `CLIPath.parse` refuses any path whose final raw component is `.` while still
   dropping interior `.` components. A regression confirms `candidate.json/.` and `preview.png/.`
   are refused and an interior `./` component still works.

## Verification

Foreground `swift build` passed at `ccff0dc`. The first full `swift test` run failed the 1,500 ms assertion in
`timeoutContinuesWithNextPrompt()`. The application test process then stopped making progress. A process
sample showed multiple workers waiting in AVFoundation from `PortraitMovie.FrameReader.next()`, so I terminated
that test process. The full foreground `swift test --no-parallel` rerun completed with exit 1. Six test targets
passed. In `CamStudioTests`, the same trial fixture missed its fast-success and total-call expectations and
reported a missing `calls` file. Those were the only three issues in the serial run. [Trial assertion at the
reviewed revision](https://github.com/vdqvinh2004/cam-studio/blob/ccff0dc/Tests/CamStudioTests/SceneTrialTests.swift#L710)

After rebasing the report onto `32c0641`, which updated the timing fixture, the foreground command
`swift test --no-parallel --filter timeoutContinuesWithNextPrompt` passed that test. The full runs above
refer to `ccff0dc`.

All eight native handoff fixtures passed on the first run, including stale token, rewritten history, a third
link, different inodes, symlink, and extra file cases. The preview frame suite also passed. Frame selection
and renderer time both use `count - 1`. Canonical scene bytes and digest matched across the existing
formatting variants.

The follow-up for findings 1, 4, and 5 passed foreground `swift build` and the full `swift test --no-parallel`
run after rebasing onto `c0ce0bf`. No live provider calls were used in the fix verification.
