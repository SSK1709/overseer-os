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
a part is made at background priority, so the Starchart keeps the GPU, whenever enough speech is
already made and not yet played to cover making it at background speed, plus MARGIN),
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


def gentle_disk():
    """Our disk reads give way to everyone else's (IOPOL_UTILITY). Loading the model reads 2.9 GB;
    at normal priority, with the Mac short of memory, the Starchart's music starved and ticked like
    a Geiger counter while the greeting waited."""
    try:
        import ctypes
        ctypes.CDLL(None).setiopolicy_np(ctypes.c_int(0), ctypes.c_int(0), ctypes.c_int(4))  # disk, process, utility
    except Exception:
        pass


def background(on):
    try:
        os.setpriority(PRIO_DARWIN_PROCESS, 0, PRIO_DARWIN_BG if on else 0)
    except OSError:
        pass


MARGIN = 1.5         # seconds of speech still in hand when a part made in the background is done
PAUSE = 0.32          # seconds between sentences
CLAUSE_PAUSE = 0.12   # between the parts of a long sentence split at a comma
PEAK = 0.9
QUIET_DB = -38        # below this (relative to the sentence's peak) is silence
GAP = 0.09            # a silence this long inside a sentence is a pause (a comma)


CLOSERS = "\"')]}”’*_"
SHORT = 40            # a part this short joins the next sentence (short ones come out flat and robotic)
LONG = 90             # past this many characters, a sentence also breaks at its next , ; : —


FIRST = 16     # the first part may end at a clause or sentence mark past this many characters
OPENING = 32   # …and past this many at a phrase start (below) when no mark has come
GROW = 1.3     # later parts' limits grow by this much over the longest part so far
# Words a phrase often starts with: while the parts are still short, a part may end just before one.
PHRASE_STARTS = {"and", "but", "so", "who", "which", "that", "because", "while", "with", "for",
                 "at", "when", "where", "if", "from", "about"}


def split_parts(text):
    """(part, ends_sentence): at . ! ? (a closing quote or bracket may follow), at each line break,
    never shorter than SHORT characters (a short sentence joins the next one: the model makes
    short ones flat and robotic), and in a long sentence at the next clause mark, so no part takes
    long to make (a bullet list with no full stops was one part, and the next one arrived 8 s late).

    Short first, then growing: the first part ends near OPENING characters, so it's made in about
    two seconds and he starts talking soon; each later part may be at most about GROW times the
    longest so far, so (made faster than it's spoken) it's ready before the one playing ends.
    While the limit is under LONG, a part may end before a phrase start when no punctuation has
    come; past it the usual limits hold. The app finds where each part starts from the word
    counts the parts carry, so this split needn't be mirrored there."""
    out = []
    cap = None
    for line in text.split("\n"):
        tokens = line.split()
        words, n = [], 0
        for i, w in enumerate(tokens):
            words.append(w)
            n += len(w) + 1
            core = w.rstrip(CLOSERS)
            end = core.endswith((".", "!", "?"))
            clause = core.endswith((",", ";", ":", "—"))
            if cap is None:
                short = long = FIRST
                limit = OPENING
            else:
                short, long, limit = min(SHORT, cap * 0.5), min(LONG, cap), cap
            following = tokens[i + 1].lower().strip("\"'(“‘") if i + 1 < len(tokens) else None
            # Before a phrase start, once most of the way to the limit (the next one may come late).
            phrase = (limit < LONG and n >= 0.6 * limit and following in PHRASE_STARTS
                      and len(tokens) - i - 1 >= 3)
            if end and n < short:
                continue
            if end or (n >= long and clause) or phrase:
                out.append((" ".join(words), end))
                # At least 40 before growing: a run of tiny parts sounds clipped.
                cap = max(cap or 0, n, 40) * GROW
                words, n = [], 0
        if words:
            out.append((" ".join(words), True))
            cap = max(cap or 0, n, 40) * GROW
    return out


def split_sentences(text):
    return [p for p, _ in split_parts(text)]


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
    gentle_disk()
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

    # No warm-up: the helper only starts when a reply is waiting (it isn't pre-loaded), and the
    # first reply warms it as well as a throwaway sentence would, a second sooner.
    print(json.dumps({"ready": True, "engine": "mlx", "locked": bool(locked), "sr": sr}), flush=True)
    lines = Lines()
    while (line := lines.next()) is not None:
        try:
            req = json.loads(line)
            if req.get("cancel"):
                continue
            t0 = time.time()
            stream = bool(req.get("stream"))
            split = split_parts(req["text"])
            sentences = [p for p, _ in split]
            audio, starts, offset, gain, cancelled = [], [], 0.0, None, False
            first_out = None
            slow = {False: 0.8, True: 2.5}     # seconds to make a second of speech, normal / background
            for i, sentence in enumerate(sentences):
                if stream and lines.pending():
                    cancelled = True
                    break
                # Yield the GPU to the Starchart only when there's speech enough in hand to make the
                # next part at background speed and still have MARGIN left (playback starts with the
                # first part). Background speed is learnt as it goes: with the Starchart drawing it
                # can be several times slower, and a fixed 4 s lead left an 8 s pause.
                bg = False
                if stream and req.get("yield") and first_out is not None:
                    ahead = offset - (time.time() - first_out)
                    bg = ahead - len(sentence) * 0.065 * slow[True] > MARGIN
                    background(bg)
                began_at = time.time()
                a = speak(sentence)
                made = len(a) / sr
                if made > 0.3:
                    took = (time.time() - began_at) / made
                    slow[bg] = max(took, 0.6 * slow[bg] + 0.4 * took) if bg else 0.6 * slow[bg] + 0.4 * took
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
                        pause = PAUSE if split[i][1] else CLAUSE_PAUSE
                        part = np.concatenate([part, np.zeros(int(pause * sr), dtype=np.float32)])
                    stem, ext = os.path.splitext(req["out"])
                    path = f"{stem}-{i}{ext}"
                    sf.write(path, part, sr, subtype="PCM_16")
                    words = word_starts(sentence, a, sr, 0.0)
                    starts.append([round(offset + w, 3) for w in words])
                    seconds = len(part) / sr
                    # "next": about how long the next part will be, so the app can hold its start
                    # until there's enough speech in hand to cover making it.
                    nxt = round(len(sentences[i + 1]) * 0.065, 2) if i + 1 < len(sentences) else 0
                    print(json.dumps({"part": i, "of": len(sentences), "out": path, "seconds": round(seconds, 3),
                                      "words": words, "next": nxt}), flush=True)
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
