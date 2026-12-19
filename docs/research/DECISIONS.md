# Owner decisions after research (2026-12-17)

These override any conflicting recommendation in R1–R3.

1. **AI route: the user's own CLIs.** CamStudio runs the `claude`, `codex` and `opencode` binaries the user already
   installed and signed into, unmodified, on the user's own Mac, as the user. No token extraction, no proxying, no
   shared accounts, no API fallback that spends money silently. The app shows a clear notice (first run and in
   Settings › Providers) that the user is responsible for the terms of their own plan, with links to each vendor's
   terms. Codex `$imagegen` (built-in `image_gen`) is the v1 still-image source. BYOK API keys and local models are
   later additions behind the same provider interface. R3's security rules for subprocesses still apply (absolute
   executable path, no shell, stdin prompts, empty scratch dir, minimal env, no tools beyond what a step needs,
   schema-validated output, cancellation, never execute model-authored code).
2. **Visuals v1: native renderer + AI stills.** Native renderer (Core Graphics / Core Animation / Metal as needed) for
   pixel, cartoon, motion graphics and product-review layouts; Codex still images and the user's own photos animated
   with camera motion and compositing. Local image/video models (FLUX.2 Klein 4B, Wan 2.2, RIFE) are v2, behind the
   media-provider interface.
3. **Name: CamStudio**, repo `vdqvinh2004/cam-studio` (public, MIT).
4. **Audio v1** (from R2/R3, not contested): VieNeu-TTS v3 Turbo presets as an app-managed optional engine (VI + EN);
   System Voices only for private, non-exportable preview; LLM-composed MIDI rendered with AVAudioUnitSampler +
   FluidR3 GM (MIT); licensed SFX samples; captions from script timing; AVFoundation assembly, ducking, EBU R128,
   16:9 / 9:16 / 1:1 + UHD. No FFmpeg unless a native gap is proven.
5. **CamKit first:** CamStudio is a regular Dock/document app. CamKit gains an app-kind branch for document apps
   (checks, menus, settings variants) in a new tag before CamStudio pins it.
6. **v1 vertical slice** (R3): prompt → 30 s 1080×1920 bilingual product-review video, prompt edits that only
   regenerate affected artifacts, and episode 2 that reuses series canon from the `.camstudio` package.

# Owner decisions on agent CLI + skill integration (2026-12-19)

Source: [agent-cli-integration.md](agent-cli-integration.md). These add to decision 1 above; they do not replace it.

7. **Both paths.** CamStudio keeps its one-click in-app provider path. It also ships a `camstudio` CLI and an agent
   skill, so the user's own agent (Claude Code, Codex, OpenCode, Gemini CLI, Cursor, Copilot, Pi and others) can do
   the AI work and drive CamStudio. The CLI never executes model-authored text.
8. **First phase: scenes only.** The first CLI and skill cover SceneV1 scene authoring: context, scene schema,
   validate, lint, render a preview PNG, and accept into the package. Plans, edits, characters and stills stay on
   the in-app path for now.
9. **Confirmation from the app.** A CLI command that changes a package (accept, and export later) needs a one-use
   confirmation that the user grants in the open app. A skill instruction alone is not enough. Read, validate, lint
   and preview commands need no confirmation.
10. **Auto-reload.** When the CLI changes a package that is open in the app, the app reloads it on its own. It must
    never silently discard work: if the open document has unsaved edits or an active render or export, the app keeps
    the local state and shows the conflict instead of reloading.
11. **Pi as a provider (2026-12-19).** CamStudio adds Pi (`pi`, the user's own install and login) as a provider
    vendor, starting with the scene route. The route pins the model `opencode-go/deepseek-v4.1-flash` (OpenCode Go
    subscription), so test runs and style trials can use cheap quota instead of Claude or Codex. Decision 1 applies
    in full: unmodified binary, absolute path, no shell, stdin prompt, empty scratch directory, minimal environment,
    no tools, no extensions or skills, schema-validated output, terms notice, qualification per version, and billing
    attestation. A model that is not OpenCode Go must never be used silently. Pi's terms, and OpenCode Go's terms for
    use through Pi, are unchecked; the terms notice links both, and the user is responsible for them.
12. **The app is the only writer (2026-12-19, replaces the reload part of decision 10).** T002 showed that SwiftUI
    `DocumentGroup` on macOS 27 hangs in its own revert when a package is replaced on disk, and the public API has no
    supported way to change the saved baseline. So the CLI never writes a package. `scene accept` sends the candidate
    to the app that has the project open. The user approves it there, and the app applies it through the same in-app
    accept and normal save that the provider path uses. The change shows up at once, so no reload is needed. CLI
    accept works only while the project is open in the app. Read, validate, lint and preview commands still read
    packages directly and never write them.
13. **Spec 004 audio choices (2026-12-20).** These confirm the recommended options in
    `specs/004-audio-production/plan.md`.
    - Narration: build both per-line rights-cleared recording import and VieNeu. VieNeu stays off until the owner's
      qualification passes, including EN and VI listening. Caption timing comes from the line audio. There is no
      speech recognition. (OD-1, OD-2)
    - SFX: a small original CamStudio set, synthesized locally, with a per-file provenance manifest. No third-party or
      generated SFX. (OD-3)
    - Music: one AI-composed score per episode, rendered locally with FluidR3 GM. One consent covers exactly one
      `scoreCompose` call. There is no retry or fallback. (OD-4, OD-5)
    - Rights and consent follow OD-6 as recommended.
