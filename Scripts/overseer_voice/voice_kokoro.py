"""
Overseer OS: the Overseer's voice, Kokoro engine (Ask the Overseer, step 5). Run by
overseer_voice.py when the chosen model folder holds Kokoro (config.json, kokoro-*.pth and voices/).

Kokoro-82M (hexgrad, Apache-2.0) is a small, natural-sounding text-to-speech model; each voice
is a small style file in voices/ (bm_ British male, bf_ British female, am_/af_ American).

Request:  {"text": "...", "out": "/path/voice.wav", "voice": "bm_george"}
Answer:   {"ok": true, "ms": 600, "seconds": 6.2, "sentences": [[0.25, 0.68, ...], ...]}

`sentences`: each word's start in seconds, split where a sentence ends, as Piper's are, so the
typing follows the voice.

Safety: every torch.load is weights-only. Runs offline; its English pronunciation model
(spaCy en_core_web_sm) is installed by setup.sh, never fetched here.
"""

import glob
import json
import os
import sys
import time

import numpy as np
import soundfile as sf
import torch

# Weights only, always.
_load = torch.load
torch.load = lambda *a, **k: _load(*a, **{**k, "weights_only": True})

from kokoro import KModel, KPipeline  # noqa: E402

SR = 24000
REPO = "hexgrad/Kokoro-82M"
SENTENCE_END = {".", "!", "?"}  # Kokoro speaks several sentences as one chunk: split the timings here
FADE = 0.006
PEAK = 0.9


def main(model_dir):
    weights = sorted(glob.glob(os.path.join(model_dir, "kokoro*.pth")))
    model = KModel(repo_id=REPO, config=os.path.join(model_dir, "config.json"), model=weights[0]).eval()
    pipeline = KPipeline(lang_code="b", repo_id=REPO, model=model)
    american = KPipeline(lang_code="a", repo_id=REPO, model=model)
    voices = {}

    def voice(name):
        if name not in voices:
            path = os.path.join(model_dir, "voices", os.path.basename(name) + ".pt")
            voices[name] = torch.load(path)
        return voices[name]

    default = sorted(os.path.basename(p)[:-3] for p in glob.glob(os.path.join(model_dir, "voices", "*.pt")))[0]
    list(pipeline("Ready.", voice=voice(default)))  # warm up
    print(json.dumps({"ready": True, "engine": "kokoro", "sr": SR}), flush=True)
    for line in sys.stdin:
        try:
            req = json.loads(line)
            t0 = time.time()
            name = req.get("voice") or default
            speaker = american if name.startswith("a") else pipeline
            audio, sentences, current, offset = [], [], [], 0.0
            for result in speaker(req["text"], voice=voice(name)):
                a = result.audio.detach().cpu().numpy().astype(np.float32) if hasattr(result.audio, "detach") \
                    else np.asarray(result.audio, dtype=np.float32)
                n = min(int(FADE * SR), len(a) // 2)
                if n > 0:
                    ramp = np.linspace(0, 1, n, dtype=np.float32)
                    a[:n] *= ramp
                    a[-n:] *= ramp[::-1]
                for token in result.tokens or []:
                    text = (token.text or "").strip()
                    if not text:
                        continue
                    if any(c.isalnum() for c in text) and token.start_ts is not None:
                        current.append(round(offset + float(token.start_ts), 3))
                    elif text in SENTENCE_END and current:
                        sentences.append(current)
                        current = []
                audio.append(a)
                offset += len(a) / SR
            if current:
                sentences.append(current)
            out = np.concatenate(audio) if audio else np.zeros(1, dtype=np.float32)
            peak = float(np.abs(out).max())
            if peak > 1e-4:
                out = out * (PEAK / peak)
            sf.write(req["out"], out, SR, subtype="PCM_16")
            print(json.dumps({"ok": True, "ms": int((time.time() - t0) * 1000), "seconds": round(offset, 3),
                              "sentences": sentences}), flush=True)
        except Exception as e:  # one bad request never stops the voice
            print(json.dumps({"ok": False, "error": f"{type(e).__name__}: {e}"}), flush=True)
