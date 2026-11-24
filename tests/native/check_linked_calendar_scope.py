"""Compile the linked-account reporting calendar scope (CLAUDE-93) with the calendar sources and check it."""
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
    with tempfile.TemporaryDirectory(prefix="linked-calendar-") as directory:
        temporary = Path(directory)
        source = temporary / "check.swift"
        source.write_text("import Foundation\n" + block("App/PortfolioPositions.swift", "LINKED CALENDAR SCOPE")
                          + (ROOT / "tests/native/linked_calendar_scope_check.swift").read_text())
        binary = temporary / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES,
                        "App/PrivateWatchlistViews.swift", "App/CompanyLatestReport.swift", "App/EarningsCalendarViews.swift",
                        "App/ReportingReminderViews.swift", "App/PortfolioPositions.swift", str(source), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
