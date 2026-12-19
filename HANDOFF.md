# Task task_3460dfc59463 — Decision 12 and T004

- Scope: owner decision 12 (8732580), spec 003 revisions and T004 only. Main starts at 8732580 with T001/T002/T003 complete; T002's native reload block no longer gates T004.
- Done: reviewed the package reader, writer and their callers; revised the artifacts to app-only apply/save and retired reload tasks. Both spike reports remain historical. Docs checkpoint is the latest commit on the worker branch.
- Next: add StudioProject/StudioCLI targets, extract the shared bounded read/validate seam without the App writer, test both paths, then mark T004 and push to main. No command running.
- Decisions: acceptance reports live app application, not durable save. Do not change the constitution, provider code, package bytes/layout or app native writer policy; actual normal-save QA remains T029.
- Live provider/agent calls: 0.
