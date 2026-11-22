"""Exercise the actual brief presentation policy and reader geometry with authored data."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from scripts.check_owner_native import SOURCES


def main() -> int:
    reader = (ROOT / "App/OwnerDraftReader.swift").read_text()
    start = "// BEGIN FOUNDATION BRIEF PRESENTATION\n"
    end = "// END FOUNDATION BRIEF PRESENTATION"
    assert reader.count(start) == reader.count(end) == 1
    policy = reader.split(start, 1)[1].split(end, 1)[0]
    route_start, route_end = "// BEGIN FOUNDATION DRAFT ROUTE\n", "// END FOUNDATION DRAFT ROUTE"
    assert reader.count(route_start) == reader.count(route_end) == 1
    route = reader.split(route_start, 1)[1].split(route_end, 1)[0]
    geometry = "private final class OwnerReaderLayout {" + reader.split("private final class OwnerReaderLayout {", 1)[1].split("\nprivate extension View", 1)[0]
    with tempfile.TemporaryDirectory(prefix="owner-brief-presentation-") as directory:
        temporary = Path(directory)
        source = temporary / "check.swift"
        source.write_text("import Foundation\n" + policy + route + geometry + (ROOT / "tests/native/owner_brief_presentation_check.swift").read_text())
        binary = temporary / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, str(source), "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=240)
        fixtures = temporary / "fixtures"
        subprocess.run([sys.executable, "-m", "tests.native.write_owner_fixtures", str(fixtures)], cwd=ROOT, check=True, timeout=30)
        subprocess.run([str(binary), str(fixtures)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
