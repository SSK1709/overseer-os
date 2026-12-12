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
CHUNK = 1.0          # seconds of speech per piece while the first sentence is streamed
CHAR_SECONDS = 0.065  # about how long a character takes to say
PIECES_FROM = 45     # characters: unwarmed, a shorter first sentence is made whole (pieces cost more
                     # than they save cold: "Welcome back, Shay." took 7.0 s in pieces, 3.7 s whole).
                     # Once warmed, every first part goes in pieces: a short first clause made whole
                     # waited for the next part too ("Saturn is…": 7.8 s before a word).
GO_MARGIN = 0.3      # seconds of speech to spare when deciding the voice can start on a piece
QUIET_DB = -38        # below this (relative to the sentence's peak) is silence
GAP = 0.09            # a silence this long inside a sentence is a pause (a comma)


CLOSERS = "\"')]}”’*_"
SHORT = 40            # a part this short joins the next sentence (short ones come out flat and robotic)
LONG = 90             # past this many characters, a sentence also breaks at its next , ; : —


FIRST = 16     # the first part ends at its first sentence end past this many characters
FIRST_CLAUSE = 40   # ...or, in a sentence longer than LONG, at a clause mark past this many
TAIL = 25      # ...leaving at least this much of the sentence, not opening on a joining word
JOINERS = {"and", "but", "or", "so", "nor", "yet", "which", "who", "that", "because", "while",
           "then", "with", "to", "for", "of"}


def split_parts(text):
    """(part, ends_sentence): at . ! ? (a closing quote or bracket may follow), at each line break,
    never shorter than SHORT characters (a short sentence joins the next one: the model makes
    short ones flat and robotic), and in a long sentence at the next clause mark, so no part takes
    long to make (a bullet list with no full stops was one part, and the next one arrived 8 s late).

    The first part ends at its first sentence end past FIRST characters, so it's made quickly and
    he starts talking soon. It ends at a clause mark only in a sentence longer than LONG, past
    FIRST_CLAUSE characters, and only where the rest of the sentence is at least TAIL long and
    doesn't open on a joining word ("and", "which"…). Each part is made on its own and read as a
    whole utterance, so a fragment like "and 3 things changed while you were gone." came out
    robotic and pitched down 4-5 semitones (the greeting, cut at its first comma). Short parts
    throughout sounded flatter and about 14% slower. The app finds where each part starts from
    the word counts the parts carry, so this split needn't be mirrored there."""
    def core(w):
        return w.rstrip(CLOSERS)

    def ends(w):
        return core(w).endswith((".", "!", "?"))

    out = []
    for line in text.split("\n"):
        ws = line.split()
        words, n = [], 0
        for k, w in enumerate(ws):
            words.append(w)
            n += len(w) + 1
            end = ends(w)
            clause = core(w).endswith((",", ";", ":", "—"))
            if not out:
                if end and n >= FIRST:
                    out.append((" ".join(words), True))
                    words, n = [], 0
                elif clause and n >= FIRST_CLAUSE:
                    rest = []
                    for r in ws[k + 1:]:
                        rest.append(r)
                        if ends(r):
                            break
                    tail = sum(len(r) + 1 for r in rest)
                    joiner = bool(rest) and core(rest[0]).lower().strip(",;:—") in JOINERS
                    if n + tail > LONG and tail >= TAIL and not joiner:
                        out.append((" ".join(words), False))
                        words, n = [], 0
                continue
            if end and n < SHORT:
                continue
            if end or (n >= LONG and clause):
                out.append((" ".join(words), end))
                words, n = [], 0
        if words:
            out.append((" ".join(words), True))
    return out


def split_sentences(text):
    return [p for p, _ in split_parts(text)]


def frames_db(a, sr, hop=0.01):
    n = max(1, int(hop * sr))
    count = max(1, len(a) // n)
    rms = np.sqrt(np.mean(a[: count * n].reshape(count, n) ** 2, axis=1) + 1e-12)
    return 20 * np.log10(rms / (rms.max() + 1e-12)), hop


def piece_gain(a):
    """One gain for the whole reply, from its first piece: a quiet start isn't boosted past 2.5x."""
    return PEAK / max(float(np.abs(a).max()), PEAK / 2.5)


def soft_limit(a, knee=0.8):
    """Peaks above the knee are rounded off towards 0.95, never clipped (a clip clicks), and the
    level below the knee is untouched, so pieces of one sentence don't change volume."""
    over = np.abs(a) > knee
    if not over.any():
        return a
    out = a.copy()
    m = np.abs(a[over])
    out[over] = np.sign(a[over]) * (knee + 0.15 * np.tanh((m - knee) / 0.15))
    return out


def may_start(have, estimate, pause, nxt, rate):
    """Can the voice start now, on a piece of the first sentence, without a gap before the next?
    The rest of this sentence (estimated) and the next one are made at `rate` seconds per second
    of speech; the first sentence and its pause must last that long, with GO_MARGIN to spare."""
    rest = max(0.0, estimate - have)
    return estimate + pause >= (rest + nxt) * rate + GO_MARGIN


def spread_words(sentence, seconds):
    """Rough word starts for a sentence still being made: spread by length over its estimated length."""
    words = sentence.split()
    weights = [max(1, len(re.sub(r"\W", "", w))) + 1 for w in words]
    total, t, starts = sum(weights) or 1, 0.0, []
    for w in weights:
        starts.append(round(t, 3))
        t += seconds * w / total
    return starts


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

    def speak(text, pieces=False):
        extra = {"stream": True, "streaming_interval": CHUNK} if pieces else {}
        if locked:
            results = model.generate(text=text, ref_audio=ref_audio, ref_text=voice["reference_text"],
                                     lang_code=voice.get("lang_code", "auto"), split_pattern="\n\n\n",
                                     **options, **extra)
        else:
            results = model.generate(text=text, instruct=voice.get("instruct", ""), lang_code=voice.get("lang_code", "auto"),
                                     split_pattern="\n\n\n", **options, **extra)
        if pieces:
            return (np.asarray(r.audio, dtype=np.float32) for r in results)
        chunks = [np.asarray(r.audio, dtype=np.float32) for r in results]
        return np.concatenate(chunks) if chunks else np.zeros(1, dtype=np.float32)

    # No warm-up of its own: the app asks for one ({"warm": true}) when it loads the voice ahead of
    # a reply (while a question is typed or the AI thinks). Each way of making speech (whole, in
    # pieces) is slow the first time; unwarmed, the first reply could pause ~1 s between sentences.
    print(json.dumps({"ready": True, "engine": "mlx", "locked": bool(locked), "sr": sr}), flush=True)
    lines = Lines()
    warmed = set()
    while (line := lines.next()) is not None:
        try:
            req = json.loads(line)
            if req.get("cancel"):
                continue
            if req.get("warm"):
                t0 = time.time()
                for pieces in (True, False):
                    if pieces in warmed or lines.pending():
                        continue
                    # Short, and the piece run stops if the real reply comes in: the warm-up
                    # mustn't hold up the answer it's for.
                    out = speak("Hm, right.", pieces=pieces)
                    stopped = False
                    for _ in (out if pieces else [out]):
                        if lines.pending():
                            stopped = True
                            break
                    if not stopped:
                        warmed.add(pieces)
                mx.clear_cache()
                print(json.dumps({"ok": True, "warm": len(warmed) == 2, "ms": int((time.time() - t0) * 1000)}), flush=True)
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
                if stream and i == 0 and (True in warmed or len(sentence) >= PIECES_FROM):
                    # The first sentence goes out in ~1 s pieces as it's made: a whole long sentence
                    # took 3.6-5 s before any sound; the first piece is ready in about 0.6 s.
                    stem, ext = os.path.splitext(req["out"])
                    last = len(sentences) == 1
                    pause = 0 if last else (PAUSE if split[0][1] else CLAUSE_PAUSE)
                    nxt = round(len(sentences[1]) * CHAR_SECONDS, 2) if not last else 0
                    estimate = len(sentence) * CHAR_SECONDS
                    made_pieces, k, first_piece = [], 0, None
                    for c in speak(sentence, pieces=True):
                        if lines.pending():
                            cancelled = True
                            break
                        if gain is None:
                            gain = piece_gain(c)
                        made_pieces.append(c)
                        part = soft_limit(c * gain)
                        path = f"{stem}-0-{k}{ext}"
                        sf.write(path, part, sr, subtype="PCM_16")
                        seconds = len(part) / sr
                        offset += seconds
                        now = time.time()
                        if first_piece is None:
                            first_piece, first_len = now, seconds
                            rate = slow[False]
                        else:
                            rate = (now - first_piece) / max(offset - first_len, 0.1)
                        print(json.dumps({"part": 0, "chunk": k, "of": len(sentences), "out": path,
                                          "seconds": round(seconds, 3), "next": nxt,
                                          "go": may_start(offset, estimate, pause, nxt, rate),
                                          "words": spread_words(sentence, estimate)}), flush=True)
                        if first_out is None:
                            first_out = now
                        k += 1
                    if cancelled:
                        break
                    a = np.concatenate(made_pieces) if made_pieces else np.zeros(1, dtype=np.float32)
                    made = len(a) / sr
                    if made > 0.3:
                        slow[False] = 0.6 * slow[False] + 0.4 * (time.time() - began_at) / made
                    if pause:
                        path = f"{stem}-0-{k}{ext}"
                        sf.write(path, np.zeros(int(pause * sr), dtype=np.float32), sr, subtype="PCM_16")
                        offset += pause
                        print(json.dumps({"part": 0, "chunk": k, "of": len(sentences), "out": path,
                                          "seconds": pause, "next": nxt, "go": False}), flush=True)
                    # The sentence's real word timing, now that all of it is made (pieces carried an estimate).
                    words = word_starts(sentence, a, sr, 0.0)
                    starts.append(words)
                    print(json.dumps({"part": 0, "of": len(sentences), "out": f"{stem}-0{ext}", "timing": True,
                                      "words": words, "next": nxt}), flush=True)
                    continue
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
