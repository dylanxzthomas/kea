"""Run authored section-checkpoint regressions against the actual reader helper."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("xcrun"), "Requires the macOS Swift Foundation toolchain")
class OwnerReaderLayoutTests(unittest.TestCase):
    def test_actual_section_checkpoint_geometry_and_lifetime_state(self):
        reader = (ROOT / "App/OwnerDraftReader.swift").read_text()
        helper = "private final class OwnerReaderLayout {" + reader.split("private final class OwnerReaderLayout {", 1)[1].split("\nprivate extension View", 1)[0]
        harness = (ROOT / "tests/native/owner_reader_layout_check.swift").read_text()
        with tempfile.TemporaryDirectory(prefix="owner-reader-layout-") as directory:
            source = Path(directory) / "check.swift"
            binary = Path(directory) / "check"
            source.write_text("import Foundation\n" + helper + harness)
            compiled = subprocess.run(["xcrun", "swiftc", "-parse-as-library", str(source), "-o", str(binary)], capture_output=True, text=True, timeout=60)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("PASS: 27 reading-section cases", result.stdout)


if __name__ == "__main__":
    unittest.main()
