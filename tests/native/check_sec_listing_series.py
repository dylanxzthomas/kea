"""Compatibility/comparability regression for listed-company financial history (CLAUDE-80), independent of SwiftUI."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def block(source: str, name: str) -> str:
    start, end = f"// BEGIN FOUNDATION {name}\n", f"// END FOUNDATION {name}"
    assert source.count(start) == source.count(end) == 1
    return source.split(start, 1)[1].split(end, 1)[0]


def main():
    views = (ROOT / "App/CompanyViews.swift").read_text()
    blocks = block(views, "SEC PEER COMPARISON") + block(views, "SEC LISTING SERIES")
    with tempfile.TemporaryDirectory(prefix="sec-series-") as directory:
        entry = Path(directory) / "check.swift"
        entry.write_text("import Foundation\n" + blocks + (ROOT / "tests/native/sec_listing_series_check.swift").read_text())
        binary = Path(directory) / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, str(entry), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=30)


if __name__ == "__main__":
    sys.exit(main())
