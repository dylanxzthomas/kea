"""Verify local portfolio storage and arithmetic without provider access."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def main():
    with tempfile.TemporaryDirectory(prefix="kea-position-check-") as folder:
        executable = Path(folder) / "check"
        resources = Path(folder) / "IncludedFinancials"
        resources.mkdir()
        for name in ("Listed-histories.json", "Stock-screens.json"):
            shutil.copyfile(ROOT / "App" / "IncludedFinancials" / name, resources / name)
        subprocess.run(["xcrun", "swiftc", "-parse-as-library", *SOURCES, "App/PortfolioPositions.swift", "App/ImportedBrokerageActivity.swift",
                        "tests/native/portfolio_positions_check.swift",
                        "-o", str(executable)], cwd=ROOT, timeout=120, check=True)
        subprocess.run([str(executable)], check=True, timeout=30)


if __name__ == "__main__":
    main()
