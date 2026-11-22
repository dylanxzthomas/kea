"""Private market read: client path and store session isolation, with authored fixtures only."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402  (same Foundation source set as CI)


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="owner-market-") as directory:
        binary = Path(directory) / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES,
                        "tests/native/owner_market_check.swift", "-o", str(binary)], cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
