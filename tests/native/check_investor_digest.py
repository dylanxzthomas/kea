"""Check the digest's figures and spoken script using authored receipts."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import FEATURE_SOURCES, SOURCES  # noqa: E402


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="investor-digest-") as directory:
        binary = Path(directory) / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, *FEATURE_SOURCES["investor_digest"],
                        "tests/native/investor_digest_check.swift", "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    sys.exit(main())
