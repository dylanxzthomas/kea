"""Included listing snapshot (CLAUDE-126): equal to the per-render calls it replaced, with timing; independent of SwiftUI."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402

EARNINGS = ("App/EarningsCalendarViews.swift", "App/ReportingReminderViews.swift", "App/PrivateWatchlistViews.swift",
            "App/CompanyLatestReport.swift")


def block(source: str, name: str) -> str:
    start, end = f"// BEGIN FOUNDATION {name}\n", f"// END FOUNDATION {name}"
    assert source.count(start) == source.count(end) == 1
    return source.split(start, 1)[1].split(end, 1)[0]


def main():
    views = (ROOT / "App/CompanyViews.swift").read_text()
    with tempfile.TemporaryDirectory(prefix="included-snapshot-") as directory:
        folder = Path(directory)
        entry = folder / "check.swift"
        entry.write_text("import Foundation\n" + block(views, "INCLUDED LISTING SNAPSHOT")
                         + (ROOT / "tests/native/included_listing_snapshot_check.swift").read_text())
        # The bundled archives are read through Bundle.main, beside the executable.
        shutil.copytree(ROOT / "App" / "IncludedFinancials", folder / "IncludedFinancials")
        binary = folder / "check"
        subprocess.run(["xcrun", "swiftc", "-O", "-swift-version", "5", "-parse-as-library", *SOURCES, *EARNINGS, str(entry),
                        "-o", str(binary)], cwd=ROOT, check=True, timeout=400)
        subprocess.run([str(binary)], check=True, timeout=120)


if __name__ == "__main__":
    sys.exit(main())
