# Local manual source review and publication

`backend/operator_cli.py` provides a small operator workflow for the existing SQLite pilot. It is a local terminal tool, **not an authenticated production review console**. Local filesystem permissions determine who can read the database and submit receipt files. A typed reviewer ID is an operator assertion, not independently authenticated identity. No source, model, paid API, server route, public access or notification is created by these commands.

## 1. Initialize an empty database when needed

```sh
python3 -m backend.operator_cli init --db /absolute/path/pilot.sqlite3
```

The path is mandatory; no environment or default path is used. Its parent directory must already exist. Initialization exclusively creates a new file with owner-only permissions and refuses an existing path without migration or changes. It creates an empty schema, not demonstration research, review approvals or seed publications. A failed initialization can leave the newly created empty file for operator inspection; it does not delete an existing database.

The acquisition/research pipeline separately saves a real validated version using `PilotStore.save_version(..., storage_basis=...)`. This CLI does not ingest arbitrary raw research JSON, fabricate a model result or provide a storage-permission default. Keep the exact returned research version ID.

## 2. Inspect a stored version before reviewing it

```sh
python3 -m backend.operator_cli show --db /absolute/path/pilot.sqlite3 --version 'research:EXACT_64_CHARACTER_HEX_ID'
```

Replace the descriptive ID above with the actual content-addressed ID. The command opens an existing schema-v1 database read-only, verifies its stored version and prints:

- Immutable research/event/company IDs and source-packet hash.
- Provider/model identity, test marker, policy version, actual generation timestamps, reported usage and recorded cost.
- Exact acquired source excerpts, original URLs, publication/retrieval times, source versions and asserted permission basis/expiry.
- Source quotations, qualified interpretations and their exact citation bindings.
- Recorded unknowns, open questions, normalized financial identities and deterministic comparison inputs/results.

Dynamic values are JSON-quoted so terminal control characters cannot execute and escaped source text remains recoverable. The immutable stored version remains unchanged. The displayed `review_required` state is the version's original state; it is not a lookup of whether that version has subsequently been published.

An exact quotation match is not proof of semantic correctness. Open the actual sources, check omitted attachments and passage context, verify periods, units, accounting definitions and calculations, and confirm that the acquired material's use and storage remain permitted. The CLI does not perform those substantive checks for you.

There is no pending-list command because the storage adapter does not yet expose a bounded version-list interface. Use the version ID returned by the pipeline. This task does not add ad hoc SQL queries or expand shared storage APIs.

## 3. Manually author the review receipt

Create a UTF-8 JSON file yourself, after inspection. The exact required fields are:

| Field | Required meaning |
|---|---|
| `reviewer_id` | Explicit nonempty operator identity; no generated default. |
| `version_id` | Exact research version ID inspected. |
| `packet_hash` | Exact source-packet fingerprint shown by inspection. |
| `reviewed_at` | Actual explicit review timestamp, with seconds and timezone. |
| `approved` | A JSON boolean recording the substantive decision. |
| `semantic_entailment_checked` | A JSON boolean; true only after the source-context check. |
| `numeric_context_checked` | A JSON boolean; true only after checking relevant numerical context. |
| `notes` | Nonempty substantive source/numeric review notes. |

The CLI does not emit a preapproved receipt or offer an `--approve` shortcut. Missing/unknown/duplicate fields, string/numeric substitutes for boolean checks, unbound IDs, malformed clocks and oversized files are rejected before a writer connection opens. Receipt files are capped at 16 KB. Rejected decisions cannot create a publication; rejected review retention remains available through the operator storage API, not this publish command.

## 4. Publish the exact reviewed version locally

```sh
python3 -m backend.operator_cli publish --db /absolute/path/pilot.sqlite3 --version 'research:EXACT_64_CHARACTER_HEX_ID' --review-json /absolute/path/manual-review.json --published-at '2026-11-18T21:00:00Z'
```

Use the actual version ID and publication time, not the illustrative values above. `--published-at` may be omitted to use current UTC. The review timestamp and reviewer identity never default. Core validation runs first against a read-only version and again inside the storage transaction. Approval, source/numeric checks, packet/version binding, chronological ordering, unchanged output/provenance and current source permissions must all pass. Invalid approval cannot partially save a review/publication.

Publication links are immutable. Repeating the identical receipt and original publication timestamp is idempotent; supplying a different timestamp for an existing publication is not an update operation. Retain the successful timestamp printed by the command. A correction needs a new research version and a fresh substantive review, not silent replacement.

The current reader-export lane still rejects synthetic/test research even if it was manually marked published in the local database. Publication does not itself expose data through HTTP, deliver alerts or authorize a public release.

## Checks and limits

Run `python3 -m unittest discover -s tests -p 'test_operator_cli.py' -v`. Tests use synthetic local evidence and injected callbacks only. They cover strict manual receipt parsing, unchanged database bytes after invalid actions, read-only inspection, exact version binding, publication approval/timing and initialization. They do not establish actual research quality, reviewer authentication, real-source permission or operational provider behavior.
