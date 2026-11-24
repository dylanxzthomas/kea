"""Fixture tests for the company Overview previews (CLAUDE-105), independent of SwiftUI."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def main():
    with tempfile.TemporaryDirectory(prefix="overview-preview-") as directory:
        binary = Path(directory) / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES,
                        "App/CompanyOverviewPreviews.swift", "tests/native/company_overview_preview_check.swift",
                        "-o", str(binary)], cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)


if __name__ == "__main__":
    sys.exit(main())
