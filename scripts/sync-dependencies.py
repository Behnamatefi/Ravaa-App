#!/usr/bin/env python3
"""Fetch and verify native build inputs."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
MAC = ROOT / 'macos'
LOCK = json.loads((MAC / 'upstream/tinyasr.lock.json').read_text())
BASE = f"https://raw.githubusercontent.com/dkaraush/tinyasr/{LOCK['revision']}"
FFMPEG = 'ffmpeg-9.1.tar.xz'
FFMPEG_SHA = '1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433'


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def fetch(target, expected, url):
    if target.resolve() != target:
        raise ValueError(f'Unexpected symlink in {target}')
    if target.exists():
        if target.is_file() and digest(target) == expected:
            return
        raise ValueError(f'Checksum mismatch for {target}. Move it aside before retrying.')
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=target.parent) as temp:
        part = Path(temp) / 'download'
        subprocess.run(['curl', '-q', '--fail', '--location', '--silent', '--show-error',
                            '--proto', '=https', '--retry', '3', '--connect-timeout', '20',
                            '--max-time', '300', '--output', part, url], check=True)
        if digest(part) != expected:
            raise ValueError(f'Checksum mismatch for {url}')
        part.replace(target)


def sync():
    dest = MAC / 'vendor/tinyasr-src'
    entries = LOCK['files'].items()

    def materialize(item):
        name, sha = item
        fetch(dest / name, sha, f'{BASE}/{name}')

    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(materialize, entries))
    print(f"Verified {len(entries)} TinyASR inputs at {LOCK['revision']}", flush=True)
    fetch(MAC / 'ThirdParty/FFmpeg' / FFMPEG, FFMPEG_SHA, f'https://ffmpeg.org/releases/{FFMPEG}')
    print(f'Verified {FFMPEG}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('edition', choices=['macos'], default='macos', nargs='?')
    parser.parse_args()
    sync()
