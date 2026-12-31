"""Exercise v1 migration, SQLite backup and restore in a disposable library."""
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
command = ["sandbox-exec", "-f", root / "scripts/phase4/offline.sb",
           root / "native/.build/release/ravaa-bench", "backup"]

with tempfile.TemporaryDirectory() as directory:
    folder = Path(directory)
    env = dict(os.environ, RAVAA_SUPPORT_DIR=directory, CFFIXED_USER_HOME=directory)
    subprocess.run(command + ["seed", "--out", folder / "seed.json"], env=env,
                   stdout=subprocess.DEVNULL, check=True)
    database = folder / "ravaa.sqlite"
    db = sqlite3.connect(database)
    with db:
        db.execute("ALTER TABLE projects DROP COLUMN speaker_json")
        db.execute("UPDATE meta SET value='1' WHERE key='schema_version'")
        rows = db.execute("SELECT * FROM segments ORDER BY idx").fetchall()
    db.close()
    migrated = json.loads(subprocess.check_output(command + ["list"], env=env))
    assert migrated["projects"][0]["speaker"] == "گوینده ۱"
    assert migrated["projects"][0]["cues"] == 2
    backup, = folder.glob("ravaa-v1-*.sqlite")
    for path, version in [(database, "2"), (backup, "1")]:
        db = sqlite3.connect(path)
        assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
        assert db.execute("SELECT value FROM meta WHERE key='schema_version'").fetchone() == (version,)
        assert db.execute("SELECT * FROM segments ORDER BY idx").fetchall() == rows
        db.close()
    restore = folder / "restore"
    restore.mkdir()
    (restore / "ravaa.sqlite").write_bytes(backup.read_bytes())
    env["RAVAA_SUPPORT_DIR"] = str(restore)
    assert json.loads(subprocess.check_output(command + ["list"], env=env)) == migrated
    print("v1 migration, manual speakers, edits, cues, backup and restore passed")
