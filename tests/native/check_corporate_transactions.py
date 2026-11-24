"""Check the included transaction receipt and its applicable listings."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402


def main():
    with tempfile.TemporaryDirectory(prefix="kea-transactions-") as directory:
        executable = Path(directory) / "check"
        subprocess.run(["xcrun", "swiftc", "-parse-as-library", *SOURCES, "tests/native/corporate_transactions_check.swift", "-o", str(executable)],
                       cwd=ROOT, check=True, timeout=120)
        subprocess.run([str(executable), "App/IncludedFinancials/corporate-transaction.json",
                        "App/IncludedFinancials/corporate-transaction-eaglerock.json",
                        "App/IncludedFinancials/corporate-transaction-insmed.json"],
                       cwd=ROOT, check=True, timeout=30)


if __name__ == "__main__":
    main()
