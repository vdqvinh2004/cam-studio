# Handoff: task_240d66b449e5

- Scope: T085 and review-3 findings 5, 6, 7, 9, 10 in `specs/002-scene-dsl/evidence/review-3.md` at `d1e3e78`.
- Existing implementation: `1f30101` bundles the style catalog, removes the release-root environment override, checks resource provenance and Swift digests, and adds initial regressions. `sh scripts/test-release-scene-checks.sh` passes at that commit.
- Next: close remaining resource and exact digest gaps, strengthen the passing-catalog/default-release tests, then rebase on current origin/main and run `swift build` and full `swift test` in the foreground before pushing. No command is running.
- Decisions: tests use synthetic records only; no style gets a real release record without its live trial. Run the real release script against temporary fixture copies, not against an overridden trust root.
- Live provider calls: 0.
