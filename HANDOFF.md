# HANDOFF task_761940c63215

Spec: specs/002-scene-dsl/evidence/pi-scene-isolation.md (adapter diagnosis 2026-12-20).

## Done (WIP commit pending)
- Root causes: Pi 1.10.0 defaults thinking to medium -> catalog clamps to high for
  opencode-go/deepseek-v4.1-flash; --mode json streams message_update deltas which
  tripped 4096-record and 2 MiB caps.
- Code: PiProfile pins --thinking low and exposes shared message_update validation;
  TextCLICommand marks Pi streams; ProviderProcess compacts Pi JSONL deltas line-by-line
  while preserving 256 KiB line cap, 2 MiB / 4096 retained-record caps, tool-update refusal,
  and terminal envelope checks.
- Tests: PiSceneTests fake child replays streamed Pi JSONL >2 MiB and >4096 delta records;
  companion test covers tool refusal and retained caps. Targeted PiSceneTests and
  ProcessContractTests pass.
- Evidence note updated with diagnosis and model-quality split (outOfRange is numeric
  compliance/model quality; exact paths absent from saved trial evidence).

## Next step
1. Get a green full `swift test` foreground. Two existing load-sensitive flakes appeared on
   the heavily loaded host: SceneTrialTests timeoutContinuesWithNextPrompt duration >1.5s
   and ProcessContractTests cancellation short stdin write race; both pass alone. Re-run
   full `swift test` and confirm; do not claim pass without it.
2. Remove HANDOFF.md, `git fetch && git rebase origin/main`, `git push origin HEAD:main`.
3. Report worker_done: note piSceneDigest changed so coordinator needs fresh qualification
   call before live Pi trial; zero live calls used here.

## Decisions / open
- No validator/schema/timeout loosening; no live provider calls (0 used).
- `--thinking low` is minimum catalog-supported level; `off` is null in installed Pi catalog.
