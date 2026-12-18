# T057 checkpoint (Orca task_619af7d30c45)

Spec: `specs/002-scene-dsl/tasks.md` T057; FR-017 and OD-1. Source is original procedural paths for `host-v1`; no external art. T058 and T059 own the pose and expression catalogs; this step draws only `idle`/`neutral` and exposes composition helpers.

- `9795c8c`: first complete rig and articulation.
- This checkpoint: enabled base tests, added the pose/face seam check, added provenance and design notes, and inspected the three sample designs. Simplified the trousers-to-leg seam after that inspection.

Next (no command running): re-render all three sample PNGs and inspect the trousers update, run `swift build` and full foreground `swift test`, tick T057 and remove this handoff from the final commit. Live provider calls: 0.
