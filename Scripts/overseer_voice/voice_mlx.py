"""
Overseer OS: the Overseer's voice, MLX engine (Ask the Overseer, step 5). Run by overseer_voice.py,
with the separate env-mlx Python environment, when the chosen model folder holds an mlx-audio
model in model/ and a voice.json describing the voice.

For large speech models that design a voice from a description (Qwen3-TTS, Apache 2.0).
voice.json says who's speaking:
    {"instruct": "A calm, warm British man in his forties...", "lang_code": "auto",
     "reference": "reference.wav", "reference_text": "Good evening. ...",
     "options": {"temperature": 0.7, "top_p": 0.8}}

A voice-design model invents a new speaker on every call (one per sentence: a different man each
time), so the voice is locked: a reference clip, made once from the description by the design
model in model/ and chosen by ear, is cloned for every sentence by the Base model in base/. Without
a reference (or base/), the design model speaks from the description alone.

Request:  {"text": "...", "out": "/path/voice.wav"}
Answer:   {"ok": true, "ms": 2100, "seconds": 7.4, "sentences": [[0.21, 0.55, ...], ...]}

Streamed ("stream": true): each sentence is written as soon as it's made, so the Overseer starts
talking after the first one instead of the whole reply:
    {"part": 0, "of": 3, "out": "/path/voice-0.wav", "seconds": 2.1, "words": [0.02, 0.4, ...]}
(seconds includes the pause after it; words are from the part's own start; with "yield": true,
a sentence is made at background priority, so the Starchart keeps the GPU, whenever more than
AHEAD seconds of speech are already made and not yet played),
then the answer as
above (without a whole-reply file). A new line arriving mid-reply (another reply, or
{"cancel": true}) stops the current one: it answers {"ok": false, "cancelled": true}; a cancel
line gets no answer of its own.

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

import mlx.core as mx
from mlx_audio.tts.utils import load_model

# macOS: a process can put itself in the background band (lower CPU, I/O and GPU priority).
PRIO_DARWIN_PROCESS, PRIO_DARWIN_BG = 4, 0x1000


def background(on):
    try:
        os.setpriority(PRIO_DARWIN_PROCESS, 0, PRIO_DARWIN_BG if on else 0)
    except OSError:
        pass


AHEAD = 4.0          # seconds of speech made but not yet played before yielding the GPU
PAUSE = 0.32          # seconds between sentences
PEAK = 0.9
QUIET_DB = -38        # below this (relative to the sentence's peak) is silence
GAP = 0.09            # a silence this long inside a sentence is a pause (a comma)


def split_sentences(text):
    # At . ! ? (and a closing quote or bracket after one), as the app splits the typed words.
    parts = re.split(r"(?<=[.!?])\s+|(?<=[.!?][\"')\]}”’*_])\s+", text.strip())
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
        ref_audio = mx.array(ref_audio)  # the same array every time: its encoding is cached

    # Calmer sampling than the model's own (temperature 0.9, no top-p): at its defaults some takes
    # came out flat and robotic; the user preferred these by ear. voice.json's "options" override.
    options = {"temperature": 0.7, "top_p": 0.8, **voice.get("options", {})}

    def speak(text):
        if locked:
            results = model.generate(text=text, ref_audio=ref_audio, ref_text=voice["reference_text"],
                                     lang_code=voice.get("lang_code", "auto"), split_pattern="\n\n\n",
                                     **options)
        else:
            results = model.generate(text=text, instruct=voice.get("instruct", ""), lang_code=voice.get("lang_code", "auto"),
                                     split_pattern="\n\n\n", **options)
        chunks = [np.asarray(r.audio, dtype=np.float32) for r in results]
        return np.concatenate(chunks) if chunks else np.zeros(1, dtype=np.float32)

    speak("Ready.")  # warm up
    mx.clear_cache()
    print(json.dumps({"ready": True, "engine": "mlx", "locked": bool(locked), "sr": sr}), flush=True)
    lines = Lines()
    while (line := lines.next()) is not None:
        try:
            req = json.loads(line)
            if req.get("cancel"):
                continue
            t0 = time.time()
            stream = bool(req.get("stream"))
            sentences = split_sentences(req["text"])
            audio, starts, offset, gain, cancelled = [], [], 0.0, None, False
            first_out = None
            for i, sentence in enumerate(sentences):
                if stream and lines.pending():
                    cancelled = True
                    break
                # Yield the GPU to the Starchart only while there's speech in hand: once what's made
                # is AHEAD seconds past what's been played (playback starts with the first part).
                # Yielding straight after a short first sentence ("Welcome back.") left the next one
                # late: a 2.4 s pause.
                if stream and req.get("yield") and first_out is not None:
                    background(offset - (time.time() - first_out) > AHEAD)
                a = speak(sentence)
                if stream:
                    # One gain for the whole reply, from its first sentence (later ones can't be waited for).
                    if gain is None:
                        peak = float(np.abs(a).max())
                        gain = PEAK / peak if peak > 1e-4 else 1.0
                    # A later, louder sentence is turned down to fit, never clipped (a clip clicks).
                    peak = float(np.abs(a).max()) * gain
                    part = a * gain * (0.95 / peak if peak > 0.95 else 1.0)
                    last = i == len(sentences) - 1
                    if not last:
                        part = np.concatenate([part, np.zeros(int(PAUSE * sr), dtype=np.float32)])
                    stem, ext = os.path.splitext(req["out"])
                    path = f"{stem}-{i}{ext}"
                    sf.write(path, part, sr, subtype="PCM_16")
                    words = word_starts(sentence, a, sr, 0.0)
                    starts.append([round(offset + w, 3) for w in words])
                    seconds = len(part) / sr
                    print(json.dumps({"part": i, "of": len(sentences), "out": path, "seconds": round(seconds, 3),
                                      "words": words}), flush=True)
                    if first_out is None:
                        first_out = time.time()
                    offset += seconds
                    continue
                if audio:
                    audio.append(np.zeros(int(PAUSE * sr), dtype=np.float32))
                    offset += PAUSE
                starts.append(word_starts(sentence, a, sr, offset))
                audio.append(a)
                offset += len(a) / sr
            background(False)
            # The model's working buffers go back to the Mac between replies (only its weights stay).
            mx.clear_cache()
            if cancelled:
                print(json.dumps({"ok": False, "cancelled": True}), flush=True)
                continue
            if not stream:
                out = np.concatenate(audio) if audio else np.zeros(1, dtype=np.float32)
                peak = float(np.abs(out).max())
                if peak > 1e-4:
                    out = out * (PEAK / peak)
                sf.write(req["out"], out, sr, subtype="PCM_16")
            print(json.dumps({"ok": True, "ms": int((time.time() - t0) * 1000), "seconds": round(offset, 3),
                              "sentences": starts, "parts": len(sentences) if stream else 0}), flush=True)
        except Exception as e:  # one bad request never stops the voice
            print(json.dumps({"ok": False, "error": f"{type(e).__name__}: {e}"}), flush=True)


class Lines:
    """Request lines from stdin, unbuffered, so a reply being made can see that another line has
    arrived (pending) and stop."""

    def __init__(self):
        self.buffer = b""

    def _fill(self, timeout):
        import select
        if select.select([0], [], [], timeout)[0]:
            chunk = os.read(0, 65536)
            if not chunk:
                return False
            self.buffer += chunk
        return True

    def pending(self):
        if b"\n" not in self.buffer:
            self._fill(0)
        return b"\n" in self.buffer

    def next(self):
        while b"\n" not in self.buffer:
            if not self._fill(None):
                rest, self.buffer = self.buffer, b""
                return rest.decode() if rest.strip() else None
        line, self.buffer = self.buffer.split(b"\n", 1)
        return line.decode()
