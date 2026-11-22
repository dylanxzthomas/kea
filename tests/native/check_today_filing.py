"""Compile Today's filing selection and read policy with the owner Foundation sources and check them."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def main() -> int:
    views = (ROOT / "App/TodayViews.swift").read_text()
    start, end = "// BEGIN FOUNDATION TODAY FILING\n", "// END FOUNDATION TODAY FILING"
    assert views.count(start) == views.count(end) == 1
    block = views.split(start, 1)[1].split(end, 1)[0]
    with tempfile.TemporaryDirectory(prefix="today-filing-") as directory:
        temporary = Path(directory)
        source = temporary / "check.swift"
        source.write_text("import Foundation\n" + block + (ROOT / "tests/native/today_filing_check.swift").read_text())
        binary = temporary / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, str(source), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
