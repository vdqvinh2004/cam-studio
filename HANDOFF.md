# HANDOFF

- Task: task_cf0d04383901 (dispatch ctx_e65cccac8830): 002 T064 scene-shot scoped-edit tests and T067 scoped-edit model extension for scene shots (FR-018).
- Done:
  - Added `Tests/StudioCoreTests/SceneScopedEditTests.swift` (T064): mixed four-shot cut with scene/productCard/photoMotion shots; `replaceScene` invalidates only target shot and visual downstream; preserved other shot renders, audio/captions/mix/music; stale base refused on scope and result validation; invalid/missing target and no-op refused; validateResult rejects tampering with other shots, target range/keyframes/palette, and editions; scene image nodes become shot photo dependencies only.
  - Extended `Sources/StudioCore/ScopedEdit.swift` (T067): `EditOperation.replaceScene(shotID:scene:)`, target/scope/result validation deriving camera keyframes from the new scene and preserving target range/palette/grade, and scene image asset dependencies in `ArtifactGraph.review`; existing gradeScene/changeNarrator behavior unchanged.
  - Added the matching `.replaceScene` branch in `Sources/StudioMedia/SelectiveRender.swift` to keep the Media switch exhaustive (renders replacement scene via ReviewExport.renderShot after T029; T068 can extend tests/rendering).
  - Ticked T064 and T067.
  - Targeted SceneScopedEditTests + ScopedEditTests passed (11 tests).
- Next: rebase onto latest origin/main, verify only our files changed, run full swift build + swift test foreground, remove HANDOFF, push main, send worker_done.
- Decisions: operation named `replaceScene(shotID:scene:)`; it accepts replacing any target shot's visual with a scene template, preserving palette/grade and deriving keyframes from scene camera; target renderAssetDigest left unconstrained like gradeScene.
- Open questions: none.
- Live provider calls: 0.
