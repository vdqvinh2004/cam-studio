# CamStudio

Prompt-to-video app for macOS in the Cam family: plans the story, writes the script, generates visuals, voice,
music and subtitles, and exports the finished video, from a short ad to a series with memory of earlier episodes.
Uses the AI subscriptions the user already has (Claude Pro, Codex, OpenCode Go); on-device models come later.

Status: research and specification. See `docs/research/` and `specs/`.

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
