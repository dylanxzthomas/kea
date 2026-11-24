"""Compile the market chart and its owner receipt dependencies with authored fixtures.

Foundation only: no source, provider, network, credential or real price data.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="company-market-") as directory:
        binary = Path(directory) / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES,
                        "tests/native/company_market_check.swift", "-o", str(binary)], cwd=ROOT, check=True, timeout=240)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
