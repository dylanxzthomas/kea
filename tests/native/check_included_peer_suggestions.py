"""Included peer suggestions (CLAUDE-128): Compare's first entry prepares the bundled directory off the main thread; independent of SwiftUI."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from check_owner_native import SOURCES  # noqa: E402

RESOURCES = ("Listing-directory.json", "Stock-screens.json", "Listed-histories.json")
BLOCKS = ("SEC PEER COMPARISON", "INCLUDED LISTING SEARCH", "INCLUDED PEER SUGGESTIONS")


def block(source: str, name: str) -> str:
    start, end = f"// BEGIN FOUNDATION {name}\n", f"// END FOUNDATION {name}"
    assert source.count(start) == source.count(end) == 1
    return source.split(start, 1)[1].split(end, 1)[0]


def main():
    views = (ROOT / "App/CompanyViews.swift").read_text()
    with tempfile.TemporaryDirectory(prefix="included-peers-") as directory:
        folder = Path(directory)
        entry = folder / "check.swift"
        entry.write_text("import Foundation\n" + "".join(block(views, name) for name in BLOCKS)
                         + (ROOT / "tests/native/included_peer_suggestions_check.swift").read_text())
        # The bundled directory and archives are read through Bundle.main, beside the executable.
        (folder / "IncludedFinancials").mkdir()
        for name in RESOURCES:
            shutil.copyfile(ROOT / "App" / "IncludedFinancials" / name, folder / "IncludedFinancials" / name)
        binary = folder / "check"
        subprocess.run(["xcrun", "swiftc", "-O", "-wmo", "-swift-version", "5", "-parse-as-library", *SOURCES, str(entry),
                        "-o", str(binary)], cwd=ROOT, check=True, timeout=400)
        # Each run starts cold: the replaced main-thread derivation first, then the prepared suggestions.
        subprocess.run([str(binary), "--before"], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=120)


if __name__ == "__main__":
    sys.exit(main())
