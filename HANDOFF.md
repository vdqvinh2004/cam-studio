# HANDOFF — PortraitMovie reader hang

Task: `task_3cc58c3d518f` (Orca worker, dispatch `ctx_84414d6c65fa`).
Spec/task: full `swift test` under heavy load hung >14 min in `ReviewSession.confirmEdit -> SelectiveRender.apply -> ReviewExport.renderShot -> PortraitMovie.check -> FrameReader.next -> copyNextSampleBuffer -> FigSemaphoreWaitRelative`. Fix so a sample read can never block forever (status checks, finished writer, bounded wait/cancellation, clear error), reproduce deterministically, keep export/golden byte-identical, run foreground `swift build` + full `swift test`, rebase, push main. No live calls.

## Done
- Root cause: `PortraitMovie.FrameReader.next()` awaited `AVAssetReaderOutput.Provider.next()` with no reader status check and no deadline/cancellation; AVFoundation's blocking `copyNextSampleBuffer` can stall indefinitely under concurrent media load, and task cancellation cannot interrupt it. Reader also ran the blocking wait on the Swift cooperative pool.
- `Sources/StudioMedia/PortraitMovie.swift`:
  - `FrameReader` now uses a dedicated serial `DispatchQueue`, `reader.add(output)` + `try reader.start()`, verifies `reader.status == .reading` at start, and checks `.completed`/`.reading` status around samples and EOF.
  - Added `PortraitMovie.boundedRead(queue:stallTimeout:cancel:read:)` with a `ReadGate` continuation and detached deadline watchdog (`readStallTimeout = .seconds(30)`): timeout fails with `ReviewExport.Issue.decodeFailed`, cancellation fails with `CancellationError`, and both call `reader.cancelReading()` without blocking cooperative threads.
  - `PortraitMovie.check(..., stallTimeout:)` uses the bounded reader (defaults to production timeout).
  - Writer already awaits `finishWriting()` and requires `.completed` before returning, so `check` never opens a still-open file.
- `Tests/StudioMediaTests/PortraitMovieReaderTests.swift`: 3 deterministic tests (stalled read deadline, cancellation of stalled read, corrupt movie fails fast with `decodeFailed`).
- `swift build` passes; new tests pass (including under current host load ~25).

## Next step
- Run full foreground `swift build` and `swift test` (machine load is high; allow time).
- Remove this `HANDOFF.md`, rebase onto `origin/main`, push to `main` as Conventional Commit with required attribution line, then send `worker_done`.

## Decisions / open questions
- Used existing `ReviewExport.Issue.decodeFailed` for stalled/unreadable reader instead of adding a new public enum case.
- Kept `MediaAdmission.inspectShotMovie` (synchronous package admission path) unchanged; reported stack is `PortraitMovie.check` and `FrameReader`.
- Live provider calls used: 0.
