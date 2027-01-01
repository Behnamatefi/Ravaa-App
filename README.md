<p align="center">
  <img src="docs/icon.png" width="112" height="112" alt="Ravaa application icon">
</p>

<h1 align="center">Ravaa</h1>

<p align="center">
  Transcribe speech, edit transcripts and time subtitles on your Mac or in your browser with <a href="https://github.com/dkaraush/tinyasr">TinyASR</a>.
</p>

<p align="center">
  <a href="README.fa.md" lang="fa" dir="rtl">فارسی</a> ·
  <a href="docs/SCREENSHOTS.md">Screenshots</a> ·
  <a href="docs/BUILDING.md">Build guide</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

![Ravaa for Mac with recording and file import controls](docs/screenshots/macos/transcribe-light.png)

## Overview

On Mac, use the plus button in the sidebar or New project in Library to group chats. Drag chats onto a project or use Move to project. Deleting a project can keep its chats or delete them with their unshared local media copies. Press ⌘K to search and press ⌘Q twice to quit.

Record an interview or import a file, choose the spoken language, then listen back as you correct the transcript. Ravaa keeps the original words alongside your edits. Speech recognition runs on your device, including when you work offline.

- Pause and resume live transcription, or queue local files and select the audio track you need.
- Search and replace text, label speakers manually and adjust subtitle timing.
- Work in English or Persian, with right-to-left layouts and light and dark appearances.
- Export **TXT, Markdown, JSON, CSV, SRT, WebVTT or SBV**. Keep the original media separately from transcript backups.

## Editions

| | macOS 1.0.0 | Web 2.0.0 · Graphite |
| --- | --- | --- |
| Engine | Native arm64 library | WebAssembly in workers |
| Recording | Input selection, live waveform and recovery after interruption | Live waveform, optional second pass and WAV download |
| Media | AVFoundation and a bundled audio reader | Web Audio and ffmpeg.wasm, with video preview for playable formats |
| Editing | Transcript Studio, waveform, cue inspector and copy profiles | Transcript editor, subtitle cues and video overlay |
| Storage | SQLite library and local media files | IndexedDB and optional browser file storage |
| Offline setup | Download required packs during setup | Cache the app and install packs before disconnecting |

[Web 1.0.0](CHANGELOG.md) is preserved as the historical `web-v1.0.0` source tag.

## Install from source

This repository publishes source code. There is no hosted app or downloadable installer here. Start with a Git checkout. Initial setup downloads pinned dependencies and verifies their checksums.

```sh
git clone https://github.com/Behnamatefi/Ravaa-App.git
cd Ravaa-App
```

### macOS

The app targets **Apple Silicon** and macOS 14 or later. To build it, install Xcode with the macOS SDK and actool, Rust with support for the 2024 edition, Cargo, Python 3.9 or later and curl. See the [tested toolchain](docs/BUILDING.md).

```sh
python3 scripts/sync-dependencies.py macos
macos/scripts/phase5/package.sh
```

Open the DMG in `macos/release/1.0.0/` and drag Ravaa to Applications. On first launch, download Core, Community-1 and English. The English pack includes Persian. Persian v2 is optional. Grant microphone access for live recording.

**Signing** · The local build uses an ad-hoc signature. It has no Developer ID signature or Apple notarization. Gatekeeper may block launch on another Mac. See [Apple’s guidance](https://support.apple.com/en-us/102445) before opening software from outside the App Store.

### Web

Use Node.js 22.12 or later, npm, Python 3.9 or later, curl and a browser with WebAssembly SIMD and IndexedDB. Chromium is the tested browser.

```sh
npm ci --prefix web
python3 scripts/sync-dependencies.py web
npm run build --prefix web
npm run preview --prefix web
```

Open `http://127.0.0.1:4174`. The microphone and service worker require localhost or HTTPS. For development, run `npm run dev --prefix web`. The [build guide](docs/BUILDING.md) covers the isolated Mac development app, tests and packaging.

## Screenshots

![Graphite recording Persian speech in a dark browser window](docs/screenshots/web/live-dark.png)

[See all 18 screenshots](docs/SCREENSHOTS.md), including the Persian interface, mobile layout, Library, language packs and local installer.

## Languages, privacy and offline use

The [catalog](docs/MODELS.md) has 38 packs and 94 distinct language, dialect and writing-system codes. The default packs cover Persian v2 and English, Russian and Ukrainian. Use **Models** to install more packs, import files, check for updates or return to a previous version when available.

Ravaa requires no account and sends no recordings or transcripts to a speech service. Downloads and update checks contact the selected model source. The browser also fetches the app and caches the FFmpeg decoder on first use. Try a representative file before going offline. Clearing browser data can remove projects and installed packs.

## Recording recovery

On Mac, choose **File → Recover Recordings…** after an interruption. **Recover** saves available audio and confirmed words. **Reprocess** runs recognition again. **Export Audio** and **Later** retain the recovery copy. The last unsaved audio or provisional words may be missing.

The web edition saves completed recordings and can keep partial file transcripts. Finish a live take before closing the tab. Retrying an interrupted file starts from the beginning.

## Media and limits

Both editions handle common inputs such as WAV, MP3, M4A, FLAC, Ogg, MP4, MOV, MKV, AVI, WebM and MPEG-TS. Success depends on the audio codec. A file can transcribe even when its video cannot play. See [formats and decoding](docs/architecture/MEDIA.md).

Speaker identification and translation are outside the current feature set. Long browser jobs can use substantial memory. Safari, Firefox and Intel Macs are outside the verified configurations.

## Performance

In a [recorded Apple M3 comparison](docs/BENCHMARKS.md), the median time to recognize 208.5 seconds of repeated Persian speech was **2.56 seconds** with the native development engine and **5.42 seconds** with the Graphite Chromium worker. These timings exclude decoding and model loading. Results vary with hardware and speech.

## Credits and license

Developed by **Behnam Atefi**

Built with [TinyASR](https://github.com/dkaraush/tinyasr), [Telegram’s models](https://huggingface.co/TelegramMessenger/TinyASR), [Silero VAD](https://github.com/snakers4/silero-vad), [FFmpeg](https://ffmpeg.org/), [ffmpeg.wasm](https://github.com/ffmpegwasm/ffmpeg.wasm), [React](https://github.com/facebook/react) and [Vazirmatn](https://github.com/rastikerdar/vazirmatn).

Ravaa is [GPL-3.0-or-later](LICENSE). See [NOTICE](NOTICE), [architecture](docs/architecture/README.md) and [source distribution requirements](docs/RELEASING.md).
