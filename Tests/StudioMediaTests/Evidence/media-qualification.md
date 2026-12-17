# Media qualification: synthetic fixture passed; release checks remain

## What ran

Apple M5 (`Mac17,3`, 16 GiB), arm64, macOS 27.0.1 (`26A434`), macOS SDK 27.2, Apple Swift 6.4.2. Foreground Swift build/tests only. No app GUI, provider calls, System Voice playback, large pack download, or signing.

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

## Rights and remaining gates

- **Fixture assets:** The test constructs its photos, fictional labels and tones in source. The ~24 KB synthetic SF2 contains one generated sine sample, no third-party recordings. Native `AVAudioUnitSampler` successfully renders that instrument from checked MIDI; separate generated tones exercise effect timing, ducking, clipping checks and AAC loudness. Tone fixtures cannot establish narration intelligibility or human playback.
- **Release music:** [Debian fluid-soundfont 3.1-5.3](https://sources.debian.org/src/fluid-soundfont/3.1-5.3/) documents the exact 148,398,306-byte `FluidR3_GM.sf2`. Frank Wen's [MIT notice](https://sources.debian.org/src/fluid-soundfont/3.1-5.3/COPYING/) is retained beside the staging script. The SHA-256 agrees with the [pinned mirror pointer](https://raw.githubusercontent.com/Jacalz/fluid-soundfont/b5b2976264d2fceb932043157c53e4502d7ec9c3/original-files/FluidR3_GM.sf2); no bank is committed or silently substituted. The actual downloaded bank, native program loads and intended score/SFX inventory still require release verification. Use `stage-music-pack.sh --verify` on the separately staged pack and notice; this never downloads. No third-party effects samples shipped in this lane.
- **Meter:** [libebur128 v1.2.6](../../../Sources/StudioLoudness/PROVENANCE.md) exact source/notice is pinned. Test-owned stereo 1 kHz reference and an intersample-peak signal check distinct integrated/true-peak results. The full official EBU reference test set was not run.
- **Optional voice:** [VieNeu-TTS v3 Turbo](https://huggingface.co/pnnbao-ump/VieNeu-TTS-v3-Turbo/tree/b5daee790bf7f94da74232259b4d8388dd2b80a7) model manifest, [OpenMOSS ONNX](https://huggingface.co/OpenMOSS-Team/MOSS-Audio-Tokenizer-Nano-ONNX/tree/ceff0d0749bfb3fa2d61149794ec6feef0d1e1ae) codec pin, two named presets and a torch-free arm64 wheel inventory exist. The source and model cards list Apache-2.0; this is metadata review, not release clearance of every embedded dependency/preset. Keep `VoicePack.runtimeQualified` false pending isolated signing, per-wheel and preset rights review, verified pack activation, native offline inference and listening. System Voice is playback-only and cannot create a package/export asset.
- **Human and full release evidence:** App ownership must still record saved/reopened real-language playback, native QA, cold/warm per-stage time and process-tree peak memory/disk, actual release asset labels and rights, and separate EN/VI listener checks (product name and two supplied facts). No native GUI or listeners were available in this worker run.
