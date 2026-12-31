"""Stage the pinned public Core ML pack for local benchmarks."""
import hashlib
from pathlib import Path
import subprocess
import tempfile

scripts = Path(__file__).resolve().parent
revision = "a14e6c420d56e8472850649b016a486fd0acbe81"
base = f"https://huggingface.co/aufklarer/Pyannote-Community-1-CoreML/resolve/{revision}"
folder = scripts.parent / "build/community"
folder.mkdir(parents=True, exist_ok=True)
target = folder / "pack"
with tempfile.TemporaryDirectory(dir=folder) as temp:
    staging = Path(temp) / "pack"
    for line in (scripts / "community.sha256").read_text().splitlines():
        digest, name = line.split()
        path = (target if target.exists() else staging) / name
        if not target.exists():
            path.parent.mkdir(parents=True, exist_ok=True)
            subprocess.run(["curl", "-q", "-fsSL", "--proto", "=https", "--retry", "2",
                            f"{base}/{name}", "-o", path], check=True)
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise ValueError("invalid model file " + name)
    if staging.exists():
        staging.rename(target)
