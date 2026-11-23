"""Source checks for Company → About business profiles, independent of SwiftUI."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    with tempfile.TemporaryDirectory(prefix="kea-company-about-") as directory:
        binary = Path(directory) / "company-about"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", "App/ResearchModels.swift",
                        "App/CompanyAbout.swift", "tests/native/company_about_check.swift", "-o", str(binary)],
                       cwd=ROOT, check=True, timeout=300)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    sys.exit(main())
