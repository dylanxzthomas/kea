# Independent source-discovery review

Reviewed frozen commit `c61d5ad7e1e58d3ba34dbcd158a62d4149c84ea5` read-only in the core checkout on 2026-11-19. No material correctness defect found in the requested scope. No live source, model, credential, budget, review, publication, simulator or native-UI action occurred; all transports used below were offline fixtures.

## Evidence and boundaries

- **Acquisition bounds:** `DocumentClient.discover` validates its literal query before transport and reuses `_acquire` and `_normalize_snapshot`: 16,000,000 raw bytes, 3,000,000 normalized code points, existing depth/encoding/redirect/compression rules and streaming/socket limits. It acquires and normalizes the selected HTML body once. Existing fetch/window APIs are unchanged.
- **Exact metadata parent:** `discover` resolves only the requested supported symbol's exact issuer-bound filing ID, requires one matching live metadata-only filing, and checks the canonical primary archive prefix against both CIK and accession. Recent selection already refuses absent, duplicate, malformed or unsupported exact rows within its bounded recent-submissions array. No latest-three fallback, arbitrary document URL or whole-history claim is introduced.
- **Exhibit provenance:** optional EX-99.1 selection requires the metadata's exact form witness, typed parent and selection, then the existing SEC index binder. Returned index identity must equal both requested objects. The document clock cannot precede the index clock. Missing/duplicate/wrong-parent exhibits fail without acquiring or substituting the cover; output retains index hash, URL and clock rather than its HTML body.
- **Literal offsets:** search neither strips nor folds/composes the query and does not interpret regex. Match and snippet offsets use Python Unicode code points in the exact normalized snapshot. Overlapping occurrences advance by one code point; at most one extra match establishes `has_more`. Snippets include the full query, contain at most 1,200 code points each, and total at most 6,000 across five matches. Wrapper validation rejects malformed types, offsets, lengths, literal witnesses, hashes, clocks and bounds.
- **No-match semantics:** returns empty matches and false `has_more` with the actual snapshot receipt; never substitutes a prefix, unrelated content or sample. A discovery result is not financial research or an evidence/review receipt.
- **Dry run and side effects:** default CLI validates the plan before reading environment or constructing clients. Explicit fetch reads only `SEC_USER_AGENT`, shares SEC throttling and may use the existing metadata cache. Discovery returns snippets/receipts; it does not persist raw or normalized document bodies, call generation, reserve money, or write research/review/publication records. All permission flags remain false; source-use basis alone confers no rights. JSON escaping preserves decoded text/offsets while avoiding raw terminal controls in output; failure messages omit transport/body/contact details.

## Independent checks

- `python3 -m unittest tests.test_source_discovery -v`: **17 passed** on the frozen implementation.
- `python3 -m unittest tests.test_documents tests.test_source_documents tests.test_source_preview tests.test_source_selection -q`: **78 passed**.
- Separate deterministic local probe: **750** generated Unicode/boundary cases, including emoji, combining marks, TAB/newline and overlapping literals. Compared returned occurrence order against exhaustive `str.find`; verified `has_more`, query containment, exact snippet slices, requested snippet size and total 6,000-character bound. All passed. No network or persisted source body.

## Practical limits retained

Exact literal spelling and normalized whitespace can yield no match; this is explicit behavior. The first five matches may be table-of-contents entries or repeated contexts; discovery does not rank financial usefulness or establish complete coverage. Snippets can omit necessary period/unit/basis headers. These require source preview and substantive inspection, not automatic normalization or approval.

A later preview/generation is a new acquisition: the documented raw hash, normalized hash, parser, document/index and range comparison remains necessary before reusing discovered offsets. The 30-second streaming limit is not a whole-process CPU deadline; bounded normalization/search inputs are the actual CPU-work constraint. No broader architecture or cap expansion is needed for this reviewed slice.
