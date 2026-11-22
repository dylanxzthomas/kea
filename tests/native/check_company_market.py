"""Compile App/CompanyMarket.swift with its authored-fixture check and run it.

Foundation only: no source, provider, network, credential or real price data.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="company-market-") as directory:
        binary = Path(directory) / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", "App/CompanyMarket.swift",
                        "tests/native/company_market_check.swift", "-o", str(binary)], cwd=ROOT, check=True, timeout=240)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
