# Local pilot storage

`backend/storage.py` adds a dependency-free SQLite adapter for local source → research → review → reader integration. **PostgreSQL remains the hosted architecture.** This adapter is not a deployed service, authenticated review console, durable job queue, backup system or model budget ledger.

## Interfaces

```python
from backend.storage import PilotStore

# Operator-owned local database; explicit path, no default or environment lookup.
with PilotStore(path) as store:
    store.save_version(version, storage_basis=reviewed_storage_basis)
    store.save_review(review)  # includes rejected review history; no publication
    store.publish(version.id, review, published_at=original_publication_time)

# Open one read-only connection per reader request/thread.
with PilotStore(path, read_only=True) as reader:
    publications = reader.list_published(company_id, at=current_time, limit=100)
```

- `save_evidence(evidence, storage_basis=...)`, `get_evidence(id, source_version)` preserve exact typed snapshots. Evidence retrieval is an operator capability, not permission to expose excerpts publicly.
- `save_version(version, storage_basis=...)` atomically persists all packet evidence and the immutable validated version, including exact Decimal strings, source times and generation provenance. Repeated identical saves coalesce. Reusing an evidence or version identity with altered content or storage basis raises `StorageError` and rolls back the complete transaction.
- `get_version(id)` returns `ResearchVersion | None` for operator review. It is deliberately **not** a public reader method.
- `save_review(review)` retains a review receipt without publishing. Reviewer authentication and actual source review belong to the operator layer; this class cannot establish that a named reviewer performed those checks.
- `publish(version_id, review, published_at=...)` calls the research core's publication validator before creating the receipt/publication links in one transaction. It requires approval, semantic/numeric checks, exact version/packet binding, ordered times and current source permissions. Invalid approval cannot produce a partially visible record.
- `get_published(id, at=...)` returns `PublishedResearch | None`, reconstructs the version through a closed codec and repeats core validation. Expired permission, corruption, altered raw output or serving before publication fail closed with `StorageError`. Publication timestamps stay original.
- `list_published(company_id, at=..., limit=100)` returns a tuple, ordered by original publication time then ID. It excludes permission-expired records; corrupt/ineligible non-expiry records raise rather than silently becoming an empty successful feed. Limit must be 1–100. Demo status remains on every version; caller/exporter must enforce demo/live separation.

## Integrity and storage permission

Source identity is `(evidence.id, source_version)`. Research IDs are verified against the pipeline's content-addressed packet/draft/provenance identity. Stored JSON is canonical UTF-8 with a SHA-256 digest and a 2 MB snapshot cap. Closed v1 codecs reconstruct known dataclasses and immutable tuples, preserve Decimal values, reject unknown/missing fields and validate cited output again. No pickle or dynamic class import is used. A checksum is corruption detection, not authentication against someone who controls the database file.

`SourcePermissions` currently covers model/excerpt/derivative use, not storage. Every save therefore requires an explicit nonempty `storage_basis` supplied by an operator who reviewed retention rights. Recording that text is an audit boundary, not automatic legal verification. There is no default permission derived from a public URL. The caller must not persist material whose storage is unsupported.

Schema v1 uses `PRAGMA user_version`. New writer databases migrate transactionally from 0 to 1; unknown versions are rejected without alteration. Schema-v1 readers use SQLite URI `mode=ro`, never create a missing database, never migrate and reject write methods. SQLite foreign keys and immediate writer transactions protect links/atomic publication. Each connection stays on its creating thread; use one read-only connection per request. This local pilot does not implement multi-host writer coordination, encryption, retention/deletion jobs, PostgreSQL migrations or disaster recovery.

## Verification

The 17 storage tests use only conspicuously synthetic evidence and an injected test provider. They cover restart persistence, source time preservation, idempotency, evidence conflicts and complete rollback, mandatory storage basis, rejected/mismatched approval, publication immutability, expiry filtering, source corruption, modified versions, unknown migrations, read-only behavior and publication time bounds. Run after the core branch is integrated:

```sh
python3 -m unittest discover -s tests -p 'test_storage.py' -v
python3 -m unittest discover -s tests
```

No live SEC, paid model or actual operator review was exercised. Passing fixtures do not validate real research quality or authorize a public release.
