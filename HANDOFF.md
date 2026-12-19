# HANDOFF — Spec 004 T019 + T022 (Media lane)

## Task IDs
- T019: MusicRenderTests + SoundEffectPlanTests (red first)
- T022: cleared catalog manifest verification, deterministic SoundEffectPlanner, ReviewAudio cue/mix hooks
- Spec lines: specs/004-audio-production/tasks.md T019/T022; contracts/score-and-sfx.md §2-3; data-model.md SoundEffectCatalog/Planner.

## Status
- Started at b5ad873 on branch vdqvinh2004/cs-s004-T019.
- Writing tests first, then SoundEffectPlan.swift + ReviewAudio hooks.

## Decisions
- Use shipped `Sources/CamStudio/Resources/SoundEffects/` and T008 fixture catalog; hashes must match.
- Reuse Core `SoundEffectTag`, `SoundEffectCue`, `EpisodeAudio`; do not redefine.
- Do not edit T023 files (ReviewScore/MusicPack/SelectiveRender) or other lanes.

## Live provider calls
- 0 (no provider calls allowed).
