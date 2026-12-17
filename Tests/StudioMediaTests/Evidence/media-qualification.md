# Media qualification: synthetic fixture and real music pack passed; release gates remain

## Synthetic fixture

Apple M5 (`Mac17,3`, 16 GiB), arm64, macOS 27.0.1 (`26A434`), macOS SDK 27.2, Apple Swift 6.4.2. Foreground Swift build/tests only. The fixture run used no app GUI, provider calls, System Voice playback, large pack download, or signing.

```sh
swift build
swift test
CAMSTUDIO_MEDIA_EVIDENCE=1 /usr/bin/time -l swift test --filter publishesVerifiedMediaPair --no-parallel
```

The parameterized native export test writes and decodes one English and one Vietnamese synthetic edition. Both contain 900 portrait frames at 1080×1920, 30 fps, identity transform, H.264 SDR Rec.709 and stereo 48 kHz AAC. The decoder checks every frame timestamp and A/V timing; the R128 meter reads the **delivered AAC**, not just the mix. Each test reuses one accepted native shot render and checks exact UTF-8 captions, including Vietnamese accents. Other tests prove cancellation and no-replace, private narration refusal, local-only MP4 data references, and preservation of unrelated grade/voice edit artifacts.

| Fixture | Verified export wall time | 30 s / time | MP4 bytes | SRT bytes | Integrated LUFS | True peak dBTP |
|---|---:|---:|---:|---:|---:|---:|
| en | 5.528 s | 5.43× | 439,194 | 88 | −22.998 | −21.984 |
| vi | 5.603 s | 5.35× | 441,686 | 93 | −23.001 | −22.387 |

Timing includes `ReviewExport.export` from selected edition to verified publication, not fixture setup, narration mix creation, or reusable-shot creation. macOS `time -l` reported 475,004,928 bytes maximum RSS for the **timed SwiftPM command**; this is not the isolated app/process-tree peak. Final artifact sizes are not maximum staging or cache size. The commands did not isolate a cold start from a warm start. These are reproducibility observations, not performance promises or the T045 full-workflow measurement.

## Real music pack and helper build (2026-12-18)

Same host and toolchain as above. All large outputs stayed under gitignored `build/`; no binary or weight file was added to Git. Foreground commands:

```sh
sh scripts/build-app.sh
sh scripts/fetch-music-pack.sh
sh scripts/fetch-music-pack.sh --subset 0,32,48,73
sh scripts/fetch-music-pack.sh --verify-only
sh scripts/fetch-music-pack.sh --verify-only --subset 0,32,48,73
sh scripts/build-voice-runtime.sh
sh scripts/build-voice-runtime.sh --verify-only
```

### FluidR3 GM pack

The pinned Debian source `https://sources.debian.org/data/main/f/fluid-soundfont/3.1-5.3/FluidR3_GM.sf2` downloaded to 148,398,306 bytes with SHA-256 `74594e8f4250680adf590507a306655a299935343583256f3b722c48a1bc1cb0`, matching `MusicPack.swift`. Frank Wen's MIT notice (`COPYING.FluidR3`, 1,085 bytes, SHA-256 `2c32fec804c1a8e98975931a3f01f93e334854ac430fad0a1251086f729fd6d6`) is carried verbatim in every pack. Both archives contain `manifest.json` (source URL/bytes/SHA-256, pack bytes/SHA-256, subset programs/preset names, MIT notice reference) and `MANIFEST.sha256`; the adjacent `.sha256` file pins the archive itself.

| Output in `build/music-pack/` | Bytes | SHA-256 | Build wall time | Notes |
|---|---:|---|---:|---|
| `camstudio-fluidr3-gm-pack.tar.gz` | 131,823,867 | `c702eeb3b4b6dcb2fbb85e943b359524a685b05b3586f1c1c0bf0b94abd660dd` | 26.46 s | Clean run including Debian download; 189 presets, 1,418 samples; `--verify-only` 0.945 s |
| `camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz` | 14,237,906 | `451b7335ff4fbd82188082f3d4fede23ab3f0846995f6ee1ee906e2d3f290867` | 1.11 s | Warm bank cache; GM 0 piano, 32 acoustic bass, 48 strings, 73 flute; `--verify-only` 0.184 s |
| subset `FluidR3_GM.sf2` inside pack | 15,610,848 | `f9b15ac2ca4acc50a418250db8ccb41aca13df4a54adb735f2bdab5444b9be4a` | — | 4 presets, 4 instruments, 101 samples; 46 zero-padding frames and sample/instrument/preset references verified |

`ReviewScore` currently accepts GM programs 0–127, so the full bank is the default pack. The subset is an optional smaller pack for the four programs used by the automated score; it must not replace the full pack unless the composer's program list is restricted to those programs. The script validates the SF2 RIFF/sfbk layout, manifest hashes, preset program names, sample bounds, links, padding, and mixer references in both modes. macOS `time -l` reported 605,323,264 bytes maximum RSS for the full build and 671,793,152 bytes for the subset build.

### VieNeu v3 Turbo helper

The clean build downloaded and SHA-256-verified the pinned CPython archive (22,885,300 bytes), 26 arm64/compatible wheels, and model/codec terms. It installed the wheelhouse offline with `--no-deps --require-hashes`, removed pip/Tk, audited licenses, thinned and signed every nested Mach-O, ran the offline smoke test, sealed `MANIFEST.sha256`, archived, and ran both CamKit checks before and after archiving.

| Output in `build/voice-runtime/` | Value |
|---|---|
| `camstudio-voice-runtime-arm64.tar.gz` | 75,377,130 bytes, SHA-256 `24787a05221e3c7333605fcb7a8143adbde1e6c462c0c43e99d46f296fc179b6` |
| Unpacked runtime size | 258 MB, 4,753 files, 91 signed arm64 Mach-O files |
| Build wall time | Clean run including pinned downloads: 84.91 s; final warm-cache rebuild after notice row-count cleanup: 55.53 s (maximum RSS 166,723,584 bytes) |
| `--verify-only` wall time | 18.388 s: SHA-256 archive check, manifest check, arm64/hardened-runtime/signature check on all 91 Mach-O files, interpreter entitlement check, and isolated offline smoke test |

The smoke test runs with `env -i` and `HF_HUB_OFFLINE=1`: CPython 3.12.16 arm64, `numpy`, `onnxruntime` 1.23.2, `tokenizers`, `vieneu`, `sea_g2p` and the Viet phonemizer load; `torch` is not importable; `pip` is absent; no weight or network installer is in the archive. Nested code is signed with the CamLid Release Signing identity and hardened runtime; the interpreter carries `com.apple.security.cs.disable-library-validation`. `VoicePack.runtimeQualified` remains `false`.

License review (`Licenses/GPL-AUDIT.txt` and `Licenses/THIRD-PARTY-NOTICES.md` inside the archive) passed with 26 pinned distributions and 4 SBOMs:

- **Model weights:** VieNeu-TTS-v3-Turbo revision `b5daee790bf7f94da74232259b4d8388dd2b80a7`, Apache-2.0 per its pinned `LICENSE`, `NOTICE` and model card. The upstream card states that the ONNX/weights, configs, tokenizers and bundled preset-voice assets are Apache-2.0 and that generated audio may be used commercially. Weight files are not part of this helper archive; the app pins them separately in `VoicePackManifest.swift`. The weight files were not downloaded or inferred in this lane.
- **Codec:** MOSS-Audio-Tokenizer-Nano-ONNX revision `ceff0d0749bfb3fa2d61149794ec6feef0d1e1ae`, Apache-2.0 per its pinned model card.
- **Phonemizer:** `sea-g2p` 0.11.0, Apache-2.0 Rust core with its own bundled data table. No `phonemizer` or eSpeak/eSpeak-NG package, library, binary, or data file is staged; the SBOM has 38 components and none carries GPL/LGPL/AGPL.
- **Other runtime packages:** all 26 distributions match the pinned versions and metadata/SBOM allowlist. Tokenizers 1.0.0 has no LICENSE file in its wheel, so the canonical Apache-2.0 text is carried and its CycloneDX `tokenizers` component declares Apache-2.0. `onnxruntime/ThirdPartyNotices.txt` retains its MPL-2.0 (Eigen) and JSON notices. Four license texts mention GPL terms only as non-dependency notices (PSF history in CPython and typing-extensions, the MPL-2.0 Secondary License definition in onnxruntime, and numpy's notice for GCC runtime libgfortran in non-bundled OpenBLAS builds); this arm64 numpy wheel links system Accelerate and ships no libgfortran/OpenBLAS binary. No GPL/LGPL/AGPL dependency was found, so the helper was staged.

### Real-asset sampler playback and encoded loudness

`Tests/StudioMediaTests/RealMusicPackTests.swift` is opt-in and skipped unless `CAMSTUDIO_MUSIC_PACK` is set; default tests stay offline and fast. It loads the pack through `MusicPack.installed`, renders four GM programs with native `AVAudioUnitSampler`, mixes the 30 s music stem with a synthetic 700 Hz narration tone, and exports both language editions through `ReviewExport.export` to measure delivered AAC.

```sh
CAMSTUDIO_MUSIC_PACK="$PWD/build/music-pack/pack/FluidR3-GM-pack" \
CAMSTUDIO_MUSIC_SUBSET="$PWD/build/music-pack/subset/FluidR3-GM-pack/FluidR3_GM.sf2" \
/usr/bin/time -l swift test --filter realFluidR3PackRendersSamplerAndMeetsEncodedLoudness
```

- `MusicPack.installed` verified the 148,398,306-byte bank and its pinned SHA-256. The optional subset loaded successfully and its 30 s sampler PCM matched the full bank bit-for-bit (tolerance 1e-6) for programs 0, 32, 48, and 73.
- Sampler window RMS: piano 0.0546, bass 0.0473, strings 0.1052, flute 0.1452. The sampler render plus encode produced an 11,520,044-byte music asset in 0.512 s. Pre-AAC mix loudness was −23.000 LUFS and −14.582 dBTP.

| Real-pack edition | Export wall time | 30 s / time | MP4 bytes | SRT bytes | Delivered AAC LUFS | True peak dBTP |
|---|---:|---:|---:|---:|---:|---:|
| en | 5.855 s | 5.12× | 978,325 | 88 | −23.002 | −14.534 |
| vi | 5.712 s | 5.25× | 978,325 | 93 | −23.002 | −14.534 |

The test passed in 16.740 s; the timed SwiftPM command took 24.74 s including a 5.26 s build and reported 622,706,688 bytes maximum RSS for the command (not the app/process-tree peak). Both editions used the same real-bank music stem and synthetic narration tone, so these measurements verify real sampler playback, mixing, and AAC delivery; they do **not** verify narration intelligibility, listener results, or a real microphone recording. Timing is a reproducibility observation, not a performance promise.

## Rights and remaining gates

- **Fixture assets:** The test constructs its photos, fictional labels and tones in source. The ~24 KB synthetic SF2 contains one generated sine sample, no third-party recordings. Native `AVAudioUnitSampler` successfully renders that instrument from checked MIDI; separate generated tones exercise effect timing, ducking, clipping checks and AAC loudness. Tone fixtures cannot establish narration intelligibility or human playback.
- **Release music:** The 148,398,306-byte `FluidR3_GM.sf2` was actually downloaded from [Debian fluid-soundfont 3.1-5.3](https://sources.debian.org/src/fluid-soundfont/3.1-5.3/), verified against the pinned hash and the [pinned mirror pointer](https://raw.githubusercontent.com/Jacalz/fluid-soundfont/b5b2976264d2fceb932043157c53e4502d7ec9c3/original-files/FluidR3_GM.sf2), and played through native `AVAudioUnitSampler` for four GM programs with AAC loudness measured on both editions. Frank Wen's [MIT notice](https://sources.debian.org/src/fluid-soundfont/3.1-5.3/COPYING/) is retained verbatim in the pack archive; no bank or binary is committed. The full pack remains the default because the bounded score schema allows all GM melodic programs; the smaller 4-program subset is optional and must match the composer's allowed program list if used. `stage-music-pack.sh --verify` still verifies an already extracted pack offline. No third-party effects samples are shipped in this lane.
- **Meter:** [libebur128 v1.2.6](../../../Sources/StudioLoudness/PROVENANCE.md) exact source/notice is pinned. Test-owned stereo 1 kHz reference and an intersample-peak signal check distinct integrated/true-peak results. The full official EBU reference test set was not run.
- **Optional voice:** The torch-free arm64 helper is now built, signed, archived, and license-audited, and `--verify-only` passes. VieNeu and MOSS codec weight pins exist in `VoicePackManifest.swift` under Apache-2.0 terms; the upstream model card makes the preset-voice/commercial-use and speaker-consent statements summarized in the archive notices. The weight payload itself was not downloaded, the helper inference path was not exercised with real weights, and EN/VI listener and release checks are not done. Keep `VoicePack.runtimeQualified` false. System Voice is playback-only and cannot create a package/export asset.
- **Human and full release evidence:** App ownership must still record saved/reopened real-language playback, real Mac GUI playback and listening, cold/warm per-stage time and process-tree peak memory/disk, actual release asset labels and rights, and separate EN/VI listener checks (product name and two supplied facts). No native GUI or listeners were available in this worker run.
