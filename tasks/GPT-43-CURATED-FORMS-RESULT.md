# Bounded primary 424B4 and indexed 6-K paths

Implemented in isolated branch `gpt/curated-form-support-20` from Root `081c3f8`.
No actual source/model request, credential/operator-cache read, source policy
activation or public publication occurred. All new financial text, index bytes,
provider metadata and issuer filing IDs in tests are explicitly authored fixtures.

## Supported configuration

The pure planner's exact scope/form map is now:

| Scope | Explicit permitted forms |
|---|---|
| `primary` | `10-Q`, `10-K`, `424B4` |
| `index_bound_ex99_1` | `8-K`, `6-K` |

This is format capability, not real issuer coverage. The optional runtime still
ships no automatic issuer rules. Primary6-K, indexed424B4, S-1, 20-F, amendments and
other exhibits remain unsupported by automatic planning. Each rule still needs
the complete bounded headings, periods, units and required witnesses; missing or
ambiguous financial context returns no ready plan and never reaches a model.

`FilingIdentity` additionally accepts exact `424B4` so the primary prospectus can
carry the existing typed filing/snapshot receipt. Its primary-only scope is
explicitly enforced by both `IndexedDocument` and `bind_exhibit`; a 424B4 cannot
become an exhibit parent. Existing accepted identity/binder behavior for other
forms is unchanged. The existing authored quarterly-rule regression that rejects
an indexed424B4 snapshot remains correct and passes without weakening it.

For 6-K, the source adapter acquires the exact parent index and identifies a unique
EX-99.1 HTML report. The unchanged full index binder verifies the actual complete
index bytes, issuer CIK, accession, primary filename/form, links, document rows,
sequences and selected report. The report body is acquired once, normalized for
planning and replayed through existing generator validation without another
network fetch. A primary cover is never substituted. Curated6-K adapter calls
refuse explicit exhibit overrides before I/O, including an override attempting to
pick one of multiple EX-99.1 rows. Existing explicit8-K adapter selection and the
generic manual6-K binder retain their prior behavior.

The exact descriptor's canonical company/accession/primaryURL/form checks remain.
An accession may originate from a filing agent whose prefix differs from issuer
CIK; the index must still bind the actual selected issuer. Original index/body
retrieval clocks and raw/normalized hashes are retained. The coordinator's existing
authorization guard executes before each real index/body acquisition. A period
ending during index retrieval blocks the body and model without a reservation.

No metadata/document/normalized-text/window/context/output/rate/budget bounds,
generation schema/policy, jobs, native/question code, public route or default
configuration changed. `docs/CURATED-AUTO-RUNTIME.md` documents these exact opt-in
format paths and their coverage limitations.

## Acceptance evidence

Nine new authored tests cover:

- ANT-labeled primary424B4 single-body acquisition→existing generation→temporary
  canonical ledger/SQLite reopen→private, unreviewed owner projection.
- TSM-labeled6-K exact index+EX-99.1 body→captured replay/core generation, preserving
  full index SHA, original two acquisition clocks, parent and source URLs and a
  filing-agent accession prefix distinct from issuer CIK. No cover/second body fetch.
- Multiple/missing/wrong-type exhibits, malformed rows, mismatched primary form or
  filename, foreign source links, issuer or accession conflicts: index-only refusal.
- A selected report containing only cover text lacks the financial witnesses and
  creates no partial ready plan or model call.
- Primary6-K/indexed424B4/unapproved form rules refuse; explicit6-K exhibit overrides
  refuse before even the index request; direct424B4 exhibit descriptors/bind refuse.
- Closed runtime parsing accepts the explicitly configured new form/scope pairs.
- Claimed auto6-K job crossing its active period after the index makes no report
  body request, model call or ledger reservation.

Checks:

- `python3 -W error::ResourceWarning -m unittest tests.test_curated_forms tests.test_curated_results_rule tests.test_source_documents tests.test_source_planner tests.test_planned_source_acquisition tests.test_auto_runtime -q`:
  **79 passed**.
- `python3 -W error::ResourceWarning -m unittest discover -s tests -q`:
  **688 passed**. Additional malformed primary/link subcases then passed in the
  focused9-test form suite.
- `python3 scripts/check_contracts.py`: **7** public reader v1 fixtures passed.

These checks prove bounded plumbing and refusal behavior, not actual ANT/TSM
statement interpretation or universal 424B4/6-K layouts. Root owns real source QA,
curated policy configuration, source-use basis and any authorized inference.
