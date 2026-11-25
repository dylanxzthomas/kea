"""Compile the statement reading presentation with the owner Foundation sources and check it."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def main() -> int:
    views = (ROOT / "App/OwnerFinancialHistoryView.swift").read_text()
    start, end = "// BEGIN FOUNDATION STATEMENT PRESENTATION\n", "// END FOUNDATION STATEMENT PRESENTATION"
    assert views.count(start) == views.count(end) == 1
    block = views.split(start, 1)[1].split(end, 1)[0]
    with tempfile.TemporaryDirectory(prefix="statement-presentation-") as directory:
        temporary = Path(directory)
        source = temporary / "check.swift"
        source.write_text("import Foundation\n" + block + (ROOT / "tests/native/statement_presentation_check.swift").read_text())
        binary = temporary / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, str(source), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
