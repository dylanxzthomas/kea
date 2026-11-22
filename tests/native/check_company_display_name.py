"""Compile the production company display-name rule with the shared models and check it."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main() -> int:
    views = (ROOT / "App/CompanyViews.swift").read_text()
    start, end = "// BEGIN FOUNDATION COMPANY DISPLAY NAME\n", "// END FOUNDATION COMPANY DISPLAY NAME"
    assert views.count(start) == views.count(end) == 1
    block = views.split(start, 1)[1].split(end, 1)[0]
    with tempfile.TemporaryDirectory(prefix="company-display-name-") as directory:
        temporary = Path(directory)
        source = temporary / "check.swift"
        source.write_text("import Foundation\n" + block + (ROOT / "tests/native/company_display_name_check.swift").read_text())
        binary = temporary / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", "App/ResearchModels.swift", str(source),
                        "-o", str(binary)], cwd=ROOT, check=True, timeout=240)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
