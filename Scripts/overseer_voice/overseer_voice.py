"""
Overseer OS: the Overseer's voice helper (Ask the Overseer, step 5).

The app runs this as a long-lived process, `python -I overseer_voice.py <model folder>`, offline.
It picks the engine from what's in the folder:

- a Piper model (`*.onnx` with its `.onnx.json`): text straight to speech, with each word's start
  (voice_piper.py). Light: no PyTorch.
- Kokoro (`config.json`, `kokoro*.pth`, `voices/*.pt`): natural text-to-speech, one folder with
  several voices, chosen per request (voice_kokoro.py).
- a large MLX model (`model/` + `voice.json`, e.g. Qwen3-TTS VoiceDesign): a voice designed from
  a description, run with the separate env-mlx environment (voice_mlx.py).
- an RVC v2 model (`*.pth`): converts the speech engine's audio into the model's voice
  (voice_rvc.py).

Both read one JSON request per line on stdin, answer one JSON line each, and print
{"ready": true, ...} once loaded. Everything lives in ~/Library/Application Support/SentientOS/Voice
(see setup.sh). No voice model ships with the fork.

Doc: Sentient OS macOS/Overseer/Ask/Documentation - Ask the Overseer.md (The voice)
"""

import glob
import os
import sys

VOICE = os.path.expanduser("~/Library/Application Support/SentientOS/Voice")
# -I leaves the script's folder off the path: the engines sit beside this file.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

if __name__ == "__main__":
    model_dir = sys.argv[1]
    if os.path.exists(os.path.join(model_dir, "voice.json")):
        import voice_mlx as engine
    elif glob.glob(os.path.join(model_dir, "kokoro*.pth")) and os.path.isdir(os.path.join(model_dir, "voices")):
        import voice_kokoro as engine
    elif glob.glob(os.path.join(model_dir, "**", "*.onnx"), recursive=True):
        import voice_piper as engine
    else:
        import voice_rvc as engine
    engine.main(model_dir)
