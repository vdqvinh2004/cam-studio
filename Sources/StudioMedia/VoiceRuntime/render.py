"""One offline preset request. Launched only by CamStudio using its signed runtime."""

import hashlib
import json
import os
from pathlib import Path
import platform
import resource
import signal
import sys
import wave

MAX_REQUEST = 9216
MAX_FRAMES = 30 * 48_000
PRESETS = {"Adam", "Xuân Vĩnh"}
PRESET_SHA256 = "16c4fb501f6ce07a3a39f6a85cc745c76879c163f1470b7ef579ffac2cef8832"


def request():
    raw = sys.stdin.buffer.read(MAX_REQUEST + 1)
    if len(raw) > MAX_REQUEST:
        raise ValueError("request limit")
    value = json.loads(raw)
    if type(value) is not dict or set(value) != {"preset", "lines"}:
        raise ValueError("request format")
    preset, lines = value["preset"], value["lines"]
    if not isinstance(preset, str) or preset not in PRESETS or not isinstance(lines, list) or not 1 <= len(lines) <= 16:
        raise ValueError("request scope")
    if any(not isinstance(line, str) or not 1 <= len(line.encode("utf-8")) <= 256 or len(line.splitlines()) != 1 for line in lines):
        raise ValueError("line limit")
    return preset, lines


def render(pack, preset, lines):
    import numpy as np
    from vieneu._v3_turbo_engine.onnx_runtime_lite import OnnxV3LiteEngine
    from vieneu_utils.core_utils import strip_encoder_pad_frame
    from vieneu_utils.phonemize_text import phonemize_text_with_emotions
    import vieneu

    class PresetEngine(OnnxV3LiteEngine):
        def _load_denoiser(self):
            return None

        @staticmethod
        def _fetch(*_):
            raise RuntimeError("model downloads disabled")

    roster = Path(vieneu.__file__).parent / "assets" / "voices_v3_turbo.json"
    content = roster.read_bytes()
    if hashlib.sha256(content).hexdigest() != PRESET_SHA256:
        raise ValueError("preset pack changed")
    voice = json.loads(content)["presets"][preset]
    speaker = np.asarray(voice["speaker_emb"], dtype=np.float32)
    codes = strip_encoder_pad_frame(np.asarray(voice["codes"], dtype=np.int64))
    engine = PresetEngine(checkpoint_path=str(pack), onnx_dir=str(pack / "onnx_update"), codec_dir=str(pack / "codec"), threads=2)
    engine.babble_retries = 0
    timing, cursor = [], 0
    with open("narration.wav", "xb") as output, wave.open(output, "wb") as pcm:
        pcm.setparams((1, 2, 48_000, 0, "NONE", "not compressed"))
        for line in lines:
            phonemes = phonemize_text_with_emotions(line)
            if not phonemes or len(phonemes.encode("utf-8")) > 1_024:
                raise ValueError("phoneme limit")
            audio = engine.infer(phonemes=phonemes, speaker_emb=speaker, ref_codes=codes, max_new_frames=240)
            if audio.ndim != 1 or audio.size < 48 or cursor + audio.size > MAX_FRAMES or not np.isfinite(audio).all():
                raise ValueError("output limit")
            timing.append({"start": cursor, "end": cursor + audio.size})
            cursor += audio.size
            pcm.writeframesraw(np.round(np.clip(audio, -1, 1) * 32767).astype("<i2").tobytes())
    with open("timing.json", "x", encoding="utf-8") as output:
        json.dump(timing, output, separators=(",", ":"))


def main():
    if len(sys.argv) != 2 or sys.platform != "darwin" or platform.machine() != "arm64" or sys.version_info[:3] != (3, 12, 16):
        return 64
    os.umask(0o077)
    os.environ.update(HF_HUB_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1", TRANSFORMERS_OFFLINE="1")
    resource.setrlimit(resource.RLIMIT_FSIZE, (6_000_000, 6_000_000))
    signal.alarm(85)
    try:
        render(Path(sys.argv[1]), *request())
    except Exception:
        return 65
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
