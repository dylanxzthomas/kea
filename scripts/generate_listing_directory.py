#!/usr/bin/env python3
"""Regenerate the bundled SEC listing index with the app's receipt validators."""
from pathlib import Path
import subprocess
import tempfile

from check_owner_native import ROOT, SOURCES


with tempfile.TemporaryDirectory(prefix="kea-listing-directory-") as directory:
    executable = Path(directory) / "generate"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES,
                    "scripts/generate_listing_directory.swift", "-o", str(executable)], cwd=ROOT, check=True, timeout=240)
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=30)
