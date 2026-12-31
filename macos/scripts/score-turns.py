"""Score one local set of [start, end, speaker] turns against one RTTM file."""
import argparse
import json
from pathlib import Path

from pyannote.core import Annotation, Segment
from pyannote.database.util import load_rttm
from pyannote.metrics.diarization import DiarizationErrorRate

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("reference", type=Path)
parser.add_argument("turns", type=Path)
args = parser.parse_args()
reference, = load_rttm(str(args.reference)).values()
hypothesis = Annotation(uri=reference.uri)
for track, (start, end, speaker) in enumerate(json.loads(args.turns.read_text())):
    hypothesis[Segment(start, end), track] = str(speaker)
metric = DiarizationErrorRate(collar=0.25, skip_overlap=False)
scores = metric(reference, hypothesis, detailed=True)
assert scores["total"] > 0
print(json.dumps(dict(scores, referenceSpeakers=len(reference.labels()),
                      detectedSpeakers=len(hypothesis.labels())), default=float))
