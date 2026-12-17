# Optional media runtimes

## VieNeu v3 Turbo (disabled)

Stage `render.py` beside `python/bin/python3.12` in the app-owned signed runtime directory. `python-arm64.lock` pins the relocating CPython install archive; `wheelhouse-arm64.tsv` pins exact wheel filenames, bytes and SHA-256 values. Install `requirements-arm64.lock` into that interpreter's `lib/python3.12/site-packages` using an already populated verified wheelhouse and `uv pip install --offline --no-index --find-links <wheelhouse> --no-deps --require-hashes --only-binary :all: --target <site-packages> -r <lock>`. `--no-deps` is intentional: only the imported CPU preset path is locked, not upstream SDK extras, GRadio, voice cloning, or PyTorch. Repository releases must sign the interpreter, native libraries and extensions before the app; keep runtime and data installation independent. No local `PATH` Python or downloaded code is used at runtime.

VieNeu wheel 3.8.7 corresponds to upstream `v3.8.7` (`e5013a1cadc2c754e292edc89bc7da0abfb42c96`) and contains the exact SHA-256-pinned roster. `VoicePackManifest.swift` pins the code-signed model and codec inventory, licenses/cards, byte sizes and URLs. This candidate uses offline FP32, the MOSS full decoder and two named presets, no reference audio, cloning encoder or streaming decoder. The helper accepts bounded JSON on stdin and writes only `narration.wav` and `timing.json` in CamStudio's private working directory. It checks actual 48 kHz PCM sample lengths; the parent validates all output before acceptance.

Do not change `runtimeQualified` until nested signing and offline arm64 inference are exercised, the precise wheel and bundled-data notices are carried, and the exact EN/VI preset output rights and bilingual listener results are documented. These sources and pins alone do not qualify the runtime. No weights are part of default tests.

## FluidR3 GM

Use `sh Sources/StudioMedia/VoiceRuntime/stage-music-pack.sh --fetch NEW_PACK_DIRECTORY` only as an explicit packaging/staging step. Use `--verify PACK_DIRECTORY` in release checks; it does not download or fall back. Keep the 148,398,306-byte bank out of Git and the main app ZIP. The verified bank goes with `COPYING.FluidR3` if distributed as a separate payload. `MusicPack` independently checks the exact asset when activating or opening a render; missing music is not replaced with another bank.
