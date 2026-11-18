# SEC extraction-to-evidence adapter

`backend/evidence_adapter.py` is a pure, small seam between `documents.ExtractedDocument` and the research core's frozen `SourceEvidence`. It performs no network, model call, clock lookup, environment lookup, file write or endpoint integration. It does not modify the v1 reader API or import the old analyst.

## Interface and ownership

```python
from backend.evidence_adapter import VerifiedSourceMetadata, adapt_document

# descriptor and extracted_document are already acquired and verified by the
# caller. reviewed_permissions is an explicit research.SourcePermissions object.
metadata = VerifiedSourceMetadata(
    source_id=descriptor["id"],
    title=descriptor["title"],
    company_symbol=descriptor["symbol"],
    expected_source_url=descriptor["filing_url"],
    published_at=descriptor["published_at"],
    is_demo=descriptor["is_demo"],
)
bound = adapt_document(
    extracted_document,
    metadata=metadata,
    permissions=reviewed_permissions,
)
# Keep bound.limitations and bound.document_scope with the research packet.
# bound.evidence supplies the immutable excerpt and research-core provenance.
```

The caller supplies identity and an explicit permissions decision. The adapter checks consistency, not authenticity: constructing `VerifiedSourceMetadata` does not prove a descriptor was actually acquired, and a supplied raw hash cannot independently authenticate the extraction without the original bytes. Integration must use validated source discovery and the real extractor, not user-provided claims of provenance.

The module depends on `backend/research.py`'s unchanged `SourceEvidence`, `SourcePermissions` and `ResearchValidationError` contracts. It adds no fields to those shared records. `EvidenceAdapterError` is a `ResearchValidationError` for fail-closed integration handling.

## Required consistency checks

- Company symbol must be one of the current eight curated companies. No fuzzy symbol/name inference or arbitrary issuer is introduced here.
- `source_id` is the current canonical filing ID, `sec:<10-digit issuer CIK>:<hyphenated accession>`, not a local reader alias such as E1. Its issuer must match the curated company; the archive accession must match the same filing ID.
- Expected and extracted URLs must both pass the document module's literal SEC archive allowlist and match exactly. The URL's CIK must match the issuer. A filing agent's accession prefix is allowed to differ from the issuer CIK; those are not automatically the same identity.
- Title must be explicitly supplied, nonempty and bounded. The adapter does not generate a source title, author or report label.
- Extracted publication time must match the verified descriptor exactly. No timezone-string normalization or replacement with retrieval time is performed. The research core rejects malformed timestamps and publication after retrieval.
- Metadata must explicitly carry boolean `is_demo=False`. True, omitted/None, strings and integer lookalikes fail. The extracted coverage must already be `source_excerpt`; metadata-only or illustrative records are not upgraded.
- Text, parser version, lowercase raw SHA-256, boolean truncation and immutable bounded limitation strings are required. The text is copied unchanged, not summarized or silently shortened.

These are consistency and shape checks. They do not establish that an excerpt contains all relevant qualifiers, that its financial claims are true or that a company/earnings conclusion is supported.

## Immutable binding

`AdaptedEvidence` is frozen and retains:

- `evidence`: the frozen `SourceEvidence` with exact text, original URL/title, publication/retrieval times and the caller's permissions object.
- `company_symbol`, `company_cik` and `filing_id`: checked issuer/source identity.
- `raw_sha256`, `parser_version` and `truncated`: the extractor's exact receipt fields.
- `limitations`: an immutable tuple of extraction limits plus an unconditional primary-filing-only limitation.
- `document_scope=primary_filing_excerpt` and adapter version.

The `source_version` is a deterministic SHA-256 fingerprint over the complete extraction snapshot: adapter version, company/filing identity, source URL/title, publication and original retrieval times, raw hash, parser version, exact extracted text, truncation, scope and limitations. The immutable evidence ID derives from that fingerprint. Different raw bytes can create a new version even when normalized text is identical. A new retrieval receipt creates a distinct snapshot; this adapter does not deduplicate acquisitions or overwrite their original retrieval time.

Permissions do not change the content/receipt version. They remain attached exactly as supplied, and the research packet's full fingerprint/policy must retain them. A new permission decision is not new source content or permission to overwrite an old acquisition receipt.

## Permissions and scope are not inferred

There is no default permissions argument, no inferred public-data license and no automatic grant from `sec.gov` or successful extraction. `SourcePermissions` contains explicit model/excerpt/derivative flags, a basis and optional expiry. Denied or expired policies remain denied; creating an internal evidence record does not authorize its model processing, display, distribution or storage. The research core must call its permissions check at the intended operation time. Acquisition/storage rights and any policy review remain upstream/integration responsibilities; the current permissions type does not itself model every possible legal use.

The adapter does not invent a publication decision or consume a provider. It preserves prompt-like source content as inert data; downstream model instructions, validation and substantive review remain separate defenses.

An 8-K cover page is still a primary-filing excerpt, even when it mentions an earnings exhibit. No exhibit, earnings release, transcript, comparison baseline, full company analysis or financial metric is inferred. Always carry the wrapper's scope/limitations into the research packet's unknowns and downstream coverage. Dropping the wrapper and showing only a generic citation must not be used to claim complete earnings coverage.

## Validation and remaining integration

Run from the integrated repository root:

```sh
python3 -m unittest discover -s tests -p 'test_evidence_adapter.py' -v
python3 -m unittest discover -s tests -p 'test_*.py' -v
```

Fourteen focused offline tests cover exact provenance/immutability, deterministic version changes, cover-page scope, mandatory/denied/expired permissions, conflicting metadata URL/company/accession, filing-agent identity, malformed timestamps, demo boundaries, invalid extractor receipts and inert untrusted source text.

After fast-forwarding to the merged research core, all **107 backend tests passed without a namespace overlay**, including the fourteen adapter tests. No other lane's source file was copied or modified. This validates the agreed seam, not a deployed source-to-publication workflow. No actual SEC, provider/model, licensed-content, permissions-review or live acquisition validation is claimed by these tests.
