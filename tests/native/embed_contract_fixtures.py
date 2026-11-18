"""Embed contracts/fixtures/*.json into the Debug-only App/ContractFixtures.swift gallery.

Run from the repository root after the integration owner updates contract fixtures.
tests/native/native_fixture_check.swift fails when the embedded copies drift.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT / "contracts" / "fixtures"
OUTPUT = ROOT / "App" / "ContractFixtures.swift"

HEADER = '''#if DEBUG
import Foundation

// GENERATED from contracts/fixtures/*.json — do not edit by hand.
// Regenerate: python3 tests/native/embed_contract_fixtures.py. tests/native/native_fixture_check.swift
// fails if these copies drift from the canonical contract fixtures.
// These are SYNTHETIC wire-contract fixtures (fictional accessions, dates and text). They are
// shown only inside the Debug "Contract state previews" gallery, always labeled, never saved,
// cached or mixed into Today.

struct ContractFixture: Identifiable {
    let name: String
    let json: String
    var id: String { name }

    func decode() throws -> ResearchFixtureEnvelope {
        try ResearchJSON.decoder.decode(ResearchFixtureEnvelope.self, from: Data(json.utf8))
    }

    static let all: [ContractFixture] = [
'''


def main():
    parts = []
    for path in sorted(FIXTURES.glob("*.json")):
        text = path.read_text()
        if '"""#' in text:
            raise SystemExit(f"{path.name} cannot be embedded as a raw string")
        trailing = text.endswith("\n")
        body = text[:-1] if trailing else text
        suffix = ' + "\\n"' if trailing else ""
        parts.append(f'        ContractFixture(name: "{path.name}", json: #"""\n{body}\n"""#{suffix}),')
    OUTPUT.write_text(HEADER + "\n".join(parts) + "\n    ]\n}\n#endif\n")
    print(f"Embedded {len(parts)} fixtures into {OUTPUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
