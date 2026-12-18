# CamStudio

Prompt-to-video app for macOS in the Cam family: plans the story, writes the script, generates visuals, voice,
music and subtitles, and exports the finished video, from a short ad to a series with memory of earlier episodes.
Uses the AI subscriptions the user already has (Claude Pro, Codex, OpenCode Go); on-device models come later.

Status: research and specification. See `docs/research/` and `specs/`.

## Scene shots

The scene feature (`specs/002-scene-dsl/`) is still being implemented, so scene shots are not yet
available end to end in the app. When enabled, a scene shot asks your own text model, on a qualified
and enabled route you approve, to write a plain-data description of one shot's picture and motion;
CamStudio then checks it and draws it natively. No image model is used, and model-written code, SVG
or Lottie is never run. A scene shot is a new kind of shot in the cut plan alongside photo motion
and product card, with the same shot range, locking and revision rules.

Four styles are defined: pixel art, flat cartoon, motion graphics and product-review layouts. Scenes
can use keyframed motion, camera zoom and shift, and depth parallax. Text may come only from the
shot's edition text (English or Vietnamese), the exact product name, or fixed bilingual label words
such as Price, Pros and Cons. Invalid or over-limit scenes are refused with a readable reason and
never replace the last good picture.

### Calls and approval

Each scene request has a cap of 3 subscription calls for that shot: 1 call to write the first scene,
plus at most 2 follow-up calls for validation repairs or text-critic revisions. Before any call runs,
CamStudio shows "up to 3 calls per shot" and the data that will be sent (shot brief, approved facts,
character names and permitted pose and expression IDs), then waits for your approval. One approval
covers only that shown route and data; calls beyond the shown cap, on another route or vendor, or
with new data attached need a new approval. You can cancel at any time, and calls use your included
subscription quota; no paid credits or extra usage are authorized.

### Style availability

A style ships only after its live trial passes both gates: at least 80% of trial prompts are valid
on the first try (16 of 20), and at least 95% are valid after up to two follow-up calls (19 of 20).
A reply counts as valid only when it passes all checks and draws within the time allowances. A style
that misses either gate is held back (hidden or disabled in the app), and styles are released one at
a time. No style trial has run yet, so today all four styles are held back until their trial runs
and passes.

## Manual restore after an update

Updates install only after explicit confirmation and trust checks (HTTPS GitHub asset, SHA-256
checksum, strict code signature, pinned signer, bundle identifier and version). If you want to
return to the previous version, quit CamStudio, then move the preserved copy back:

```sh
cp -R "$HOME/Library/Application Support/CamStudio/Update/previous/CamStudio.app" /Applications/CamStudio.app
```

Your projects and settings are stored separately and are not touched by updates. Release builds are
signed with a project certificate, not notarized with a Developer ID. Release QA evidence and
negative-path results are in `Tests/CamStudioTests/Evidence/release-qa.md`.

License: MIT.
