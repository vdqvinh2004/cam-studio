# task_65abf8d9f5df — spec 003 T018 / T020

Follow `specs/003-agent-cli-scenes/tasks.md` T018 and T020 and `contracts/confirmation.md`. T021 is not in this dispatch.

- `df6dc0c`: shared codec, local transport, broker, CLI and focused fixtures; task boxes ticked. Prepared separately by the prior worker. Full test did not complete before failover.
- Takeover reviewed the broker's MainActor apply helper, codec, socket, CLI and contracts. Review found two remaining edge cases: a dirty Undo can restore the saved head while leaving unsaved history, and a CLI must not redeem when the initial broker grant is already followed by more data.
- Next: write red regressions for those cases, patch, test in foreground, then rebase and push tested changes to `main`. No command currently running in this worktree.
- Live provider calls: 0. No GUI app launches.
