#!/usr/bin/env python3
"""Offline example: plan by default; copy only after all writers are stopped.

Copies research/cost/job stores together via SQLite's backup API. Never accesses
provider/session credentials. The operator must separately stop every writer;
flock protects the supported assistant worker, not arbitrary generator processes.
"""
import argparse
from contextlib import closing
import fcntl
import json
import os
from pathlib import Path
import shutil
import sqlite3
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[3]))
from backend.assistant_runtime import load_runtime_config


def backup_stopped(config, destination):
    config.check_paths()
    if not config.job_db.is_file():
        raise ValueError("Existing job database required.")
    destination = Path(destination).resolve()
    if destination.exists() or not destination.parent.is_dir():
        raise ValueError("Use a new backup directory under an existing private parent.")
    info = destination.parent.stat()
    if info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("The backup parent must be private and operator-owned.")
    lock_path = config.job_db.with_name(config.job_db.name + ".worker.lock")
    task_umask = os.umask(0o077)
    scratch = None
    try:
        with lock_path.open("a+b") as lock:
            fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            try:
                scratch = Path(tempfile.mkdtemp(prefix=".assistant-backup-pending-", dir=destination.parent))
                for name, source in (("research", config.research_db), ("costs", config.cost_db), ("jobs", config.job_db)):
                    with closing(sqlite3.connect(source.as_uri() + "?mode=ro", uri=True)) as reader, \
                         closing(sqlite3.connect(scratch / (name + ".sqlite3"))) as writer:
                        reader.backup(writer)
                        if writer.execute("PRAGMA quick_check").fetchone() != ("ok",):
                            raise ValueError("Backup integrity check failed.")
                    (scratch / (name + ".sqlite3")).chmod(0o600)
                (scratch / "backup.json").write_text(json.dumps({"schema": "stopped-assistant-backup-v1",
                    "files": ["research.sqlite3", "costs.sqlite3", "jobs.sqlite3"]}, sort_keys=True) + "\n")
                # Publish only a complete set. Source files and all historical
                # reservation/job rows are untouched; keys/configs are not copied.
                scratch.rename(destination)
                scratch = None
            finally:
                fcntl.flock(lock.fileno(), fcntl.LOCK_UN)
    finally:
        if scratch is not None:
            shutil.rmtree(scratch)
        os.umask(task_umask)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", required=True, type=Path)
    parser.add_argument("--destination", required=True, type=Path)
    parser.add_argument("--copy", action="store_true")
    parser.add_argument("--writers-stopped", action="store_true", help="Operator confirms all source database writers are stopped")
    args = parser.parse_args(argv)
    try:
        config = load_runtime_config(args.config)
        if not args.copy:
            print("Backup plan configuration validated. No database contents, credentials or network were accessed; nothing copied.")
            return 0
        if not args.writers_stopped:
            raise ValueError("Explicit stopped-writer confirmation required.")
        backup_stopped(config, args.destination)
        print("Copied the complete stopped research/cost/job set to a new private backup directory. No credentials copied.")
        return 0
    except Exception:
        print("Backup preflight/copy failed. No private database content, credential or raw exception is displayed.", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
