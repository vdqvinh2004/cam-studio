# R-08 compatibility: pre-002 reader vs scene shot (T006)

- Last pre-002 commit: `f34609a2402911b66a39f844c5d866dd996f93f0` (parent of `43e08c8`, the first 002 commit).
- Scratch checkout: detached git worktree at that SHA, removed after the run.
- Method: `ReviewFixture.makeProject` wrote a valid 001 package. Two episode shot files had `"template":"productCard"` / `"template":"photoMotion"` hand-edited to `"template":"scene"` (2 files edited). A scratch Swift Testing probe (not committed) then ran:
  1. `ProjectPackageIO.read(from:)` on the edited package.
  2. `JSONDecoder().decode(ShotVisual.self, ...)` on a hand-built `ShotVisual` JSON with template `scene`.
  3. A content snapshot of every package file before and after the read.

## Result: refused, no write

- Package reader: refused. Error: `DecodingError.dataCorrupted: Data was corrupted. Path: shots[0].visual.template. Debug description: Cannot initialize Template from invalid String value scene`.
- `ShotVisual` decode: refused. Error: `DecodingError.dataCorrupted: Data was corrupted. Path: template. Debug description: Cannot initialize Template from invalid String value scene`.
- Bytes unchanged by the read: true (content compared for every file).

## Caveat

The refusal is incidental. It comes from the `Template` raw-value enum failing to decode, not from an explicit format check. `Project.formatVersion` stayed at 1 and was not consulted. The refusal holds for `scene` as the pre-002 enum has no such case. No format-version bump is proposed for this check; if a later task needs an explicit refusal, add it then.
