# task_65abf8d9f5df — spec 003 T018 / T020

Follow `specs/003-agent-cli-scenes/tasks.md` T018 and T020 and `contracts/confirmation.md`. T021 is not in this dispatch.

- `df6dc0c`: shared codec, local transport, broker, CLI and focused fixtures; task boxes ticked. Prepared separately by the prior worker. Full test did not complete before failover.
- Takeover reviewed the broker's MainActor apply helper, codec, socket, CLI and contracts. Review found two remaining edge cases: a dirty Undo can restore the saved head while leaving unsaved history, and a CLI must not redeem when the initial broker grant is already followed by more data.
- Both regressions failed as expected in `/tmp/cs-approval-red.ITvl9P` and passed after the fix in `/tmp/cs-approval-green.8DJD9b`. Added a positive save-witness check through the offline document writer. Broker now uses its original absolute review and grant deadlines while waiting.
- Next: checkpoint, rebase on current `origin/main`, then run foreground `swift build` and full `swift test` before pushing to `main`. No command currently running in this worktree.
- Remote checkpoint branch is `origin/vdqvinh2004/cs-003-T018-T020` (`efc5311`); the same-name `cs-r10` remote branch belongs to older work and was not overwritten.
- Live provider calls: 0. No GUI app launches.
