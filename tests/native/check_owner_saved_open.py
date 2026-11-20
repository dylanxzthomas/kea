"""Check Settings › Privately saved opening against the actual Store with authored fixtures.

Compiles the production helper between the FOUNDATION SAVED OPENING markers in
App/OwnerWorkspaceViews.swift with the private-owner Foundation sources.
No source, provider, model, network, credential or real app data is involved.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402  (same Foundation source set as CI)


def block(text: str, start: str, end: str) -> str:
    assert text.count(start) == 1, start
    return text.split(start, 1)[1].split(end, 1)[0]


def main() -> int:
    views = (ROOT / "App/OwnerWorkspaceViews.swift").read_text()
    production = block(views, "// BEGIN FOUNDATION SAVED OPENING\n", "// END FOUNDATION SAVED OPENING")
    with tempfile.TemporaryDirectory(prefix="owner-saved-open-") as directory:
        temporary = Path(directory)
        helper = temporary / "saved_opening.swift"
        helper.write_text("import Foundation\n" + production)
        binary = temporary / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, str(helper),
                        "tests/native/owner_saved_open_check.swift", "-o", str(binary)], cwd=ROOT, check=True, timeout=240)
        fixtures = temporary / "fixtures"
        subprocess.run([sys.executable, "-m", "tests.native.write_owner_fixtures", str(fixtures)], cwd=ROOT, check=True, timeout=30)
        subprocess.run([str(binary), str(fixtures)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
