# Rules for agents working on CamStudio

Every coding agent (Pi, Codex, OpenCode, Freebuff, Claude) reads this file. Any agent can run out of quota at any
moment, so work must survive that: another agent must be able to continue from where you stopped.

## Checkpoint as you go

- Work in your own git worktree and branch. Never force-push `main`.
- At least every 15 minutes, and after every finished sub-step, commit your work in progress to your own branch and
  push it: `git add -A && git commit -m "wip(<task-id>): <what is done>" && git push origin HEAD`. WIP commits stay off
  `main`; only finished, tested work goes to `main`.
- Keep `HANDOFF.md` at the worktree root up to date in every checkpoint, and delete it before your final push to
  `main`. It holds:
  - the task ID(s) and the spec lines you follow;
  - what is done, with commit hashes;
  - the exact next step, and any command that was running;
  - decisions made and open questions;
  - live provider calls used so far (count against the task's cap).

## Taking over

- If your worktree or branch has `HANDOFF.md`, WIP commits or uncommitted changes, you are continuing someone's task.
  Read `HANDOFF.md` and `git log` first, review the diff, and continue from the next step. Do not start over and do not
  repeat live provider calls already counted there.

## Finishing

- Run `swift build` and the full `swift test` in the foreground (never as background jobs).
- Remove `HANDOFF.md`, squash or keep the WIP commits as you like, then `git fetch && git rebase origin/main` and
  `git push origin HEAD:main`. Commit messages are Conventional Commits and end with the attribution line the
  coordinator gives you.
- Report to the coordinator (Orca `worker_done`) in a few lines.

## Scope

- Follow the lane ownership in `specs/*/tasks.md`: edit only your lane's files unless the coordinator says otherwise.
- Follow `.specify/memory/constitution.md`. Never execute model-authored code. Never make live provider calls beyond
  the cap in your task.
