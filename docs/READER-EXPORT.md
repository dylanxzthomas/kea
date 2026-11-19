# Reviewed research → reader v1

This is a narrow, **live-only** serialization lane used by the local reviewed reader. It adds no provider, generation route or automatic approval. The coordinated additive v1 analysis field exposes reviewed neutral interpretations without assigning a bullish or bearish stance. Actual source/model execution and content quality remain separately unverified.

```python
from backend.reader_export import export_brief, READER_EXPORT_LIMITATIONS

brief = export_brief(published, company=verified_company, now=export_timestamp)
feed = {
    "mode": "live",
    "generated_at": export_timestamp,
    "items": [brief],
    "warnings": list(READER_EXPORT_LIMITATIONS),
}
```

`published` must be a `backend.research.PublishedResearch` with an explicit substantive review receipt. `verified_company` is a v1 record with `symbol`, `name` and a zero-padded ten-digit `cik`; the caller resolves that association from a trusted company registry. The packet's canonical `company_id` must exactly equal that CIK. Passing a differently labeled company with the same input packet is rejected when its CIK differs; this adapter cannot independently establish that a caller's ticker/name belongs to a given CIK.

The exporter reruns `publish_research` against the original publication timestamp and the explicit export timestamp. This checks the source-bound immutable version, review approval, generation/output binding, and source permission expiry. It does not create a second review or claim a fresh retrieval. Unreviewed/draft records, failed approvals, changed outputs, wrong-company packets, expired permissions, non-SEC source hosts, missing acquired excerpts, future retrievals and any test/demo provenance fail closed. Demo serialization is intentionally unsupported rather than mapping a test result into live research.

## Preserved

- Brief ID remains the pipeline's stable research-version ID.
- Evidence IDs, original URLs, exact acquired excerpts, publication timestamps and actual retrieval timestamps remain unchanged.
- Facts and summary remain the pipeline's extractive, substantively reviewed quotations. Repeated references to one evidence record are deduplicated only in the reader's list of evidence IDs.
- Reviewed interpretations enter the optional `analysis` array with `type=interpretation`, their original evidence IDs and the exact qualifier “Possible interpretation, not a forecast.” appended to their text. This qualifier survives export, saving and sharing. Up to eight claims of at most 2,000 Unicode code points each are accepted; an oversized reviewed claim fails export rather than being truncated. No metadata-only analysis is permitted. Legacy omission means empty; explicit null is invalid.
- The brief-level publication and retrieval fields select the latest actual source values. They are **source** times, not model-generation, human-review or export times. Each individual source retains its own values. The envelope's `generated_at` is the export time.
- Open questions remain questions. `kind=company_update` avoids inventing an earnings/event classification from an opaque event ID. The optional `filing_url` is omitted instead of arbitrarily nominating one of several sources as the primary filing.

## Deliberately omitted by reader v1

The pipeline's interpretations have no bullish/bearish stance, so `bull_case` and `bear_case` remain empty while `analysis` carries neutral reasoning. No interpretation is appended to source facts or summary. Typed calculations stay in the full immutable research record because the current wire contract has no appropriate comparison/formula/period fields. Include `READER_EXPORT_LIMITATIONS` in feed warnings so the remaining limits are explicit.

The v1 brief also has no fields for source-version IDs, citation quotation locators, provider/model/cost metadata, review receipts, permission records, typed fact identity or calculation provenance. These remain in the authoritative stored research payload. Reader v1 is a presentation projection and is not an archival round trip. The optional `analysis` addition is documented in the shared schema, Python validator and native decoder. The other missing capabilities still require a coordinated richer contract.

Quoted company assertions should be presented as attributed statements in acquired source excerpts, not independently verified investment truth. A substantive review checks entailment/context; it does not establish that management's statement is economically true or that the analysis predicts returns. Source excerpts remain incomplete coverage even after approval.

## Offline checks

After the research pipeline has been integrated:

```sh
python3 -m unittest discover -s tests -p 'test_reader_export.py' -v
```

Before the independent pipeline branch is merged, a temporary namespace-package overlay can resolve its module without copying any code or changing the shared checkout:

```sh
PYTHONPATH=/Users/dylanszeto/Projects/investment-research-export:/Users/dylanszeto/Projects/investment-research-pipeline python3 -m unittest discover -s /Users/dylanszeto/Projects/investment-research-export/tests -p 'test_reader_export.py' -v
```

Tests use explicitly fictional inputs and a test callback. To exercise the live export boundary, some fixtures deliberately use a non-test provider identity and live-shaped official SEC URLs without making requests. They do not claim actual acquisition, real model use, authenticated human review or public publication. The actual reader v1 semantic validator is run against accepted export output. No source or model network calls occur.
