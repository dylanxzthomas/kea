"""Run the company reported revenue checks with authored and optional retained SEC receipts."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="company-latest-report-") as directory:
        binary = Path(directory) / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, "App/CompanyLatestReport.swift",
                        "tests/native/company_latest_report_check.swift", "-o", str(binary)], cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary), *sys.argv[1:]], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
