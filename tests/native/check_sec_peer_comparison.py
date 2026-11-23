"""Focused comparable/invalid regression for the SEC peer comparison (CLAUDE-78), independent of SwiftUI."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def main():
    views = (ROOT / "App/CompanyViews.swift").read_text()
    start, end = "// BEGIN FOUNDATION SEC PEER COMPARISON\n", "// END FOUNDATION SEC PEER COMPARISON"
    assert views.count(start) == views.count(end) == 1
    block = views.split(start, 1)[1].split(end, 1)[0]
    with tempfile.TemporaryDirectory(prefix="sec-peer-") as directory:
        entry = Path(directory) / "check.swift"
        entry.write_text("import Foundation\n" + block + (ROOT / "tests/native/sec_peer_comparison_check.swift").read_text())
        binary = Path(directory) / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, str(entry), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=30)


if __name__ == "__main__":
    sys.exit(main())
