"""Compile Portfolio's What changed selection (CLAUDE-90) with Today's filing selection and check it."""
from pathlib import Path
import shutil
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
    with tempfile.TemporaryDirectory(prefix="portfolio-changes-") as directory:
        temporary = Path(directory)
        source = temporary / "check.swift"
        source.write_text("import Foundation\nimport Combine\n" + block("App/TodayViews.swift", "TODAY FILING")
                          + block("App/PortfolioPositions.swift", "PORTFOLIO CHANGES")
                          + block("App/PortfolioPositions.swift", "SHARED LINKED FILING SCOPE")
                          + (ROOT / "tests/native/portfolio_changes_check.swift").read_text())
        binary = temporary / "check"
        resources = temporary / "IncludedFinancials"
        resources.mkdir()
        for name in ("Listed-earnings.json", "Listed-histories.json", "Stock-screens.json"):
            shutil.copyfile(ROOT / "App" / "IncludedFinancials" / name, resources / name)
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, str(source), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
