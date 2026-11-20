"""Run the actual pure settings lifecycle with authored callback interleavings."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main() -> int:
    view = (ROOT / "App/SettingsViews.swift").read_text()
    start = "// BEGIN FOUNDATION SETTINGS LIFECYCLE\n"
    end = "// END FOUNDATION SETTINGS LIFECYCLE"
    assert view.count(start) == view.count(end) == 1
    production = view.split(start, 1)[1].split(end, 1)[0]
    with tempfile.TemporaryDirectory(prefix="settings-lifecycle-") as directory:
        temporary = Path(directory)
        source = temporary / "check.swift"
        source.write_text("import Foundation\n" + production + (ROOT / "tests/native/settings_panel_lifecycle_check.swift").read_text())
        binary = temporary / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", str(source), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=120)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=30)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
