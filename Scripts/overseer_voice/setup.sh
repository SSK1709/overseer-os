#!/bin/zsh
# Overseer OS: set up the Overseer's voice (Ask the Overseer, step 5).
#
#   Scripts/overseer_voice/setup.sh path/to/your-rvc-v2-model.zip   (or a folder with .pth/.index)
#
# Builds ~/Library/Application Support/SentientOS/Voice:
#   env/      a private Python 3.12 environment (torch, transformers, numpy, scipy, soundfile,
#             librosa, faiss-cpu) from PyPI
#   weights/  rmvpe.pt (Hugging Face lj1995/VoiceConversionWebUI) and ContentVec
#             (Hugging Face lengyue233/content-vec-best)
#   rvc/      RVC's inference code (MIT, github.com/RVC-Project/Retrieval-based-Voice-Conversion-WebUI)
#   model/    your voice model, copied here. None ships with Overseer OS: bring your own.
#   overseer_voice.py, the helper the app runs (offline).
# About 700 MB. Run it again to update the helper or swap the model.
set -euo pipefail
V="$HOME/Library/Application Support/SentientOS/Voice"
HERE="${0:A:h}"
PY="$(command -v python3.12 || true)"
[[ -n "$PY" ]] || { echo "Needs python3.12 (brew install python@3.12)"; exit 1; }
mkdir -p "$V/weights" "$V/rvc" "$V/model"

if [[ ! -x "$V/env/bin/python" ]]; then
  "$PY" -m venv "$V/env"
  "$V/env/bin/pip" install -q --upgrade pip
fi
"$V/env/bin/pip" install -q torch transformers numpy scipy soundfile librosa faiss-cpu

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

cp "$HERE/overseer_voice.py" "$V/overseer_voice.py"

if [[ $# -ge 1 ]]; then
  rm -rf "$V/model"; mkdir -p "$V/model"
  if [[ -d "$1" ]]; then cp -R "$1"/. "$V/model/"; else unzip -q -o "$1" -d "$V/model"; fi
fi
ls "$V"/model/**/*.pth(N) >/dev/null 2>&1 && [[ -n "$(ls "$V"/model/**/*.pth(N))" ]] \
  || echo "No .pth model yet: run again with your RVC v2 model (zip or folder)."
echo "Voice ready in $V"
