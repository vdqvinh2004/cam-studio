# T003 — Coordinated publication and the final grant gate

**Historical:** This spike and [T002](R-03-reload.md) informed [owner decision 12](../../../docs/research/DECISIONS.md). The independent publication seam described here is retired for 003. The app now applies the scene directly and uses its normal save; do not apply this patch to production.

**Result (2026-12-19): pass for the package writer seam.** Two participating `NSFileCoordinator` writers using the same saved base published exactly one child. Revoking the test permit before the final gate prevented the swap. Revoking after the swap neither waited for disk flush nor undid the commit. The existing `beforePublish` callback alone did **not** enforce that ordering.

## Fixture and results

Local Apple Silicon macOS 27.0.1 (26A434), APFS; source baseline [`9140b2a`](https://github.com/vdqvinh2004/cam-studio/commit/9140b2ad59960cafae1d626c6383e69c8133d744). A disposable checkout applied the [fixture patch](R-03-publication-fixture.patch), which adds a process-local fake redeemed permit and tests around the actual `ProjectPackageIO.save` → `saveCoordinated` → `renameatx_np` path. The package contains a synthetic photo and immutable history; the competing candidates extend it independently. The fixture does real disk I/O and `F_FULLFSYNC` except at injected faults. It is not applied to app sources on main.

| Case | Observed result |
|---|---|
| Old `beforePublish` only (negative control) | The callback confirmed the original manifest then revoked the permit. The writer still swapped and the new package reopened. The hook runs before disk/history revalidation and cannot authorize the later syscall. |
| Revocation before final gate | Same ordering, with the gate; the save threw `notLive`. Original manifest bytes, history and media remained intact; no staging sibling remained. |
| Independent coordinated callers, same `saveToken` | First writer paused after staging while the second started its attempt on the same URL. Second reached staging only with the first writer's head already visible, got `saveConflict`, and never entered its final gate. Reopen found exactly one child revision, the winner's save token and unchanged media. |
| Revocation during post-rename parent flush | The new head was visible inside the parent sync hook; a separate queue finished its revocation attempt inside the sync hook and could not revoke the permit. Normal flush completed and the new package reopened. |
| Same phase, injected EIO at parent flush | `saveDurabilityUnconfirmed`; the complete new package and its fresh witness were visible. The swapped-out original remained a readable staging sibling. Revocation still could not undo it. |
| Injected pre-rename staged EIO (existing regression) | Ordinary `EIO`, unchanged original, no staging sibling. |
| Child killed during staging and after staging, before rename (existing exit test) | The old live path reopened both times; neither staged sibling was promoted. |

The focused run passed **5 test functions / 9 argument cases**. The three new test functions also passed five additional runs (15 function runs / 25 cases), with zero live agent or provider calls.

## Seam for T004/T017/T021

1. Use one shared writer under an explicit `.forReplacing` write accessor on the **live package URL**. Stage, validate, and flush staged data first. Recheck the expected physical package and project identity, head and save token under the accessor. Keep that coordination through swap and result classification. A replacement-directory write supplied by SwiftUI is not the same as a direct live-package swap.
2. Add a narrow synchronous admission at the existing `withDirectory`/`renameatx_np` boundary, **after** staging and the disk/history checks. Serialize the final check of live redeemed request, session/generation, current eligibility and deadline with revocation/edit/busy admission and the one rename. The same lock orders every revocation source; a Task cancellation check or a check-and-unlock callback is not enough. Mark the one-use attempt terminal even if the rename fails; do not refund the grant. Use the existing history and write-witness checks; do not replace them with the grant.
3. Release the short gate before post-rename `F_FULLFSYNC`, and never hold it during staging, rendering, coordination waits, async UI work or small-result delivery. A known pre-swap refusal/cancellation means no package mutation. After successful rename, revocation cannot roll back. Map a post-rename flush failure to `publicationUnconfirmed`, not ordinary `ioFailure` or cancellation. A lost result after redemption remains uncertain for the client; check saved state and require fresh user review for any later operation, never silently retry.

The permit deliberately models only the already-redeemed publication phase. These runs do **not** qualify the real broker/session/expiry checks, SwiftUI autosave or document dirty/busy wiring, external uncoordinated writers, lost socket delivery, supported-volume coverage or power-loss behavior. Keep T002 separate and exercise real app writer versus CLI-requested writer, app close/edit/busy transitions, and transport at the implementation join.

## Reproduce in a throwaway checkout

Save the patch's absolute path from the current checkout, then create a disposable worktree of `9140b2a`. Do not apply the fixture to an app being shipped.

```sh
git apply --check "$PATCH"
git apply "$PATCH"
swift test --filter 'PublicationGateSpikeTests|distinguishesSyncFailureBeforeAndAfterRename|killedWriterLeavesPreviousPackageReadableAndCanBeRetried'
```

Patch SHA-256: `c31581151ec00740dc5ae376eae9ae00d81ca163ac0b95f2c0ba4659decdafb4`.
