"""Check Broadcom results against management guidance (CLAUDE-101).

Pass root's read-only capture, e.g.
`python3 tests/native/check_broadcom_guidance.py /tmp/kea-broadcom-guidance-verified.json`. The capture isn't committed.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: check_broadcom_guidance.py CAPTURE.json", file=sys.stderr)
        return 2
    with tempfile.TemporaryDirectory(prefix="broadcom-guidance-") as directory:
        binary = Path(directory) / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES,
                        "App/EarningsCallViews.swift", "tests/native/broadcom_guidance_check.swift", "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary), sys.argv[1]], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
