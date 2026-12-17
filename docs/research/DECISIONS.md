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
