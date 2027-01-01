# Build Ravaa for Mac

On an Apple silicon Mac, install Xcode with the macOS SDK, Rust with Cargo, Python 3 and curl. Select the Xcode developer directory. Run from the repository root:

```sh
python3 scripts/sync-dependencies.py macos
macos/scripts/phase5/package.sh
python3 macos/scripts/phase5/source.py
```

The installer is in `macos/release/1.0.0/`. The matching source archive is in `macos/build/phase5/`. Distribute the source archive alongside the installer. To build from that archive, follow its BUILD.txt. The app downloads models during setup.
