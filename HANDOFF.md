# T021/T025 checkpoint (Orca task_4548c80bcd12)

Spec: `specs/002-scene-dsl/tasks.md` T021 (renderer tests), T025 (base renderer), R-03 and R-06. Rebased on main containing T020 (`06c7df8`) and T057 (`189b0cd`).

This checkpoint adds T021 red tests for the base reference passes, ten raw-pixel/PNG repeats, nearest-neighbor expansion, primitive composition, the hard geometry caps, and the cooperative cancellation seam. `swift test --filter SceneRendererTests` failed as expected because `SceneRenderer` does not exist. No command is running. Live provider calls: 0.

Next: implement `SceneRenderer` and add the EN/VI layout and owner-golden test gates. The original Core references need T026–T028 features and some flat/motion paths exceed the published stroke cap; evidence is a static, test-only base projection, with legacy outline widths narrowed to the cap. Do not change Core fixtures or record goldens before owner approval. Production estimated cost gate/worker watchdog belongs to T041; this task supplies hard validation and node-boundary checkpoints, not an export entry point.
