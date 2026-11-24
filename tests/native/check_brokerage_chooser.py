"""Check the Portfolio brokerage chooser (CLAUDE-98).

Uses root's `BrokerageConnectionOptions` from the app sources. Until that contract is in the app, pass a local,
uncommitted contract stub: `python3 tests/native/check_brokerage_chooser.py --contract /path/to/stub.swift`.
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
    extra = []
    if "--contract" in sys.argv:
        extra = [sys.argv[sys.argv.index("--contract") + 1]]
    elif not any("struct BrokerageConnectionOptions" in (ROOT / source).read_text() for source in SOURCES):
        print("BrokerageConnectionOptions isn't in the app sources yet; pass --contract <stub.swift>.", file=sys.stderr)
        return 2
    with tempfile.TemporaryDirectory(prefix="brokerage-chooser-") as directory:
        temporary = Path(directory)
        source = temporary / "check.swift"
        source.write_text("import Foundation\n" + block("App/PortfolioPositions.swift", "BROKERAGE CHOOSER")
                          + (ROOT / "tests/native/brokerage_chooser_check.swift").read_text())
        binary = temporary / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, *extra, str(source), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
