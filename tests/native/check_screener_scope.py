"""Exercise the screener's company scope and confirm it can't disturb manual comparison rows."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def block(source: str, name: str) -> str:
    start, end = f"// BEGIN FOUNDATION {name}", f"// END FOUNDATION {name}"
    return source[source.index(start):source.index(end) + len(end)]


def main():
    source = (ROOT / "App/CompanyViews.swift").read_text()
    desk = source[source.index("private struct CompanyComparisonDesk"):]
    desk = desk[:desk.index("\nprivate struct ", 1) if "\nprivate struct " in desk[1:] else len(desk)]

    # Static guarantees in the SwiftUI desk (not reachable from a Foundation test):
    # 1. Scope code never touches the manual comparison rows.
    scope_code = desk[desk.index("// MARK: Scope"):desk.index("private var screenEditor")]
    scope_code += desk[desk.index("private var scopeResolution"):desk.index("private var loadKey")]
    assert "selections" not in scope_code, "scope code must not read or change the manual comparison rows"
    # 2. Figures load for every covered company regardless of scope, so changing scope reads nothing new.
    load_key = desk[desk.index("private var loadKey"):desk.index("private var currentReportsFinished")]
    assert "scope" not in load_key.lower(), "scope must not change what is loaded"
    # 3. Only the initializer, the existing row and table controls, and reopening a saved comparison
    #    (CLAUDE-68) mutate selections; scope adds none.
    mutations = re.findall(r"selections(?:\.append|\.removeAll|\s*=[^=])", desk)
    assert len(mutations) == 6, f"unexpected selections mutations: {mutations}"
    reopen = desk[desk.index("private func reopen(_ group: SavedComparison)"):desk.index("private func commitName")]
    assert "selections = tickers" in reopen
    # 4. Saved screens and the active screen keep their own storage keys.
    assert '@AppStorage("kea.comparison.savedScreen")' in desk and '@AppStorage("kea.comparison.activeScreen")' in desk
    assert "@AppStorage(ScreenerScope.storageKey)" in desk

    with tempfile.TemporaryDirectory(prefix="kea-screener-scope-") as directory:
        folder = Path(directory)
        entry = folder / "ScreenerScopeTest.swift"
        entry.write_text("import Foundation\n" + block(source, "SCREENER SCOPE") + "\n"
                         + (ROOT / "tests/native/screener_scope_check.swift").read_text())
        binary = folder / "screener-scope"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", "App/ResearchModels.swift",
                        str(entry), "-o", str(binary)], cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], check=True, timeout=30)
    print("Static: scope code leaves manual comparison rows and loading untouched; saved screens keep their storage.")


if __name__ == "__main__":
    sys.exit(main())
