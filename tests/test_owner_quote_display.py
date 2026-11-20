"""Exercise the exact private Swift display helper with authored quotations only.

Foundation-only compilation, not an app/simulator build. Actual closed Claim/Citation
declarations are extracted verbatim; no alternative implementation or source call.
"""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("xcrun"), "Requires the macOS Swift Foundation toolchain")
class OwnerQuoteDisplayTests(unittest.TestCase):
    def test_actual_swift_byte_containment_and_provenance(self):
        reader = (ROOT / "App/OwnerDraftReader.swift").read_text()
        helper = reader.split("// MARK: Contained quotation display (pure)\n", 1)[1].split("// MARK: - Route resolution", 1)[0]
        records = (ROOT / "App/OwnerResearchModels.swift").read_text()
        records = records[records.index("private struct OwnerFieldKey:"):records.index("struct OwnerSourcePermissions:")]
        harness = r'''
@main struct Check {
    static func main() throws {
        var checks = 0
        func check(_ facts: [OwnerDraftClaim], _ expected: [Int], _ label: String) {
            precondition(OwnerContainedQuoteDisplay.retainedIndices(facts) == expected, label)
            checks += 1
        }
        func claim(_ text: String, id: String = "E1", version: String = "v1", quote: String? = nil,
                   qualifier: String = "", extra: [[String: String]] = []) throws -> OwnerDraftClaim {
            let citations = [["evidenceId": id, "sourceVersion": version, "quote": quote ?? text]] + extra
            return try JSONDecoder().decode(OwnerDraftClaim.self, from: JSONSerialization.data(withJSONObject:
                ["text": text, "citations": citations, "qualifier": qualifier]))
        }
        let short = try claim("Revenue 120"), middle = try claim("Year 2026 | Revenue 120")
        let broad = try claim("USD millions | Year 2026 | Revenue 120 | Expenses 80")
        check([short, middle, broad], [2], "Nested table quotations retain the complete exact table")
        check([broad, middle, short], [0], "Containment does not depend on quote ordering")
        check([short, short, short], [0], "Equal duplicates retain their first occurrence deterministically")
        check([short], [0], "Single statement stays unchanged")
        check([], [], "Empty authored window is harmless")
        check([short, try claim(broad.text, id: "E2")], [0, 1], "Different source cannot cover a citation")
        check([short, try claim(broad.text, version: "v2")], [0, 1], "Different version cannot cover a citation")
        let extra = ["evidenceId": "E2", "sourceVersion": "v1", "quote": "Accounting note"]
        let protected = try claim(short.text, extra: [extra])
        check([protected, broad], [0, 1], "Additional citation protects the narrower statement")
        check([protected, try claim(broad.text, extra: [extra])], [1], "Every exact citation is covered before suppression")
        check([short, protected], [0, 1], "Later equal text with an extra citation never erases the first or loses the extra")
        check([protected, short], [0], "First equal text can cover a later citation subset")
        check([short, try claim(broad.text, quote: "Revenue 121")], [0, 1], "Contained display text alone cannot replace a missing citation witness")
        check([try claim(short.text, qualifier: "Possible interpretation."), broad], [0, 1], "Different qualifier cannot be lost")
        check([try claim(short.text, qualifier: "Same label"), try claim(broad.text, qualifier: "Same label")], [1], "Equal qualifier bytes remain present on the retained quotation")
        let composed = "caf\u{00e9}", decomposed = "cafe\u{0301}"
        precondition(composed == decomposed && Data(composed.utf8) != Data(decomposed.utf8))
        check([try claim(composed), try claim("Header " + decomposed)], [0, 1], "Canonical String equality does not imply contained UTF8 bytes")
        check([try claim("Revenue", quote: composed), try claim("Header Revenue", quote: "Header " + decomposed)], [0, 1], "Citation quotation uses exact Unicode bytes")
        check([try claim("Revenue", id: composed), try claim("Header Revenue", id: decomposed)], [0, 1], "Evidence IDs use exact Unicode bytes")
        check([try claim("Revenue", version: composed), try claim("Header Revenue", version: decomposed)], [0, 1], "Source versions use exact Unicode bytes")
        check([try claim("Revenue", qualifier: composed), try claim("Header Revenue", qualifier: decomposed)], [0, 1], "Qualifiers use exact Unicode bytes")
        check([try claim("🧾 Revenue 120"), try claim("Header 🧾 Revenue 120 end")], [1], "Multibyte exact containment works without character offsets")
        check(Array([short, middle, broad].prefix(2)), [1], "Only the current display window can supply the retained covering quote")
        let encoder = JSONEncoder();encoder.outputFormatting = [.sortedKeys]
        let before = try encoder.encode([short, middle, broad])
        _ = OwnerContainedQuoteDisplay.retainedIndices([short, middle, broad])
        let after = try encoder.encode([short, middle, broad])
        precondition(after == before)
        checks += 1
        print("PASS: \(checks) exact-byte quotation display cases; authored data, no network/model/app build.")
    }
}
'''
        with tempfile.TemporaryDirectory(prefix="owner-quote-display-") as directory:
            source = Path(directory) / "check.swift"
            binary = Path(directory) / "check"
            source.write_text("import Foundation\n" + records + helper + harness)
            compiled = subprocess.run(["xcrun", "swiftc", "-parse-as-library", str(source), "-o", str(binary)], capture_output=True, text=True, timeout=60)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(binary)], check=True, capture_output=True, text=True, timeout=10)
            self.assertIn("PASS: 22 exact-byte quotation display cases", result.stdout)


if __name__ == "__main__":
    unittest.main()
