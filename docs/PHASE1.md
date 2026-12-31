# Offline comparison on Apple Silicon

From macos/ after the normal development build, prepare the benchmark once. Use a clean speech-swift checkout at a6ed5a5a11cfb96781151e90af86d7cea202bf7e. The benchmark uses its local Community-1 implementation and shared types. It strips the remote loader and bypasses resampling for verified mono 16 kHz PCM. The app target stays at macOS 14. The separate Core ML executable requires macOS 15.

```sh
swift build --package-path native -c release --product ravaa-bench
bash scripts/build-community.sh /path/to/speech-swift
python3 scripts/community-model-manager.py
```

The model manager verifies the converted pack against scripts/community.sha256. It downloads only when the pack is absent. Run offline with a new results directory.

```sh
python3 scripts/compare.py "/path/to/meeting.m4a" --language fa --seconds 600 --engines A C --runs 5 --results build/meeting-01
```

Omit --seconds for the entire file. English is the default. A uses the installed upstream TinyASR pack for the chosen language. C runs inferred and fixed-two clustering. B-cpu and B-mps select the official Python reference. Each runs both speaker modes. Each engine gets the same temporary PCM16 WAV. Hash covers only its sample bytes. The decoder measures the full source before any explicit duration limit. Each output JSON includes completed rows. The first measurement includes cold inference, with model load reported separately. Subsequent runs reuse the loaded model. B and C report the same initial load value on each row. Wall time covers the entire worker process. RSS is a process high-water mark. Alignment, UI, persistence and quality metrics are outside these stage timings. Keep results outside Git.


## Official reference and scoring

Use Python 3.12 in build/official-env with pyannote.audio 4.2.0 and torch 2.16.0. With access granted to pyannote/speaker-diarization-community-1, run `build/official-env/bin/python scripts/official-model-manager.py` once. It verifies the pinned weights and config before activation. Add B-cpu or B-mps to --engines. MPS fallback is disabled. The CPU oneDNN LSTM workaround is applied in both processes.

To score individual runs, set RAVAA_TURNS to a unique private path per invocation of build/community/diarize or scripts/official-bench.py. The first inference writes a JSON array of start time, end time and anonymous speaker. Run `build/official-env/bin/python scripts/score-turns.py reference.rttm turns.json` for one file. Scoring uses a single Hungarian mapping, 0.25 s collar and overlapping speech. Keep turn files private.
