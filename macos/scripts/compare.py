"""Offline phase 1 timing. Store aggregate measurements only."""
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import statistics
import subprocess
import tempfile
import time
import wave

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("audio", type=Path)
parser.add_argument("--engines", nargs="+", choices=["A", "B-cpu", "B-mps", "C"], required=True)
parser.add_argument("--runs", type=int, default=5)
parser.add_argument("--results", type=Path, required=True)
parser.add_argument("--pack", type=Path, default=root / "build/community/pack")
parser.add_argument("--language", choices=["en", "fa"], default="en")
parser.add_argument("--seconds", type=int)
args = parser.parse_args()
if args.runs < 1 or (args.seconds is not None and args.seconds < 1):
    parser.error("runs and duration must be positive")
args.results.mkdir(parents=True, exist_ok=False)
bench = root / "native/.build/release/ravaa-bench"
sandbox = ["sandbox-exec", "-f", root / "scripts/phase4/offline.sb"]
report = {"language": args.language, "build": "release arm64", "rows": {}}


def measure(name, command):
    start = time.monotonic()
    output = subprocess.check_output(sandbox + command, env=env)
    wall = time.monotonic() - start
    rows = [json.loads(line) for line in output.splitlines()]
    assert len(rows) == args.runs + 1
    if name == "A":
        assert all(row["totalSamples"] == frames and not row["cancelled"] for row in rows)
    assert all(row["ms"] > 0 for row in rows)
    warm = [row["ms"] / 1000 for row in rows[1:]]
    median = statistics.median(warm)
    summary = dict(processSeconds=wall, cold=rows[0], warm=rows[1:], median=median,
                   minimum=min(warm), maximum=max(warm), rtf=median / duration,
                   speedup=duration / median)
    report["rows"][name] = summary
    if name != "A" and "A" in report["rows"]:
        summary["ratioToA"] = median / report["rows"]["A"]["median"]
    (args.results / (name + ".json")).write_text(json.dumps(report, indent=2))
    print(name, median, flush=True)


with tempfile.TemporaryDirectory() as temp:
    folder = Path(temp)
    env = dict(os.environ, RAVAA_SUPPORT_DIR=temp, CFFIXED_USER_HOME=temp)
    wav = folder / "input.wav"
    decoded = json.loads(subprocess.check_output(
        sandbox + [bench, "decode", "--input", args.audio.resolve(), "--out-wav", wav], env=env))
    if not decoded["ok"]:
        raise RuntimeError("decode failed")
    with wave.open(str(wav)) as source:
        assert source.getparams()[:3] == (1, 2, 16000)
        frames = args.seconds * 16000 if args.seconds else source.getnframes()
        if frames > source.getnframes():
            parser.error("requested duration exceeds audio")
        pcm = source.readframes(frames)
    if args.seconds:
        with wave.open(str(wav), "wb") as dest:
            dest.setparams((1, 2, 16000, frames, "NONE", ""))
            dest.writeframes(pcm)
    duration = frames / 16000
    report.update(seconds=duration, decodeMs=decoded["decodeMs"], sourceSeconds=decoded["audioSec"],
                  pcmSHA256=hashlib.sha256(pcm).hexdigest())
    if "A" in args.engines:
        model = "fa.tzf" if args.language == "fa" else "en-ru-uk.tzf"
        for name in (model, "silero_vad.onnx"):
            archive = root / "vendor/tinyasr-src/models" / (name + ".gz")
            (folder / name).write_bytes(gzip.decompress(archive.read_bytes()))
        measure("A", [bench, "run", "--asr", folder / model, "--vad", folder / "silero_vad.onnx",
                      "--wav", wav, "--lang", args.language, "--warm-runs", str(args.runs)])
    for device in ("cpu", "mps"):
        if "B-" + device in args.engines:
            for count in ("auto", "2"):
                measure(f"B-{device}-{count}", [root / "build/official-env/bin/python",
                        root / "scripts/official-bench.py", wav, device, count, str(args.runs)])
    if "C" in args.engines:
        for line in (root / "scripts/community.sha256").read_text().splitlines():
            digest, name = line.split()
            if hashlib.sha256((args.pack / name).read_bytes()).hexdigest() != digest:
                raise ValueError("invalid model file " + name)
        for count in ("auto", "2"):
            measure("C-" + count, [root / "build/community/diarize", wav, args.pack, count, str(args.runs)])
