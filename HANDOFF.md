# HANDOFF

Tasks: 002 T009 (CharacterDefinitionTests.swift), T016 (CharacterDefinition.swift, Canon.swift, CanonValue.character, ApprovedCanon.characters).
Done: tests + implementation; full swift test passed (58 tests in 11 suites, plus Core suites) at this commit.
Next: delete this file, final commit, rebase origin/main, push HEAD:main.
Decisions: out-of-range proportions refused (not clamped). Base host-v1 has 6 poses and 5 expressions (T058/T059 minimum). SeriesView got a minimal exhaustive case (name only; T062 owns UI strings).
