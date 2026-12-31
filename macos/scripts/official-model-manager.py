"""Download and verify only the local reference files used by pyannote."""
import hashlib
from pathlib import Path
import tempfile

from huggingface_hub import hf_hub_download

revision = "3533c8cf8e369892e6b79ff1bf80f7b0286a54ee"
files = {
    "config.yaml": "4022db43960736338378fdb6b5a85cfdae198910",
    "embedding/pytorch_model.bin": "6f10ff60898a1d185fa22e1d11e0bfa8a92efec811f11bca48cb8cafebefd929",
    "plda/plda.npz": "9b77bcd840692710dd3496f62ecfeed8d8e5f002fd991b785079b244eab7d255",
    "plda/xvec_transform.npz": "325f1ce8e48f7e55e9c8aa47e05d2766b7c48c4b25b8de8dd751e7a4cc5fbe8f",
    "segmentation/pytorch_model.bin": "7ad24338d844fb95985486eb1a464e32d229f6d7a03c9abe60f978bacf3f816e",
}
root = Path(__file__).resolve().parents[1] / "build"
target = root / "official-pack"
with tempfile.TemporaryDirectory(dir=root) as tmp:
    staging = Path(tmp) / "pack"
    for name, digest in files.items():
        if target.exists():
            data = (target / name).read_bytes()
        else:
            path = hf_hub_download("pyannote/speaker-diarization-community-1", name, revision=revision)
            data = Path(path).read_bytes()
        actual = hashlib.sha256(data).hexdigest()
        if name == "config.yaml":
            actual = hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()
        if actual != digest:
            raise ValueError("Hash mismatch for " + name)
        if not target.exists():
            (staging / name).parent.mkdir(parents=True, exist_ok=True)
            (staging / name).write_bytes(data)
    if staging.exists():
        staging.rename(target)
