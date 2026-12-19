# Round 10 save and context fixes

- Task `task_9722f76b8b87`. Fix findings 1, 4, and 5 in `specs/002-scene-dsl/evidence/review-10.md`. Keep native save and the existing package checks. Follow feature 003 FR-002 and the local package IO contract.
- This checkpoint implements `.withoutChanges` and binding the coordinated read to the already admitted directory. The presenter regression failed before the change and passed afterward. Reader, context and preview fixtures passed in focused runs.
- Next, rebase onto the newly landed T012 command and connect it to the checked read. Check the disposable native probe receipt for whether the live package is singly linked at `snapshot`. Finish the native handoff regression and implementation, capture native save behavior, then run the foreground build and full suite.
- Native probe at `/private/tmp/camstudio-r10-native.Uphd5KyH`. The only opened document is synthetic. No live provider calls used.
