# Offline speaker processing

The review build reads the verified Community-1 directory from `~/Library/Application Support/Ravaa Review 4.1/models/community-1`. A disposable library uses `$RAVAA_SUPPORT_DIR/models/community-1`. On macOS 15 or newer, copy the verified contents of `macos/build/community/pack` there after running the phase 1 model manager. The app checks all ten files before local inference. Earlier systems and missing packs retain the transcript.

The Swift subset in RavaaKit/Community1 comes from [speech-swift](https://github.com/soniqo/speech-swift/tree/a6ed5a5a11cfb96781151e90af86d7cea202bf7e/Sources/SpeechVAD) under Apache 2.0. Ravaa reads bounded windows from PCMSource at 16 kHz, drains temporary Core ML arrays per window and clusters across the recording. The pack exposes overlapping tracks. Word assignment uses greatest covered duration, then a unique midpoint winner. Unresolved words stay unassigned. Pauses over 2.5 seconds split turns.

Imports save the original transcript, then intervals, then aligned turns. Open the project in Studio and use Retry speakers after cancellation, a crash or a missing pack. A retry reads the original track if intervals are absent. It skips recognition. Unsaved recordings retain their recovery journal until Save or Discard. Saving commits the transcript and speaker state together. A conflicting edit preserves the existing project.

## SQLite v1 restore

The first open of an existing v1 library creates a consistent SQLite backup named `ravaa-v1-<UUID>.sqlite` alongside `ravaa.sqlite` before adding the nullable speaker_json column and setting schema_version to 2.

1. Quit Ravaa and all tools using the library. Keep a separate copy of the whole library, including media and recovery files.
2. Move the current ravaa.sqlite, ravaa.sqlite-wal and ravaa.sqlite-shm files, when present, together to a separate folder.
3. Copy the intended v1 backup into the library as ravaa.sqlite. Keep the original backup. The snapshot includes edits up to migration time. Later changes remain in the separate copy.
4. Open with the prior build for v1, or reopen this build to migrate again. Verify project counts, edited text and manual labels before removing any saved files.

From macos/ run `swift build --package-path native -c release --product ravaa-bench`, then `python3 scripts/check-speaker-migration.py`, `scripts/phase4/selftest.sh` and `scripts/phase4.1/check-recording.sh`. The Core ML fixture checks use the verified phase 1 pack when present.
