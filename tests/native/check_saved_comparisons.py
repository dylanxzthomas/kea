"""Exercise saved comparisons with the active comparison models and confirm the desk keeps them private and separate."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import FEATURE_SOURCES, SOURCES


def main():
    source = (ROOT / "App/CompanyViews.swift").read_text()
    desk = source[source.index("private struct CompanyComparisonDesk"):]

    # Static guarantees in the SwiftUI desk:
    # 1. Sample mode never shows or uses saved comparisons.
    assert "if !demo { savedComparisons }" in desk, "saved comparisons must stay out of sample mode"
    selection = desk[desk.index("private var selections: [String]"):desk.index("@State private var reports:")]
    assert "demo ? sampleSelections : privateSelections" in selection
    assert "if demo { sampleSelections = newValue }" in selection and "else { privateSelections = newValue }" in selection
    # 2. Saved comparisons keep their own storage; scope and screen code don't touch them, and they don't touch scope or screens.
    saved_code = desk[desk.index("// MARK: Saved comparisons"):desk.index("// MARK: Scope")]
    scope_code = desk[desk.index("// MARK: Scope"):desk.index("private var screenEditor")]
    for token in ("scopeRaw", "screenData", "lastScreenID", "watchlist", "PositionBook"):
        assert token not in saved_code, f"saved comparisons must not touch {token}"
    for token in ("groupData", "SavedComparison"):
        assert token not in scope_code, f"scope code must not touch {token}"
    # 3. Reopening respects the manual selection limit and the loader still covers every company.
    assert "prefix(comparisonLimit)" in saved_code
    load_key = desk[desk.index("private var loadKey"):desk.index("private var currentReportsFinished")]
    assert "group" not in load_key.lower() and "scope" not in load_key.lower()

    with tempfile.TemporaryDirectory(prefix="kea-saved-comparisons-") as directory:
        folder = Path(directory)
        models = source[source.index("private struct ComparisonFigures"):source.index("private struct CompanyComparisonDesk")]
        entry = folder / "SavedComparisonsTest.swift"
        entry.write_text("import Foundation\n" + models + (ROOT / "tests/native/saved_comparisons_check.swift").read_text())
        binary = folder / "saved-comparisons"
        extra = [path for path in FEATURE_SOURCES["company_cash_generation"] if path not in SOURCES]
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, *extra,
                        str(entry), "-o", str(binary)], cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], check=True, timeout=30)
    print("Static: saved comparisons stay out of sample mode, keep their own storage, respect the selection limit and leave scope, screens and loading alone.")


if __name__ == "__main__":
    sys.exit(main())
