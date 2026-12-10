#!/bin/zsh
# Overseer OS: set up the Overseer's voice (Ask the Overseer, step 5).
#
#   Scripts/overseer_voice/setup.sh path/to/model.zip-or-folder [name]
#
# The model can be Kokoro (a folder with config.json, kokoro-v1_0.pth and voices/*.pt, from
# Hugging Face hexgrad/Kokoro-82M, Apache-2.0: natural, several voices), a Piper voice (.onnx +
# .onnx.json: speaks text itself, light), a large MLX model (a folder with model/ from Hugging
# Face mlx-community, e.g. Qwen3-TTS-12Hz-1.7B-VoiceDesign-8bit, plus a voice.json describing the
# voice; it runs in its own environment, env-mlx, with mlx-audio) or an RVC v2
# model (.pth + .index: converts macOS's speech into its voice). It's installed as models/<name>
# (the zip's or folder's name by default) and chosen in Settings -> Sidekick -> Ask the Overseer.
#
# Builds ~/Library/Application Support/SentientOS/Voice:
#   env/      a private Python 3.12 environment (torch, transformers, numpy, scipy, soundfile,
#             librosa, faiss-cpu, piper-tts, onnx, kokoro) from PyPI, and spaCy's small English
#             model (en_core_web_sm, from spaCy's GitHub releases), which Kokoro's pronunciation
#             needs and would otherwise try to fetch while speaking
#   weights/  rmvpe.pt (Hugging Face lj1995/VoiceConversionWebUI) and ContentVec
#             (Hugging Face lengyue233/content-vec-best)
#   rvc/      RVC's inference code (MIT, github.com/RVC-Project/Retrieval-based-Voice-Conversion-WebUI)
#   models/   your voice models, one folder each. None ships with Overseer OS: bring your own.
#   overseer_voice.py (+ voice_piper.py, voice_rvc.py), the helper the app runs (offline).
# About 700 MB. Run it again to update the helper or swap the model.
set -euo pipefail
V="$HOME/Library/Application Support/SentientOS/Voice"
HERE="${0:A:h}"
PY="$(command -v python3.12 || true)"
[[ -n "$PY" ]] || { echo "Needs python3.12 (brew install python@3.12)"; exit 1; }
mkdir -p "$V/weights" "$V/rvc" "$V/models"

if [[ ! -x "$V/env/bin/python" ]]; then
  "$PY" -m venv "$V/env"
  "$V/env/bin/pip" install -q --upgrade pip
fi
"$V/env/bin/pip" install -q torch transformers numpy scipy soundfile librosa faiss-cpu piper-tts onnx kokoro
"$V/env/bin/python" -I -c "import en_core_web_sm" 2>/dev/null || "$V/env/bin/python" -I -m spacy download -q en_core_web_sm

[[ -s "$V/weights/rmvpe.pt" ]] || curl -sSfL -o "$V/weights/rmvpe.pt" \
  https://huggingface.co/lj1995/VoiceConversionWebUI/resolve/main/rmvpe.pt
[[ -s "$V/weights/contentvec/pytorch_model.bin" ]] || "$V/env/bin/python" -I -c "
import sys; from huggingface_hub import snapshot_download
snapshot_download('lengyue233/content-vec-best', local_dir=sys.argv[1])" "$V/weights/contentvec"

B=https://raw.githubusercontent.com/RVC-Project/Retrieval-based-Voice-Conversion-WebUI/main
for f in infer/module/models.py infer/module/attentions.py infer/module/commons.py \
         infer/module/modules.py infer/module/transforms.py infer/rmvpe.py LICENSE; do
  [[ -s "$V/rvc/${f:t}" ]] || curl -sSfL -o "$V/rvc/${f:t}" "$B/$f"
done

cp "$HERE"/{overseer_voice.py,voice_kokoro.py,voice_mlx.py,voice_piper.py,voice_rvc.py} "$V/"

# Large MLX models get their own environment, so their packages can't clash with the rest.
if [[ -n "$(print -l "$V"/models/*/voice.json(N))" || "${1:-}" == *mlx* ]]; then
  [[ -x "$V/env-mlx/bin/python" ]] || "$PY" -m venv "$V/env-mlx"
  "$V/env-mlx/bin/pip" install -q mlx-audio soundfile
fi

# An older setup kept one model in model/: it becomes models/<its folder>.
if [[ -d "$V/model" ]]; then mv "$V/model" "$V/models/$(ls "$V/model" | head -1 | tr '[:upper:]' '[:lower:]')"; fi

if [[ $# -ge 1 ]]; then
  NAME="${2:-${${1:t}:r}}"; NAME="${NAME:l}"
  rm -rf "$V/models/$NAME"; mkdir -p "$V/models/$NAME"
  if [[ -d "$1" ]]; then cp -R "$1"/. "$V/models/$NAME/"; else unzip -q -o "$1" -d "$V/models/$NAME"; fi
  # Training checkpoints aren't needed to speak, and are pickles: not kept.
  find "$V/models/$NAME" -name '*.ckpt' -delete
fi
[[ -n "$(print -l "$V"/models/*/**/*.(onnx|pth)(N))" ]] \
  || echo "No voice model yet: run again with a Kokoro, Piper (.onnx) or RVC v2 (.pth) model, zip or folder."
echo "Voice ready in $V"
