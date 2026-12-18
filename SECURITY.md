# Security

CamStudio runs local project work offline by default. Cloud text routes use only the user's own
installed CLI and require per-attempt consent; no API keys, cookies or accounts are used for update
or asset downloads.

## Release and update trust

- Release candidates are staged with `scripts/release.sh`; the default and `--verify-only` runs never
  publish. Only `--publish TAG` uploads to an existing GitHub release.
- The voice helper and FluidR3 music packs are separate assets with their own `.sha256` files. They
  are verified against pinned byte counts and SHA-256 values and must not appear in the app ZIP.
- Update checks fetch release metadata only, default to on, run at most daily, and honor persisted
  opt-out. Download and install require confirmation and are deferred during save, render, recovery
  or open documents.
- A downloaded update is accepted only from HTTPS `github.com` URLs, only when its SHA-256 matches
  the published checksum, and only when the unpacked bundle passes strict `codesign` verification
  with the pinned release certificate, bundle identifier and version. Failures are named and change
  nothing. In-app installation stays closed (`installationNotQualified`) until the native quit,
  pre-swap recheck and rollback flow is qualified.
- Builds use a project certificate, not Developer ID notarization; Gatekeeper warnings are expected
  and builds must not be described as notarized.

## Manual restore

Before replacing the installed app, CamKit moves the prior copy to
`~/Library/Application Support/CamStudio/Update/previous/CamStudio.app`. To roll back manually:

1. Quit CamStudio.
2. Move the backup back over the installed app, for example
   `cp -R "$HOME/Library/Application Support/CamStudio/Update/previous/CamStudio.app" /Applications/CamStudio.app`.
3. Relaunch CamStudio. Projects, settings and downloaded voice/music assets are stored separately
   and stay in place; reinstalling an older version may require re-approving optional asset offers.

## Reporting

Report suspected vulnerabilities privately through the repository's security advisories or to the
maintainer, and include reproduction steps without attaching private project media. Release QA
evidence, including negative update-trust and tampered-asset results, is recorded in
`Tests/CamStudioTests/Evidence/release-qa.md`.
