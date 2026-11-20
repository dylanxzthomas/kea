"""Exercise production pure question presentation with authored data only by default.

Optionally pass exactly supported-job, unavailable-job and bound-draft file paths
for the integration owner's explicit, credential-free review. No cache scanning.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from scripts.check_owner_native import SOURCES


def main() -> int:
    if len(sys.argv) not in (1, 4):
        raise SystemExit("Expected no arguments, or exactly three explicitly authorized JSON artifacts.")
    view = (ROOT / "App/OwnerQuestionViews.swift").read_text()
    start = "// BEGIN FOUNDATION QUESTION PRESENTATION\n"
    end = "// END FOUNDATION QUESTION PRESENTATION"
    assert view.count(start) == view.count(end) == 1
    production = view.split(start, 1)[1].split(end, 1)[0]
    with tempfile.TemporaryDirectory(prefix="owner-question-ux-") as directory:
        temporary = Path(directory)
        source = temporary / "question_ux_check.swift"
        source.write_text("import Foundation\n" + production + (ROOT / "tests/native/owner_question_ux_check.swift").read_text())
        binary = temporary / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, str(source), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=240)
        fixtures = temporary / "fixtures"
        subprocess.run([sys.executable, "-m", "tests.native.write_owner_fixtures", str(fixtures)], cwd=ROOT, check=True, timeout=30)
        subprocess.run([str(binary), str(fixtures), *sys.argv[1:]], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
