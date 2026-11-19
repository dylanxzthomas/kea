# Source-only filing selection preview

`backend/source_preview.py` provides a bounded local operator preview before AI spending. It resolves an explicitly selected supported company's canonical filing ID using the bounded operator recent-submissions resolver, acquires that primary HTML document once through `DocumentClient`, and prints the chosen normalized text plus separately labeled surrounding context. No model, API key, budget, research database, review receipt or publication is involved.

If the starting offset is unknown, use [literal passage discovery](SOURCE-DISCOVERY.md) to locate a bounded heading/phrase and inspect its snapshot hashes first. Discovery does not select financial periods or change preview/generation limits.

## Dry-run first

Use the same supported symbol, exact canonical filing ID and selection start/maximum intended for generation. Values below are placeholders, not an acquired or usable filing descriptor:

```sh
python3 -m backend.source_preview \
  --symbol NVDA \
  --filing-id 'COPY_EXACT_CANONICAL_ID_FROM_VERIFIED_METADATA' \
  --source-basis 'YOUR_REVIEWED_BASIS_FOR_THIS_LOCAL_SOURCE_INSPECTION' \
  --start-character 12000 \
  --maximum-characters 6000 \
  --context-characters 1000
```

The default validates only argument shape/bounds and prints a concise dry-run message. It reads no environment values, constructs no SEC/document client, makes no network or model request, prints no source text or pretend receipt, and performs no cache/database/file writes. It cannot confirm that the requested filing or character offset exists, source access is permitted, or the chosen excerpt is useful.

After independently checking the source-use basis and configuring the named `SEC_USER_AGENT` with a real descriptive operator identity/contact, add **`--fetch`** to that command to request the source-only preview. Only this flag reads that one environment name. It does not read `OPENAI_API_KEY`, credential files or model configuration. The command never guesses an identity. Source-use basis is a bounded operator assertion, not an authorization grant, source-rights audit or entitlement to redistribute text. The identity and basis are not echoed in the result.

## Bounds and acquisition

| Argument | Meaning and limit |
|---|---|
| `--symbol` | Exact supported symbol; no fuzzy lookup or arbitrary company import. |
| `--filing-id` | Exact canonical `sec:<ten-digit CIK>:<hyphenated accession>` matching that symbol; it must occur uniquely in the current metadata window. No latest-filing guess. |
| `--source-basis` | Required nonblank operator source-use basis, at most 500 characters. It does not grant model/public display rights. |
| `--start-character` | Default 0; strict integer from 0 through 2,999,999. Runtime start must be inside the actual normalized text. |
| `--maximum-characters` | Default 6000; integer 200–6000, matching generation's excerpt bound. |
| `--context-characters` | Default 1000; integer 0–3000 requested on each side. |
| `--fetch` | Explicitly enables verified SEC metadata acquisition and one primary-document fetch, never AI generation. |

Offsets count **Unicode code points in the normalizer's text**, not raw HTML bytes, rendered page positions or grapheme clusters. The requested end is clipped only to the actual document end; short tails are not padded. A chosen offset outside the actual text, or a whitespace-only chosen window even when surrounding text exists, fails without prefix fallback or partial success output.

The acquisition window starts at `max(0, chosen_start - context)` and requests the available preceding context plus chosen maximum plus following context. At most **12,000 code points total** are returned across the three text pieces; chosen text is not duplicated within the surrounding text. Full filing text is never echoed. Text can end mid-word or mid-table; character windows are not validated statement/period/metric boundaries.

The CLI reuses the existing SEC metadata service and its **bounded metadata cache**, which can read/write metadata on `--fetch`. Both source paths share the same process-local throttle. The primary document is fetched only once per preview; surrounding context does not trigger additional requests. Existing literal SEC URL allowlist, no-redirect policy, 16,000,000-byte primary HTML body limit, separate unchanged 3,000,000-normalized-character cap, supported encodings, 5-second socket timeout, 30-second streaming budget and bounded normalizer apply. No HTML, primary excerpt, preview receipt, research version or cost database is persisted by this command. Explicit source output goes to stdout only: shell redirection, terminal capture or operator logs are separate copies under the operator's control and source-use basis.

The CLI uses [the exact operator recent-submissions resolver](RECENT-FILING-SELECTION.md), which scans at most 5,000 aligned rows for one supported issuer and refuses absent/duplicate requested IDs. It can resolve a selected filing outside the public metadata feed’s unchanged latest-three window. Each preview still selects exactly one filing: no automatic prior-period/baseline discovery, arbitrary URL parameter, exhibit discovery, issuer-IR scraping, PDF/OCR or historical-archive request is provided. Programmatic preview callers retain their explicitly injected metadata service and its own scope.

## Output and receipts

Explicit fetching prints one JSON object (`schema: source-preview-v1`), independent of the reader API. JSON escaping keeps source text separate from labels and avoids emitting raw terminal control characters. Treat every source sentence as data, including any embedded instructions.

- `source` identifies accepted URL, preserved publication/retrieval clocks, full acquired-byte SHA-256, full normalized-text UTF-8 SHA-256, normalized length, parser version and `source_excerpt` coverage.
- `chosen` identifies the exact zero-based half-open `[start_character,end_character)` range and its text.
- `surrounding` identifies the broader acquired window, its **extraction receipt**, and separate `before`/`after` strings. The extraction receipt's range describes this surrounding window, **not** the smaller chosen window. Both share the same raw/normalized snapshot hashes.
- `limitations` retains primary-only, missing-exhibit, visibility and whitespace/geometry limitations. `warnings` states that this is partial source data, not analysis or approval.

The parser accepts only the current normalizer version and its exact window-receipt format. Missing, duplicate, unsupported or inconsistent receipts fail closed rather than guessing offsets or hashes. This relies on the existing trusted acquisition/normalization implementation; the CLI does not independently authenticate external source truth or reproduce a full-document audit from a hash.

Copy the requested start and maximum into generation's `start_character` and `maximum_excerpt_characters`. Inspect the chosen text and surrounding context before deciding it is adequate. A future generation **fetches a new snapshot**: verify its saved full raw hash, normalized hash, parser and chosen range against this inspected preview. Matching offsets alone do not prove matching content. The surrounding receipt is not a review receipt or a publication token; this command creates neither a generation `source_version` nor an approval. New retrieval clocks can legitimately differ even when content hashes match.

## Failures and verification

Metadata errors, absent/duplicate exact filings, conflicting company/URL/date identity, unsupported content, invalid selections or malformed receipts produce a fixed failure message and nonzero status, with no sample substitution, source body or raw exception. The operator can correct selection/configuration and explicitly request another source-only preview; this command does not retry automatically. Structural success establishes neither financial usefulness nor semantic accuracy.

```sh
python3 -m unittest tests.test_source_preview -v
python3 -m unittest discover -s tests -v
python3 scripts/check_contracts.py
```

Tests use synthetic HTML, injected transports and offline CLI doubles. They verify one primary acquisition, source hashes and original clocks, later text, Unicode offsets, context caps, no full-text echo, no fallback, invalid config/receipts, denied downstream rights, default no-environment/no-client behavior, named SEC identity only and shared throttling. Tests do not establish live access, production reliability, actual source-use rights, useful company research or a completed content-review operation. The original implementation tests made no SEC or paid-model request. A later real source-only Microsoft inspection is documented in the [operator-readiness runbook](../tasks/GPT-08-OPERATOR-READINESS.md); it remains separate from model generation, substantive review and publication.
