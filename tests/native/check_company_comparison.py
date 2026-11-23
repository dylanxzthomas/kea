"""Exercise the Companies screener's Swift projections with deterministic financial records."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import FEATURE_SOURCES, SOURCES


def main():
    with tempfile.TemporaryDirectory(prefix="kea-stock-compare-") as directory:
        folder = Path(directory)
        source = (ROOT / "App/CompanyViews.swift").read_text()
        models = source[source.index("private struct ComparisonFigures"):source.index("private struct CompanyComparisonDesk")]
        entry = folder / "ComparisonTest.swift"
        entry.write_text("import Foundation\n" + models + (ROOT / "tests/native/company_comparison_check.swift").read_text())
        binary = folder / "stock-check"
        # The screener's figures now include same-filing cash generation (CompanyCashGeneration and the
        # scorecard it reuses), so compile the same feature sources the cash-generation check uses.
        extra = [path for path in FEATURE_SOURCES["company_cash_generation"] if path not in SOURCES]
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, *extra,
                        str(entry), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    main()
