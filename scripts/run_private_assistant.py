#!/usr/bin/env python3
"""Explicit local launcher; default is configuration/path-only dry-run.

Design: docs/design/operations.md
"""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from backend.assistant_runtime import main

if __name__ == "__main__":
    raise SystemExit(main())
