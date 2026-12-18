# Handoff: task_240d66b449e5 (review-3 T085 findings 5,6,7,9,10)

- Spec: `specs/002-scene-dsl/evidence/review-3.md` findings 5, 6, 7, 9, 10 (T085 release checks).
- Done (uncommitted before this WIP commit):
  - Finding 5: added `Sources/CamStudio/Resources/StyleReleases.json` (empty shipped record), added to Package.swift resources, added `StyleRelease.bundledURL` and bundle lookup Swift test.
  - Finding 6: removed `RELEASE_POLICY_ROOT` seam from `scripts/release.sh`; self-test exercises release.sh against a copied default root and confirms env override cannot bypass.
  - Finding 7: checker now scans all shipped resources under `Sources/**/Resources` with explicit non-art allowlist; added non-Scene resource failure/pass fixtures.
  - Finding 9: checker parses `SceneStyleRelease.swift` committed prompt digests and fails when prompt file/Swift constant/record drift; added fixture.
  - Finding 10: added default-root positive-path and refusal tests to `scripts/test-release-scene-checks.sh`.
- Self-test passes. Next: run `swift build` and full `swift test` foreground, rebase/push main, worker_done naming each finding and commit.
- Live provider calls used: 0.
