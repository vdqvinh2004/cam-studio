# T004 — Shared package reader, app-only writer

**Result:** Pass after [owner decision 12](../../../docs/research/DECISIONS.md). T002/T003 are historical and do not gate this read-only extraction.

- `StudioProject` owns the existing bounded coordinated read, package/scene validation, legacy validation restoration and shared layout helpers. `CamStudio` alone links its package write extension: staging, history/witness checks, atomic replacement, `F_FULLFSYNC` and localized save errors. The package format and native document path are unchanged.
- `swift build --product StudioCLI` passed. Demangled symbol inspection showed `ProjectPackageReader.read(from:)` linked into `StudioCLI`, with no app `save`/`saveCoordinated`, `renameatx_np` or `fclonefileat` symbols. `CamStudio` still links the writer. The CLI shell exits 2 with no stdout; T005 and later tasks own command dispatch and supported output.
- The reader-only target tests a valid snapshot and unknown-member refusal without importing the app. The app retains the package save/crash, scene round-trip and legacy compatibility tests. The focused run passed 37 test functions; foreground `swift build` and full `swift test` passed (482 reported test functions). The full run also exercised native error-description bridging in both languages. No live provider calls.

This qualifies the extraction, not the broker, native Save/autosave in the shipping UI, or signed distribution. The release gate must verify app apply, Undo/Redo and saved state before enabling `scene accept`.
