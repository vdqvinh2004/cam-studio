# R-03 decision: in-process deadlines, no killable render helper (T002)

**Decision**: Draw in process on a cancellable worker with cooperative cancel between nodes, a pre-draw cost gate and
tightened caps. **Do not build the render helper.** T042 (helper) is therefore "not needed per R-03" and can be closed
with that note when its turn comes (the dispatch called it T044; in `tasks.md` the helper task is T042). Numbers are in
[R-03-worst-node.md](R-03-worst-node.md): Apple M5, 16 GB, machine busy (load average 8.5-11), no slower Mac tested.

## Why a helper is not needed

1. The unbounded node was a cap problem, not an architecture problem. The only nodes over 1 s were a 256-command stroked
   path (0.5-1.4 s) and 2,000 large particles (up to 4 s). A 64-command path costs 50 ms and 2,000 particles at size 0.05 cost 58 ms.
2. The DSL has no blur, shadow, dash or user filter, so no node has open-ended cost once the caps and the gate apply.
3. Cancel overshoot is one node: a 0.5 s budget stopped a heavy scene at 0.58 s. With the new caps the worst legal node is
   about 0.1-0.35 s on this Mac, so an abandoned worker finishes its current node almost at once.
4. A helper adds a signed child, IPC, pinned launch contract and a second failure mode. That is not justified while a measured bound exists.

## Changes to the plan (to apply in the named tasks; not applied here)

| Item | Current | Decision | Applies in |
|---|---|---|---|
| Path commands per path | 256 | **64** (stroked 64 cmds = 50 ms; 128 = 151-470 ms; 256 = 1.3 s) | T012 (values and limits), T014 (validator), `contracts/scene-schema.md` |
| Particle `size` | unbounded (0.5 of width allowed) | **at most 0.08 of width**; keep count 2,000 | same |
| Per-node cost estimate | none | refuse any node whose estimate exceeds **250 ms** (reference Mac); leaves 4x for slower Macs within the 1 s allowance | T015 |
| Per-frame cost estimate | none | refuse scenes whose estimate x 1.5 exceeds **400 ms**: 150 frames then fit the 60 s export in SC-004 | T015 |
| Cost model | none | first fit in R-03-worst-node.md section 4; T015 must test estimate >= measured on the sweep set at the 1.5x factor | T015 |
| Per-node allowance | 1 s | keep 1 s (watchdog check between nodes) | T041 |
| Per-frame allowance | 5 s | keep as a hard stop but note it is 12x the gate; set hard stop to **2 s** | T041 |
| Poly points, grid, effects, node count, point total | unchanged | unchanged; the whole-frame gate handles 400-node and 8,000-point worst cases (4-12 s) | T015 |

## Cancel and watchdog design (T041)

- Run each frame on a worker task; check a cancel flag and the elapsed time before every node and effect; on expiry stop, discard the image, return `deadlineExceeded(node)`.
- The caller waits with its own timeout and abandons the worker; the worker's residual CPU is at most one node.
- Run a periodic main-thread latency probe in the deadline test (T038). A test cannot build a legal slow node any more, so use an injected slow draw closure plus gate-rejection tests for the legal worst scenes (A, D, F, H, L).

## Resolved (coordinator, 2026-12-18)

The per-shot hard draw limit is now **90 s**; SC-004's 60 s export time stays the typical-case target, not a cap. Recorded in `spec.md` (FR-005, SC-004, clarification), `plan.md` and `contracts/render-and-integration.md` (and `contracts/scene-schema.md`). The text below is the original analysis.

## Open issue for owners (not fixed here)

The spec allows **30 s per shot** for drawing, but a 5 s shot is 150 frames and the measured per-frame base is 80-130 ms, so 150 frames
cost 12-20 s before any scene content; SC-004 allows 60 s for a 5 s export. The two numbers disagree. Options: raise the per-shot allowance to
about 90 s (keeps the 400 ms frame gate), or cache the static layers once per shot and only redraw animated nodes and the camera (a Media design
change). Recommend the allowance change now and the cache as a later optimisation. `spec.md` FR-005 and plan text need the owner's choice; I did not edit them.

## When to reopen this decision

Build the helper only if any of these occurs: a measured legal node over 1 s on an M1-class Mac after the cost gate, a new node type with
unbounded cost (blur, shadow, dashes, user filters), or a worker that cannot be abandoned cleanly in the T038 test.

## Not verified

M1-class timing (the x4 margin is a guess), idle-machine timing, other geometry families, real main-thread responsiveness.
