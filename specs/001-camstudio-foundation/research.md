# Phase 0 Research: CamStudio Foundation

Decisions below resolve implementation choices, not external qualification. [Owner decisions](../../docs/research/DECISIONS.md)
override the earlier [visual](../../docs/research/R1-visual.md), [audio](../../docs/research/R2-audio-assembly.md)
and [architecture](../../docs/research/R3-brains-architecture.md) reports. No live inference, account
inspection, downloads, signing or native QA was run for this planning pass.

## Native document app and CamKit

- **Decision:** Target macOS 27.0+ on arm64, `DocumentGroup` as first scene, the SwiftUI `Document`
  protocol, coordinated package IO, undo on accepted changes, native active-window commands. Pin
  CamKit exactly `0.9.0` when the separately commissioned document-app release lands.
- **Rationale:** [SwiftUI Document](https://developer.apple.com/documentation/swiftui/document) and
  [DocumentGroup](https://developer.apple.com/documentation/swiftui/documentgroup) provide native
  window, save and undo behavior. Apple's document guidance requires registering undo to support
  autosave. Local SDK/runtime inspection was 27.2 / 27.0.1; this is not minimum-OS validation.
  [CamKit 0.9.0](https://github.com/vdqvinh2004/cam-kit/tree/0.9.0) was released during this planning
  pass; the local tag and origin both resolve to `8a0171a`. Its document checker reads `CamAppKind`
  from Info.plist, with no extra checker flag. Commit the lockfile during implementation.
- **Alternatives considered:** `FileDocument`/`ReferenceFileDocument` for older OS support, rejected
  for this target. A menu-bar agent shim or a local CamKit fork would violate the shared standards.

## Provider status, eligibility and isolation

- **Decision:** Detect all three vendor CLIs offline and separately gate each text route and Codex
  `$imagegen`. Prioritize qualifying one live text route. Require supported clean execution, consent,
  usage and terms evidence; routes without it remain disabled. One attempt at a time, no automatic
  live retry, and no background provider use. Presence or a successful probe is not an entitlement.
- **Rationale:** R3 describes vendor terminal protocols and conditions, not permission for CamStudio.
  [Claude Code terms](https://code.claude.com/docs/en/legal-and-compliance), [OpenAI terms](https://openai.com/policies/terms-of-use/),
  and [OpenCode Go terms and traffic scope](https://opencode.ai/docs/console/go) leave route-specific
  checks. OpenCode's researched argv form is unsuitable for private prompts; no route without a
  supported stdin flow and tool-denial proof. Codex still output needs decoded artifact checks and
  specific distribution/capability proof. R1's SIWC image limitation cannot establish eligibility for
  the native CLI. Reject any route that cannot guarantee no use of paid extras for this workflow.
- **Alternatives considered:** SIWC/app-server OAuth, BYOK, API billing, CLI reimplementation and
  shared servers are outside the owner-approved route. No token or config scraping. Good fake CLI
  results unblock offline integration only; no prompt instructions substitute for tool denial.

## Portable format and edits

- **Decision:** Version-1 JSON package, copied assets located by digest, immutable accepted revision
  snapshots, single authoritative current head, and explicit canon approval. Use relevant-input
  fingerprints and dependency edges; keep accepted media when no dependency changes. Coordinated
  open/save plus expected-head and attempt guards; keep full bounded package snapshots initially.
- **Rationale:** R1/R3 say continuity is stable facts and refs, not a seed. SwiftUI coordinates IO;
  it does not make a stale candidate safe. Validate before staging, save via coordinated replacement,
  and register undo for logical edits (not each preview step).
- **Alternatives considered:** Linked media breaks portability; chat histories are provider-specific;
  SQLite/vector search, incremental package writes and a distributed job queue add work without
  improving the two-episode proof. Reject unsupported future versions without migration.

## Still rendering, audio and final export

- **Decision:** Core Graphics/Core Text render typed template data and camera moves, not model code.
  ImageIO decode authorized imports/stills. AVFoundation/VideoToolbox compose a bounded 30 fps SDR
  H.264/AAC portrait MP4. UTF-8 SRT accompanies the chosen edition; no embedded caption promises.
  Stage both outputs together and publish in a new directory only after both validate.
- **Rationale:** R1 and R2 support native paths with no external media install. CFR makes the short
  render check reproducible. Separate narration/captions on a shared visual cut preserve readable
  Vietnamese text and let audio changes leave the visual artifacts intact. Save-only reopen and
  export need no provider connectivity or optional pack when accepted stems already exist.
- **Alternatives considered:** Arbitrary HTML/JS/Swift rendering and full motion generation rejected.
  FFmpeg is not needed for this slice. Defer 16:9, 1:1, UHD, WebVTT and burn-in.

## Speech, score, effects and loudness

- **Decision:** First qualify known cleared bilingual recordings. Implement optional VieNeu-TTS v3
  Turbo presets via the documented arm64 ONNX fp32 CPU path in an embedded, signed, exact-version
  locked torch-free helper isolated by the media boundary. Download data only
  after consent and verification. Private built-in preview speech cannot create an export asset.
  Use bounded MIDI data via AVAudioUnitSampler and exact MIT FluidR3 GM SF2, cleared SFX, and 48 kHz
  narration-led ducking with two-pass EBU R128 levelling and encoded-output measurement.
- **Rationale:** R2/R3 separate rights from code license and identify [VieNeu preset rights](https://huggingface.co/pnnbao-ump/VieNeu-TTS-v3-Turbo),
  [macOS System Voice limits](https://www.apple.com/legal/sla/docs/macOS27.pdf), [FluidR3 licensing](https://metadata.ftp-master.debian.org/changelogs/main/f/fluid-soundfont/fluid-soundfont_3.1-5.3_copyright)
  and [R128](https://tech.ebu.ch/publications/r128). Use [libebur128 v1.2.6](https://github.com/jiixyj/libebur128/releases/tag/v1.2.6)
  rather than write a meter; qualify with EBU reference material. An exact engine/model/preset/auxiliary
  inventory, packaged runtime and measured EN/VI quality still need release evidence.
- **Alternatives considered:** Reject System Voice export, unapproved checkpoint substitution,
  on-demand executable installers, and fully generative music. Defer a Swift-native VieNeu port
  until there is parity evidence. Known script/cue timing suffices;
  no ASR or word alignment dependency.

## Settings, build and updater

- **Decision:** Use CamKit document variants for menu and Settings, CamLanguage English keys/complete
  Vietnamese resources, and the CamKit updater. Build and release with the current SDK stamp; run
  exact kit source and bundle checks. Use stable app identity, project certificate and format, then
  fixture-test update acceptance, verification, safe deferral and rollback before publishing.
- **Rationale:** [CamKit DESIGN](https://github.com/vdqvinh2004/cam-kit/blob/0.9.0/DESIGN.md)
  is the intended standard at the pin. No user activity other than consent starts an update download;
  checking metadata must not disrupt a job. Observe the signed archive and Mac behavior, not just the
  script or a successful unit test. Announce no Developer ID notarization for project-certificate builds.
- **Alternatives considered:** A bespoke updater or altered utility-app activation would break CamKit
  consistency. Test with an isolated fixture rather than replace the user's installed app.
