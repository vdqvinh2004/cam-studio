# Owner decisions — bilingual narration, captions, music and SFX

**Task:** T001 | **Confirmed:** 2026-12-20 | **Source:** [DECISIONS.md](../../../docs/research/DECISIONS.md) decision 13 (“Spec 004 audio choices”, 2026-12-20)

**Verdict:** The owner confirmed **OD-1 through OD-6 exactly as recommended** in the
[plan](../plan.md#owner-decisions). There are no amendments, so the spec, contracts and
dependent tasks proceed with the recommended options unchanged.

| ID | Confirmed choice |
|---|---|
| OD-1 | Build both per-line rights-cleared WAV/AIFF recording import and optional VieNeu narration. Recording import concatenates lines in script order and uses measured line offsets as caption timing. No ASR/forced alignment, cloning, other TTS or trimming in v1. |
| OD-2 | Keep VieNeu v3 Turbo optional and disabled until the owner records the exact signed helper archive, offline arm64 run, preset/output rights and native EN/VI listener/intelligibility qualification evidence. Evidence alone enables it; never a toggle, download or fixture. Recording import remains available as the fallback path. |
| OD-3 | SFX are a small CamStudio-owned original set synthesized locally, with a per-file provenance/licence manifest and fixed closed tags. No third-party or generated/network SFX in v1. |
| OD-4 | One AI-composed score per episode from a qualified text provider, rendered locally with pinned FluidR3 GM 3.1 (MIT, optional download). No music model, AI song or new bank; explicit no-music is allowed. |
| OD-5 | One consent approves exactly one `scoreCompose` call on an enabled/qualified text route, showing vendor/route, cap 1, data sent (product name, brief, approved script, shot durations), no attachments, included quota and no paid credits/fallback. Regeneration needs a fresh action/consent; no follow-up, retry or route fallback. |
| OD-6 | Recording consent requires affirmative rights confirmation before any file read; pack consent shows source/bytes/revision/terms with pinned atomic install; local SFX make no vendor call; System Voice remains private preview only; no silent substitution/fallback. |

**Recording in plan and tasks:** [plan.md](../plan.md#owner-decisions) records the 2026-12-20
confirmation beside the options table, and [tasks.md](../tasks.md) ticks T001. No requirement,
contract or source file needed a choice-driven edit. Live provider calls used: 0.
