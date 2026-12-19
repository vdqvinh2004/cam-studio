# Round 10 save and context fixes

- Task `task_9722f76b8b87`. Fix findings 1, 4, and 5 in `specs/002-scene-dsl/evidence/review-10.md`. Keep native save and the existing package checks. Follow feature 003 FR-002 and the local package IO contract.
- Commit `b79d77f` implements `.withoutChanges` and binding the coordinated read to the already admitted directory. The dirty presenter regression failed before the change and passed afterward. Reader, context, and preview fixtures passed in focused runs.
- This checkpoint connects T012 to the checked read and implements the native handoff ticket. The disposable probe proved the presenter can observe singly linked files at `relinquishPresentedItem(toWriter:)`, before AppKit creates the pair and SwiftUI takes its snapshot. The writer fixture passed with pre-existing and expired cases.
- Next, finish shipping app Cmd-S, autosave, and Save As verification on the temporary package, and run the foreground build and full suite from the rebased branch. Review the final diff, remove this handoff and squash before publishing main.
- Native fixtures at `/private/tmp/camstudio-r10-native.Uphd5KyH`. Only synthetic documents targeted. No live provider calls used.
