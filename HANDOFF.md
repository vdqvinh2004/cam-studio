# Pi scene provider

- Task `task_ce5c2d73fbb6`, owner decisions 1 and 11 and the SceneV1 authoring contract.
- Offline isolation evidence is in `specs/002-scene-dsl/evidence/pi-scene-isolation.md` (commit `ecfda32`).
- The release-bound profile, SceneV1 parser and qualification, Settings UI and trial harness are implemented in the checkpoint carrying this handoff.
- Next step is to verify the final build and full tests, exercise the offline native boundary and run the fake Pi trial. A foreground test run captured at `/tmp/camstudio-pi-swift-test.log` started before the latest parser fingerprint and runtime signature changes.
- Use Pi's installed release entry point directly. Its managed launcher injects a runtime hook and starts a shell.
- Live provider calls used: 0 of 0.
