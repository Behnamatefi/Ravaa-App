<p align="center"><img src="docs/icon.png" width="112" alt="Ravaa"></p>

# Ravaa for Mac

[فارسی](README.fa.md) · [License](LICENSE) · [Credits](NOTICE)

Record or import audio and video, identify speakers, edit transcripts and export subtitles. Ravaa processes speech on your Mac. After setup, you can work offline.

## Install

**Apple Silicon · macOS 14 or later**

To build the installer, install Xcode, Rust with Cargo, Python 3 and curl. From the repository root, run:

```sh
python3 scripts/sync-dependencies.py macos
macos/scripts/phase5/package.sh
```

Open the DMG in `macos/release/1.0.0/` and drag Ravaa to Applications. If you already have the DMG, start here. The local installer uses ad-hoc signing. Gatekeeper may block it on another Mac.

On first launch, connect to the internet and download Core, Community-1 and English. The English pack also supports Persian. Grant microphone access for live recording.

## Inside Ravaa

**Transcribe** · Start recording or add files. Choose a language, accuracy and speaker count.

![Transcribe with recording and file import controls](docs/screenshots/transcribe-light.png)

**Library** · Create a project and drag chats into it.

![A project in the sidebar and library](docs/screenshots/projects-light.png)

**Studio** · Edit text, rename speakers and search with ⌘K. Open Settings → Editor to edit subtitles. Press ⌘Q twice to quit.

![Transcript Studio with speaker names and timestamps](docs/screenshots/studio-dark.png)

## License

Ravaa is open source under [GPL-3.0-or-later](LICENSE). It builds on the work of AmirMohammad Fallah and contributors and uses [TinyASR](https://github.com/dkaraush/tinyasr). Component licenses are listed in [NOTICE](NOTICE).
