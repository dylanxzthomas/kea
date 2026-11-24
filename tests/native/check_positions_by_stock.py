"""Verify Positions by stock (CLAUDE-92) without provider access."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def main():
    with tempfile.TemporaryDirectory(prefix="kea-positions-by-stock-") as folder:
        executable = Path(folder) / "check"
        subprocess.run(["xcrun", "swiftc", "-parse-as-library", *SOURCES, "App/PortfolioPositions.swift", "tests/native/positions_by_stock_check.swift",
                        "-o", str(executable)], cwd=ROOT, timeout=120, check=True)
        subprocess.run([str(executable)], check=True, timeout=30)


if __name__ == "__main__":
    main()
