"""Company-page private entry: the production choice block plus the store's session-checked read."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def main() -> int:
    views = (ROOT / "App/OwnerWorkspace.swift").read_text()
    start, end = "// BEGIN FOUNDATION COMPANY BRIEF CHOICE\n", "// END FOUNDATION COMPANY BRIEF CHOICE"
    assert views.count(start) == views.count(end) == 1
    block = views.split(start, 1)[1].split(end, 1)[0]
    with tempfile.TemporaryDirectory(prefix="company-brief-entry-") as directory:
        temporary = Path(directory)
        source = temporary / "check.swift"
        source.write_text("import Foundation\n" + block + (ROOT / "tests/native/company_brief_entry_check.swift").read_text())
        binary = temporary / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, str(source), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        fixtures = temporary / "fixtures"
        subprocess.run([sys.executable, "-m", "tests.native.write_owner_fixtures", str(fixtures)], cwd=ROOT, check=True, timeout=60)
        subprocess.run([str(binary), str(fixtures)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
