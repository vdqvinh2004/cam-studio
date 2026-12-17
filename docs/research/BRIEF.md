# CamStudio — product brief (owner request, 2026-12-17)

Working name: **CamStudio** (folder `/Users/vinhvu/Workspace/CAM/cam-studio`). Next app in the Cam family.

The owner wants a native macOS app that turns a prompt into a finished video, up to a whole AI film or series:

- The user only prompts. The app does everything: story/plot planning, script, shot list, image/video generation,
  voice-over / dubbing, background music, sound effects, subtitles, editing, final export. The user can also prompt
  edits ("make scene 3 darker", "change the narrator to a woman", "shorten to 30 s").
- Any visual style the user asks for: realistic, pixel art, anime, cartoon, 3D, etc.
- Multilingual (at least Vietnamese and English for script, voice and subtitles).
- Series memory: remembers characters, world, plot of earlier episodes so the next episode is consistent.
- Also short-form use cases, e.g. a 30–60 s product review video from product photos + a prompt.
- LLM brains come from the user's **existing subscriptions** through their official CLIs: Claude Pro (`claude`),
  ChatGPT/Codex Plus (`codex`), OpenCode Go (`opencode`). Local AI (on-device models) is a later version, but the
  architecture must leave room for it.
- "All technology built into the app": the user should not install ComfyUI, Python, ffmpeg, etc. by hand.
  The app ships or downloads what it needs itself.
- Use or learn from open source. If a project's license is too strict (GPL/AGPL/non-commercial weights), study it
  and write our own version instead of copying code.

Cam family rules: native SwiftUI/AppKit app, follows CamKit (`/Users/vinhvu/Workspace/CAM/cam-kit`, read its
`DESIGN.md` and `AGENTS.md`), Apple HIG first, daily update check on by default, Vietnamese + English UI.
The machine is Apple Silicon running macOS 27.

Key open problem: Claude and OpenCode subscriptions only give text/code. Find out what each subscription CLI can
actually produce in Dec 2026 (text, code, images? video? audio?) and how the app can still deliver every visual style
and real audio. Candidate routes: (a) subscription image/video generation where it exists, (b) LLM writes code that
renders scenes (2D/pixel/motion graphics, HTML canvas / SVG / SpriteKit / SceneKit / Metal), (c) bundled or
downloaded local models (Core ML / MLX) for images, video, TTS, music, (d) macOS built-ins (AVSpeechSynthesizer,
AVFoundation compositing/export, Vision, Speech for subtitles).
