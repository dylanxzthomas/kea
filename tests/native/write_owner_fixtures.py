"""Write authored owner fixtures to an explicit temporary test directory.

Uses the actual generation-shaped fixture, SQLite reopen and owner projection.
No real source/provider/token/credential/network call is involved.
"""
import argparse
import json
from pathlib import Path
import tempfile

from backend.owner_api import DatabaseOwnerReader, OwnerResearchService
from backend.storage import PilotStore
from tests.test_owner_api import BASIS, fixture


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    output = parser.parse_args().output
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="owner-fixture-db-") as directory:
        database = Path(directory) / "fictional.sqlite3"
        with PilotStore(database) as store:
            version = fixture()
            store.save_version(version, storage_basis=BASIS)
        service = OwnerResearchService(DatabaseOwnerReader(database), owner_inspection=True)
        for name, payload in (
            ("draft", service.draft("NVDA", version.id)),
            ("drafts", service.drafts("NVDA")),
            ("companies", service.companies()),
        ):
            (output / (name + ".json")).write_text(json.dumps(payload, ensure_ascii=False))


if __name__ == "__main__":
    main()
