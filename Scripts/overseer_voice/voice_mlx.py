"""
Overseer OS: the Overseer's voice, MLX engine (Ask the Overseer, step 5). Run by overseer_voice.py,
with the separate env-mlx Python environment, when the chosen model folder holds an mlx-audio
model in model/ and a voice.json describing the voice.

For large speech models that design a voice from a description (Qwen3-TTS, Apache 2.0).
voice.json says who's speaking:
    {"instruct": "A calm, warm British man in his forties...", "lang_code": "auto",
     "reference": "reference.wav", "reference_text": "Good evening. ...", "options": {}}

A voice-design model invents a new speaker on every call (one per sentence: a different man each
time), so the voice is locked: a reference clip, made once from the description by the design
model in model/ and chosen by ear, is cloned for every sentence by the Base model in base/. Without
a reference (or base/), the design model speaks from the description alone.

Request:  {"text": "...", "out": "/path/voice.wav"}
Answer:   {"ok": true, "ms": 2100, "seconds": 7.4, "sentences": [[0.21, 0.55, ...], ...]}

These models don't report word timings, so each sentence is generated on its own (exact sentence
starts, and a more natural delivery), and within a sentence the words are spread over the voiced
span by length, clause by clause: the silent gaps in the audio are matched to its commas.

Safety: weights are safetensors (no pickles). Runs offline.
"""

import json
import os
import re
import sys
import time

import numpy as np
import soundfile as sf

from mlx_audio.tts.utils import load_model

PAUSE = 0.32          # seconds between sentences
PEAK = 0.9
QUIET_DB = -38        # below this (relative to the sentence's peak) is silence
GAP = 0.09            # a silence this long inside a sentence is a pause (a comma)


def split_sentences(text):
    parts = re.split(r"(?<=[.!?…])\s+", text.strip())
    return [p for p in parts if p.strip()]


def frames_db(a, sr, hop=0.01):
    n = max(1, int(hop * sr))
    count = max(1, len(a) // n)
    rms = np.sqrt(np.mean(a[: count * n].reshape(count, n) ** 2, axis=1) + 1e-12)
    return 20 * np.log10(rms / (rms.max() + 1e-12)), hop


def word_starts(sentence, a, sr, offset):
    """Each word's start: words spread by length over the voiced span, clause by clause."""
    words = sentence.split()
    if not words or len(a) == 0:
        return []
    db, hop = frames_db(a, sr)
    voiced = db > QUIET_DB
    if not voiced.any():
        return [round(offset + i * 0.3, 3) for i in range(len(words))]
    first = int(np.argmax(voiced))
    last = len(voiced) - int(np.argmax(voiced[::-1]))
    # Silent gaps inside the voiced span, longest first: as many as there are clause breaks.
    gaps, run = [], None
    for i in range(first, last):
        if not voiced[i]:
            run = i if run is None else run
        elif run is not None:
            if (i - run) * hop >= GAP:
                gaps.append((run, i))
            run = None
    clauses, current = [], []
    for w in words:
        current.append(w)
        if w[-1] in ",;:—–" and len(current) > 0:
            clauses.append(current)
            current = []
    if current:
        clauses.append(current)
    breaks = sorted(sorted(gaps, key=lambda g: g[0] - g[1])[: len(clauses) - 1])
    if len(breaks) != len(clauses) - 1:
        clauses, breaks = [words], []
    spans, start = [], first
    for g in breaks:
        spans.append((start, g[0]))
        start = g[1]
    spans.append((start, last))
    starts = []
    for clause, (s, e) in zip(clauses, spans):
        weights = [max(1, len(re.sub(r"\W", "", w))) + 1 for w in clause]
        total = sum(weights)
        t = s * hop
        span = (e - s) * hop
        for w in weights:
            starts.append(round(offset + t, 3))
            t += span * w / total
    return starts


def main(model_dir):
    with open(os.path.join(model_dir, "voice.json")) as f:
        voice = json.load(f)
    reference = os.path.join(model_dir, voice.get("reference", "reference.wav"))
    locked = os.path.isdir(os.path.join(model_dir, "base")) and os.path.exists(reference) and voice.get("reference_text")
    model = load_model(os.path.join(model_dir, "base" if locked else "model"))
    sr = model.sample_rate
    if locked:
        ref_audio, ref_sr = sf.read(reference, dtype="float32", always_2d=True)
        ref_audio = ref_audio.mean(axis=1)
        if ref_sr != sr:
            from scipy.signal import resample_poly
            g = np.gcd(int(ref_sr), int(sr))
            ref_audio = resample_poly(ref_audio, int(sr) // g, int(ref_sr) // g).astype(np.float32)
        import mlx.core as mx
        ref_audio = mx.array(ref_audio)  # the same array every time: its encoding is cached

    def speak(text):
        if locked:
            results = model.generate(text=text, ref_audio=ref_audio, ref_text=voice["reference_text"],
                                     lang_code=voice.get("lang_code", "auto"), split_pattern="\n\n\n",
                                     **voice.get("options", {}))
        else:
            results = model.generate(text=text, instruct=voice.get("instruct", ""), lang_code=voice.get("lang_code", "auto"),
                                     split_pattern="\n\n\n", **voice.get("options", {}))
        chunks = [np.asarray(r.audio, dtype=np.float32) for r in results]
        return np.concatenate(chunks) if chunks else np.zeros(1, dtype=np.float32)

    speak("Ready.")  # warm up
    print(json.dumps({"ready": True, "engine": "mlx", "locked": bool(locked), "sr": sr}), flush=True)
    for line in sys.stdin:
        try:
            req = json.loads(line)
            t0 = time.time()
            audio, sentences, offset = [], [], 0.0
            for sentence in split_sentences(req["text"]):
                if audio:
                    audio.append(np.zeros(int(PAUSE * sr), dtype=np.float32))
                    offset += PAUSE
                a = speak(sentence)
                sentences.append(word_starts(sentence, a, sr, offset))
                audio.append(a)
                offset += len(a) / sr
            out = np.concatenate(audio) if audio else np.zeros(1, dtype=np.float32)
            peak = float(np.abs(out).max())
            if peak > 1e-4:
                out = out * (PEAK / peak)
            sf.write(req["out"], out, sr, subtype="PCM_16")
            print(json.dumps({"ok": True, "ms": int((time.time() - t0) * 1000), "seconds": round(offset, 3),
                              "sentences": sentences}), flush=True)
        except Exception as e:  # one bad request never stops the voice
            print(json.dumps({"ok": False, "error": f"{type(e).__name__}: {e}"}), flush=True)
