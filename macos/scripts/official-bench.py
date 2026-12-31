"""Run the pinned local pyannote pipeline with telemetry and downloads disabled."""
import argparse
import json
import os
from pathlib import Path
import resource
import time
import wave

os.environ.update(HF_HUB_OFFLINE="1", PYANNOTE_METRICS_ENABLED="0",
                  PYTORCH_ENABLE_MPS_FALLBACK="0")
import numpy as np
import torch
from pyannote.audio import Pipeline

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("audio", type=Path)
parser.add_argument("device", choices=["cpu", "mps"])
parser.add_argument("count", choices=["auto", "2"])
parser.add_argument("runs", type=int)
args = parser.parse_args()
with wave.open(str(args.audio)) as source:
    if source.getparams()[:3] != (1, 2, 16000):
        parser.error("Expected 16 kHz mono PCM16")
    samples = np.frombuffer(source.readframes(source.getnframes()), dtype="<i2")
audio = {"sample_rate": 16000, "waveform": torch.from_numpy(samples.astype("float32") / 32768).unsqueeze(0)}
pack = Path(__file__).resolve().parents[1] / "build/official-pack"
if not pack.is_dir():
    parser.error("Run official-model-manager.py first")
torch.set_num_threads(5)
# The arm64 oneDNN LSTM fails to create a primitive with torch 2.16.
torch.backends.mkldnn.enabled = False
start = time.monotonic()
pipeline = Pipeline.from_pretrained(pack).to(torch.device(args.device))
load_ms = 1000 * (time.monotonic() - start)
options = {} if args.count == "auto" else {"num_speakers": 2}
for index in range(args.runs + 1):
    start = time.monotonic()
    result = pipeline(audio, **options).speaker_diarization
    if args.device == "mps":
        torch.mps.synchronize()
    elapsed = time.monotonic() - start
    if index == 0 and "RAVAA_TURNS" in os.environ:
        turns = [[s.start, s.end, speaker] for s, _, speaker in result.itertracks(yield_label=True)]
        Path(os.environ["RAVAA_TURNS"]).write_text(json.dumps(turns))
    print(json.dumps(dict(device=args.device, speakers=len(result.labels()), loadMs=load_ms,
                          ms=elapsed * 1000, peakRSSMB=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1048576)), flush=True)
