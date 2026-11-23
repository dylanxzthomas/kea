"""Exercise the Companies screener's Swift projections with deterministic financial records."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES


def main():
    with tempfile.TemporaryDirectory(prefix="kea-stock-compare-") as directory:
        folder = Path(directory)
        source = (ROOT / "App/CompanyViews.swift").read_text()
        models = source[source.index("private struct ComparisonFigures"):source.index("private struct CompanyComparisonDesk")]
        entry = folder / "ComparisonTest.swift"
        entry.write_text("import Foundation\n" + models + (ROOT / "tests/native/company_comparison_check.swift").read_text())
        binary = folder / "stock-check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES,
                        "App/CompanyLatestReport.swift", "App/ResearchSamples.swift", str(entry), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    main()
