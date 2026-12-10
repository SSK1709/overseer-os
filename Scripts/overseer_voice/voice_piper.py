"""
Overseer OS: the Overseer's voice, Piper engine (Ask the Overseer, step 5). Run by overseer_voice.py
when the chosen model is a Piper voice (`*.onnx` + `*.onnx.json`).

Request:  {"text": "Welcome back, Operator.", "out": "/path/voice.wav"}
Answer:   {"ok": true, "ms": 410, "seconds": 1.9, "sentences": [[0.03, 0.61], ...]}

`sentences` holds, per sentence Piper spoke, the start of each word in seconds from the start of
the whole file, so the typing can follow the voice. Piper only reports timings when the model
outputs each sound's length; many exported models compute it but don't output it, so on first
load the helper writes a copy of the model with that output added (`*.timed.onnx`, beside the
original, which is left as it is). Without it, `sentences` is empty and the app spreads the words
over the audio.

Safety: ONNX models are computation graphs, not pickles: loading one runs no Python.
"""

import glob
import json
import os
import sys
import time

import numpy as np
import soundfile as sf

from piper_tts import PiperVoice, SynthesisConfig

# Smoothing. Piper normalises each sentence to full scale on its own (so short ones jump louder) and
# leaves only ~120 ms between sentences (less than at a comma): the reply is normalised once instead,
# sentences get a real pause with soft edges, and sound lengths and timbre vary less.
SMOOTH = SynthesisConfig(noise_scale=0.5, noise_w_scale=0.5, normalize_audio=False)
SENTENCE_PAUSE = 0.35  # seconds between sentences
FADE = 0.008           # seconds faded in and out at each sentence's edges
PEAK = 0.85            # the whole reply's loudest sample

# Phonemes that aren't the sound of a word: sentence marks, pauses and punctuation.
BOUNDARY = {" ", "^", "$", "_"}
QUIET = BOUNDARY | set(",.;:!?—–-…\"'()")


def timed_model(path):
    """The model with each sound's length as a second output (made once, if it can be)."""
    if path.endswith(".timed.onnx"):
        return path
    timed = path[: -len(".onnx")] + ".timed.onnx"
    if os.path.exists(timed) and os.path.exists(timed + ".json"):
        return timed
    try:
        import onnx
        import shutil
        m = onnx.load(path)
        if len(m.graph.output) >= 2:
            return path
        ceil = [n for n in m.graph.node if n.op_type == "Ceil"]
        if len(ceil) != 1:
            return path
        m.graph.output.append(onnx.helper.make_tensor_value_info(ceil[0].output[0], onnx.TensorProto.FLOAT, None))
        onnx.save(m, timed)
        shutil.copy(path + ".json", timed + ".json")
        return timed
    except Exception as e:  # no onnx package, or an unusual graph: speak without timings
        print(f"no word timings: {type(e).__name__}: {e}", file=sys.stderr)
        return path


def word_starts(chunk, offset):
    """Each word's start (seconds from the file's start) in one spoken chunk."""
    if not chunk.phoneme_alignments:
        return []
    starts, t, boundary = [], 0, True
    for a in chunk.phoneme_alignments:
        if a.phoneme in BOUNDARY:
            boundary = True
        elif a.phoneme not in QUIET and boundary:
            starts.append(round(offset + t / chunk.sample_rate, 3))
            boundary = False
        t += a.num_samples
    return starts


def main(model_dir):
    models = [p for p in glob.glob(os.path.join(model_dir, "**", "*.onnx"), recursive=True)
              if not p.endswith(".timed.onnx")]
    if not models:
        raise SystemExit(f"No Piper model (.onnx) in {model_dir}")
    voice = PiperVoice.load(timed_model(sorted(models)[0]))
    list(voice.synthesize("Ready.", include_alignments=True))  # warm up
    print(json.dumps({"ready": True, "engine": "piper", "sr": voice.config.sample_rate}), flush=True)
    for line in sys.stdin:
        try:
            req = json.loads(line)
            t0 = time.time()
            sr = voice.config.sample_rate
            audio, sentences, offset = [], [], 0.0
            for chunk in voice.synthesize(req["text"], SMOOTH, include_alignments=True):
                if audio:
                    audio.append(np.zeros(int(SENTENCE_PAUSE * sr), dtype=np.float32))
                    offset += SENTENCE_PAUSE
                sentences.append(word_starts(chunk, offset))
                a = chunk.audio_float_array.astype(np.float32).copy()
                n = min(int(FADE * sr), len(a) // 2)
                if n > 0:
                    ramp = np.linspace(0, 1, n, dtype=np.float32)
                    a[:n] *= ramp
                    a[-n:] *= ramp[::-1]
                audio.append(a)
                offset += len(a) / sr
            out = np.concatenate(audio) if audio else np.zeros(1, dtype=np.float32)
            peak = float(np.abs(out).max())
            if peak > 1e-4:
                out = out * (PEAK / peak)
            sf.write(req["out"], out, voice.config.sample_rate, subtype="PCM_16")
            print(json.dumps({"ok": True, "ms": int((time.time() - t0) * 1000), "seconds": round(offset, 3),
                              "sentences": sentences}), flush=True)
        except Exception as e:  # one bad request never stops the voice
            print(json.dumps({"ok": False, "error": f"{type(e).__name__}: {e}"}), flush=True)
