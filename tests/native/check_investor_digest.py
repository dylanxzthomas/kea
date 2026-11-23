"""Compile the watchlist/portfolio digest model (figures and spoken briefing script) and run its check.

Uses the Foundation-only app sources, the digest file, and the production company display-name rule
extracted from App/CompanyViews.swift. Authored receipts only; no network, model or audio output.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
FRAMEWORKS = ("import SwiftUI", "import UIKit", "import Charts", "import WebKit", "import UserNotifications")


def main() -> int:
    views = (ROOT / "App/CompanyViews.swift").read_text()
    start, end = "// BEGIN FOUNDATION COMPANY DISPLAY NAME\n", "// END FOUNDATION COMPANY DISPLAY NAME"
    assert views.count(start) == views.count(end) == 1
    block = views.split(start, 1)[1].split(end, 1)[0]
    foundation = sorted(str(path.relative_to(ROOT)) for path in (ROOT / "App").glob("*.swift")
                        if not any(line.startswith(FRAMEWORKS) for line in path.read_text().splitlines())
                        and path.name != "CompanyCashGeneration.swift")
    with tempfile.TemporaryDirectory(prefix="investor-digest-") as directory:
        temporary = Path(directory)
        name = temporary / "DisplayName.swift"
        name.write_text("import Foundation\n" + block)
        binary = temporary / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", "-D", "DEBUG", *foundation,
                        "App/InvestorDigestViews.swift", str(name), "tests/native/investor_digest_check.swift", "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    sys.exit(main())
