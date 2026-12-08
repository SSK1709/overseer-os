#!/usr/bin/env python3
"""Synthesise the Starchart's ⌘-click "mark" cue (UIStarchartMark.wav).

A soft, rising two-note crystalline chime (E6 then B6, 55 ms apart). Each note is a bell: a sine
fundamental with a quiet inharmonic partial (2.76×), a 5 ms attack and an exponential decay.
A faint low pulse under the first note gives it body, and a few detuned, delayed echoes panned
apart make a short airy tail. 48 kHz, 16-bit stereo, like the other Starchart cues.

Run from the repo root:  python3 Scripts/make_starchart_mark_sound.py
Writes: Sentient OS macOS/Views/Knowledge/Graph/Sounds/UIStarchartMark.wav
"""
import math
import struct
import wave
from pathlib import Path

RATE = 48_000
LENGTH = 1.1  # seconds
OUT = Path(__file__).resolve().parent.parent / "Sentient OS macOS/Views/Knowledge/Graph/Sounds/UIStarchartMark.wav"


def bell(t: float, freq: float, decay: float) -> float:
    if t < 0:
        return 0.0
    attack = min(1.0, t / 0.005)
    env = attack * math.exp(-t / decay)
    return env * (math.sin(2 * math.pi * freq * t)
                  + 0.22 * math.sin(2 * math.pi * freq * 2.76 * t) * math.exp(-t / (decay * 0.35)))


def dry(t: float, detune: float = 1.0) -> float:
    s = 0.55 * bell(t, 1318.5 * detune, 0.28)            # E6
    s += 0.48 * bell(t - 0.055, 1975.5 * detune, 0.34)   # B6
    if t >= 0:                                           # a soft low pulse for body
        s += 0.18 * math.sin(2 * math.pi * 330 * t) * math.exp(-t / 0.05) * min(1.0, t / 0.004)
    return s


# Echoes: (delay s, gain, pan -1…1, detune)
ECHOES = [(0.075, 0.22, -0.6, 1.003), (0.135, 0.16, 0.6, 0.997), (0.21, 0.10, -0.3, 1.002), (0.30, 0.06, 0.4, 0.998)]

frames = []
peak = 0.0
samples = []
for i in range(int(RATE * LENGTH)):
    t = i / RATE
    d = dry(t)
    left = right = d
    for delay, gain, pan, det in ECHOES:
        e = gain * dry(t - delay, det)
        left += e * (1 - pan) / 2 * 2 * 0.5
        right += e * (1 + pan) / 2 * 2 * 0.5
    fade = min(1.0, (LENGTH - t) / 0.15)                 # no click at the end
    samples.append((left * fade, right * fade))
    peak = max(peak, abs(left), abs(right))

gain = 10 ** (-6 / 20) / peak                            # peak at -6 dBFS
with wave.open(str(OUT), "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(RATE)
    w.writeframes(b"".join(struct.pack("<hh", int(l * gain * 32767), int(r * gain * 32767)) for l, r in samples))
print("wrote", OUT)
