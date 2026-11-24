"""Check saved DCF case comparison (CLAUDE-99) with authored inputs."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import FEATURE_SOURCES, SOURCES  # noqa: E402


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="dcf-cases-") as directory:
        binary = Path(directory) / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, *FEATURE_SOURCES["company_valuation"],
                        "tests/native/dcf_case_comparison_check.swift", "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    sys.exit(main())
