"""Verify the calendar projection independently of SwiftUI."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def main():
    with tempfile.TemporaryDirectory(prefix="kea-calendar-") as directory:
        binary = Path(directory) / "calendar-check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES,
                        "App/PrivateWatchlistViews.swift", "App/CompanyLatestReport.swift", "App/EarningsCalendarViews.swift", "App/ReportingReminderViews.swift",
                        "App/MacroCalendar.swift", "App/EarningsCallViews.swift",
                        "tests/native/earnings_calendar_check.swift", "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=30)


if __name__ == "__main__":
    main()
