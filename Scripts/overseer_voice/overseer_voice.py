"""
Overseer OS: the Overseer's voice converter (Ask the Overseer, step 5).

Turns ordinary text-to-speech audio into a voice from an RVC v2 model the user supplies. It runs
as a long-lived helper the app starts (models stay loaded between replies) and reads one JSON
request per line on stdin:

    {"in": "/path/tts.wav", "out": "/path/voiced.wav", "pitch": 0}

and answers one JSON line per request: {"ok": true, "ms": 812, "seconds": 3.4} or
{"ok": false, "error": "..."}. Conversion keeps timing, so word timings from the speech engine
still hold for the converted audio.

Everything lives in ~/Library/Application Support/SentientOS/Voice (see setup.sh): the Python
environment, RVC's inference code (MIT, RVC-Project), RMVPE (pitch), ContentVec (speech
features) and the user's model in model/. No voice model ships with the fork.

Safety: every checkpoint is loaded with torch.load(weights_only=True); model files are pickles,
and weights-only loading refuses anything but tensors and plain values.

Doc: Sentient OS macOS/Overseer/Ask/Documentation - Ask the Overseer.md (The voice)
"""

import functools
import glob
import json
import os
import sys
import time
import types

VOICE = os.path.expanduser("~/Library/Application Support/SentientOS/Voice")

import numpy as np
import torch
import torch.nn.functional as F
import soundfile as sf
from scipy.signal import resample_poly

# Weights only, always (RVC's own loaders call torch.load without it).
torch.load = functools.partial(torch.load, weights_only=True)

# RVC's files import their siblings as `infer.module.*` and a CUDA helper; point those at the
# copies in Voice/rvc and a plain stand-in.
sys.path.insert(0, os.path.join(VOICE, "rvc"))
for name in ("infer", "infer.module", "tools"):
    sys.modules.setdefault(name, types.ModuleType(name))
cuda_graph = types.ModuleType("tools.cuda_graph")
cuda_graph.run_cuda_graph = lambda model, key, fn, *args: fn(*args)
sys.modules["tools.cuda_graph"] = cuda_graph
import commons, transforms  # noqa: E402
sys.modules["infer.module.commons"] = commons
sys.modules["infer.module.transforms"] = transforms
import modules  # noqa: E402
sys.modules["infer.module.modules"] = modules
import attentions  # noqa: E402
sys.modules["infer.module.attentions"] = attentions
for m in (commons, transforms, modules, attentions):
    setattr(sys.modules["infer.module"], m.__name__, m)
from models import SynthesizerTrnMs768NSFsid  # noqa: E402
from rmvpe import RMVPE  # noqa: E402
from transformers import HubertModel  # noqa: E402

SR16 = 16000
PAD = 0.4  # seconds of reflected audio on each side, trimmed after (avoids clicks at the edges)
INDEX_RATE = 0.6  # how much of the model's own timbre (retrieved features) to mix in
PROTECT = 0.33  # keeps consonants and breaths (unpitched frames) closer to the source


def device():
    return "mps" if torch.backends.mps.is_available() else "cpu"


class Voice:
    def __init__(self, model_dir):
        pths = sorted(glob.glob(os.path.join(model_dir, "**", "*.pth"), recursive=True))
        if not pths:
            raise SystemExit("no .pth model in " + model_dir)
        cpt = torch.load(pths[0], map_location="cpu")
        if cpt.get("version") != "v2" or not cpt.get("f0"):
            raise SystemExit("only RVC v2 models with pitch are supported")
        self.dev = device()
        self.tgt_sr = cpt["config"][-1]
        config = list(cpt["config"])
        config[-3] = cpt["weight"]["emb_g.weight"].shape[0]
        net = SynthesizerTrnMs768NSFsid(*config, is_half=False)
        del net.enc_q
        net.load_state_dict(cpt["weight"], strict=False)
        self.net = net.eval().to(self.dev)
        self.hubert = HubertModel.from_pretrained(os.path.join(VOICE, "weights", "contentvec")).eval().to(self.dev)
        self.rmvpe = RMVPE(os.path.join(VOICE, "weights", "rmvpe.pt"), is_half=False, device="cpu")
        # The model's index, as a plain array: faiss and torch each bring their own OpenMP and
        # clash in one process, so faiss reads it once in a subprocess and it's cached as .npy.
        self.big = None
        idx = sorted(glob.glob(os.path.join(model_dir, "**", "*.index"), recursive=True))
        if idx:
            cache = idx[0] + ".npy"
            if not os.path.exists(cache) or os.path.getmtime(cache) < os.path.getmtime(idx[0]):
                import subprocess
                subprocess.run([sys.executable, "-I", "-c",
                                "import sys, faiss, numpy as np; i = faiss.read_index(sys.argv[1]); "
                                "np.save(sys.argv[2], i.reconstruct_n(0, i.ntotal))", idx[0], cache], check=True)
            self.big = torch.from_numpy(np.load(cache, allow_pickle=False)).float().to(self.dev)

    @torch.no_grad()
    def convert(self, audio16, pitch=0):
        pad = int(PAD * SR16)
        audio = np.pad(audio16, (pad, pad), mode="reflect").astype(np.float32)
        # Speech features, 50 per second.
        feats = self.hubert(torch.from_numpy(audio).to(self.dev)[None]).last_hidden_state
        feats0 = feats.clone()
        if self.big is not None and INDEX_RATE > 0:
            # The 8 nearest of the model's own features (squared L2, as faiss's flat index), each
            # weighted by 1/distance².
            q = feats[0].float()
            dist = torch.cdist(q, self.big).square()
            score, ix = dist.topk(8, largest=False)
            weight = 1 / score.clamp_min(1e-6).square()
            weight = weight / weight.sum(dim=1, keepdim=True)
            retrieved = (self.big[ix] * weight.unsqueeze(-1)).sum(dim=1)
            feats = retrieved[None] * INDEX_RATE + (1 - INDEX_RATE) * feats
        # 100 per second, to match the pitch frames.
        feats = F.interpolate(feats.permute(0, 2, 1), scale_factor=2).permute(0, 2, 1)
        feats0 = F.interpolate(feats0.permute(0, 2, 1), scale_factor=2).permute(0, 2, 1)
        p_len = min(audio.shape[0] // 160, feats.shape[1])
        f0 = self.rmvpe.infer_from_audio(audio, thred=0.03)[:p_len] * pow(2, pitch / 12)
        f0 = np.pad(f0, (0, max(0, p_len - len(f0))))
        mel = 1127 * np.log(1 + f0 / 700)
        lo, hi = 1127 * np.log(1 + 50 / 700), 1127 * np.log(1 + 1100 / 700)
        coarse = np.where(mel > 0, (mel - lo) * 254 / (hi - lo) + 1, 1)
        coarse = np.rint(np.clip(coarse, 1, 255)).astype(np.int64)
        feats, feats0 = feats[:, :p_len], feats0[:, :p_len]
        pitchf = torch.from_numpy(f0.astype(np.float32)).to(self.dev)[None]
        keep = torch.where(pitchf > 0, torch.ones_like(pitchf), torch.full_like(pitchf, PROTECT)).unsqueeze(-1)
        feats = feats * keep + feats0 * (1 - keep)
        out = self.net.infer(feats, torch.tensor([p_len], device=self.dev),
                             torch.from_numpy(coarse).to(self.dev)[None], pitchf,
                             torch.tensor([0], device=self.dev))[0][0, 0]
        out = out.float().cpu().numpy()
        trim = int(PAD * self.tgt_sr)
        out = out[trim: len(out) - trim]
        return np.clip(out, -1, 1)


def load(path):
    audio, sr = sf.read(path, dtype="float32", always_2d=True)
    audio = audio.mean(axis=1)
    if sr != SR16:
        g = np.gcd(sr, SR16)
        audio = resample_poly(audio, SR16 // g, sr // g).astype(np.float32)
    return audio


def main():
    model_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(VOICE, "model")
    voice = Voice(model_dir)
    # Warm up once so the first real reply isn't slowed by first-call setup.
    voice.convert(np.zeros(SR16, dtype=np.float32))
    print(json.dumps({"ready": True, "device": voice.dev, "sr": voice.tgt_sr}), flush=True)
    for line in sys.stdin:
        try:
            req = json.loads(line)
            t0 = time.time()
            out = voice.convert(load(req["in"]), float(req.get("pitch", 0)))
            sf.write(req["out"], out, voice.tgt_sr, subtype="PCM_16")
            print(json.dumps({"ok": True, "ms": int((time.time() - t0) * 1000),
                              "seconds": round(len(out) / voice.tgt_sr, 3)}), flush=True)
        except Exception as e:  # one bad request never stops the voice
            print(json.dumps({"ok": False, "error": f"{type(e).__name__}: {e}"}), flush=True)


if __name__ == "__main__":
    main()
