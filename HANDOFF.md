# task_ffec7453f336 — scene package compatibility correction before D

Step A `08c2696` is on main; D is parked on its own branch at `f8cb7d3` (caller migrated, its tests need updating). No live calls. Per coordinator restore the existing object representation for `SceneV1` in episode files, keep the direct scene scanner, and preflight untrusted episode bytes before Codable for duplicates/depth/number syntax and scene limits.

Compatibility implementation and focused scene ingress/package tests passed, including the reported moved-package test and newly mutated on-disk scene objects. Next: checkpoint, foreground swift build and full offline swift test, publish the correction independently of D, then rebase the parked D and finish its caller tests and full suite.
