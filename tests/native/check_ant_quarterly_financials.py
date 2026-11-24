"""Check Anthropic quarterly Financials selection (CLAUDE-100).

Optional: pass root's read-only capture to verify it too, e.g.
`python3 tests/native/check_ant_quarterly_financials.py /tmp/kea-ant-quarterly-private-shape.json`. The capture isn't committed.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def block(path, name):
    text = (ROOT / path).read_text()
    start, end = f"// BEGIN FOUNDATION {name}\n", f"// END FOUNDATION {name}"
    assert text.count(start) == text.count(end) == 1, name
    return text.split(start, 1)[1].split(end, 1)[0]


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="ant-quarters-") as directory:
        temporary = Path(directory)
        source = temporary / "check.swift"
        source.write_text("import Foundation\n" + block("App/OwnerFinancialHistoryView.swift", "ANT QUARTERS")
                          + (ROOT / "tests/native/ant_quarterly_financials_check.swift").read_text())
        binary = temporary / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES,
                        "App/CompanyLatestReport.swift", str(source), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary), *sys.argv[1:2]], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
