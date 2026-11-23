"""Compile the production company display-name rule with the shared models and check it."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="company-display-name-") as directory:
        binary = Path(directory) / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", "App/ResearchModels.swift",
                        "tests/native/company_display_name_check.swift", "-o", str(binary)], cwd=ROOT, check=True, timeout=240)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
