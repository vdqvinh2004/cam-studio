# Render and integration contract

`StudioMedia` takes a validated `SceneV1`, the episode's resolved slots, admitted assets, approved characters,
a language edition and a frame index or time, and returns a pixel image or a typed issue. It never reads scene
data from the network or a path, and never executes anything from a scene.

## Rendering

- Canvas 1080x1920 sRGB. `lowres` scenes draw at the low size without smoothing and scale up by nearest neighbour.
- Draw order is node order; camera and node tracks are evaluated at shot-relative t; depth scales camera shift
  per node (parallax). Camera converts to the 001 frame-based `CameraKeyframe` values at acceptance.
- Text is drawn from the edition's slot text; fonts from an explicit list with a fallback that covers
  Vietnamese diacritics; line fitting uses real font metrics.
- Particles and noise use a seeded generator only. Effects come from the allow-list.
- Characters are drawn by the original procedural rig from the approved definition plus pose and expression.
- Determinism: same scene, same edition, same Mac and OS build give identical pixels (verified by repeated hash).

## Deadlines and cost

- Before drawing, the cost estimate (points x covered area plus effect weights) must be within budget; else
  `costOverBudget` and nothing is drawn.
- Allowances (hard limits): 1 s per node, 5 s per frame, 90 s per shot. The 90 s shot limit is a coordinator decision (2026-12-18): a 5 s shot is 150 frames and the measured per-frame base is 80-130 ms ([R-03](../evidence/R-03-worst-node.md)). The 60 s export time in SC-004 is the typical-case target, not a cap. Drawing runs on a cancellable worker; on expiry the
  result is discarded and the issue `deadlineExceeded(node)` is returned; the UI stays responsive.
- Core Graphics calls are not interruptible, so the caps must bound the worst legal node; this is measured
  (research R-03). A killable helper process is the fallback if measurement fails.

## Integration with feature 001

- `ShotRenderer` gains the scene branch; photo-motion and product-card shots are unchanged.
- A scene shot becomes accepted through the same scoped edit path: proposed scope shown, other shots' accepted
  media byte-identical, compare-and-commit against the base head, late or stale results dropped.
- Failure shows a distinct reason and keeps the last accepted picture, else the visible product-card fallback.
- Package: scenes and character facts are part of the snapshot; reopen needs no network or external path.
  A pre-002 build must refuse a scene package unmodified (test, research R-08).
- Characters: proposals enter canon as drafts; only the user's approval makes them usable; scenes cannot override traits.
- Style release: the app offers generation only for styles whose shipped release record passes OD-3.

## App behavior (document window)

Scene shot pane: preview with motion, findings list, candidate accept/discard/regenerate, call-count approval
sheet, character propose/approve in the series view. EN/VI strings complete; a text description of each scene
shot for VoiceOver (derived from node kinds and text slots, not model prose); keyboard paths for every action;
Light and Dark checked; failure, empty and cancelled states distinct.
