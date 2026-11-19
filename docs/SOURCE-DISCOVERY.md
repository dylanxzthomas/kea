# Source-only literal passage discovery

`python3 -m backend.source_discovery` finds a literal heading or phrase in one bounded, normalized SEC HTML snapshot. It replaces hand-written whole-filing/offset scripts for initial passage location. It does not decide which financial period, unit, accounting basis or disclosure is appropriate for research.

The tool requires a supported symbol, its exact canonical filing ID, an explicit local source-inspection basis, and a literal query. It resolves that filing from one issuer's bounded recent-submissions metadata, then acquires and normalizes the selected document once. Without `--source-document`, this is the metadata's primary HTML document. An optional exact EX-99.1 selection uses the existing same-filing SEC index binder and acquires that exhibit once after its index; a missing, duplicate or mismatched exhibit fails without fetching/substituting the cover.

## Validate without acquisition

This complete command uses a **fictional filing ID** solely to demonstrate a valid dry-run. It does not claim that such a filing exists or that its text was acquired:

```sh
python3 -m backend.source_discovery \
  --symbol NVDA \
  --filing-id 'sec:0001045810:0001045810-26-999991' \
  --source-basis 'Authored fictional dry-run; no third-party license is claimed' \
  --query 'Results of Operations' \
  --maximum-matches 5 \
  --snippet-characters 1200
```

The default reads no environment values, constructs no clients, performs no requests/cache/file writes, and prints no source text or pretend acquisition receipt. It validates shape and bounds only. Replace the fictional filing ID and basis with independently checked real values before acquiring data. [Recent filing selection](RECENT-FILING-SELECTION.md) describes the existing exact recent-metadata resolver; a filing outside its bounded recent array is unavailable to this tool.

After verifying the actual source-use basis and setting the real descriptive `SEC_USER_AGENT` contact through the existing operator setup, add `--fetch` to explicitly acquire source data. Only `SEC_USER_AGENT` is read; no provider key, operator credential file, model configuration, budget or research database is accessed. The unchanged SEC metadata client may read/write its existing bounded recent-submissions cache on this explicit path. No full filing or normalized body is persisted by discovery.

For a known index-listed exhibit, additionally pass a **closed JSON selection** with the exact filename, integer sequence and type. This illustrative selection is fictional, not a known source:

```sh
--source-document '{"filename":"fictional-release.htm","sequence":2,"document_type":"EX-99.1"}'
```

No URL argument, automatic exhibit choice or external document traversal is supported. The index receipt binds the selected filename, sequence and EX-99.1 type to the same issuer/accession and records the index URL, original hash and retrieval clock.

## Output and bounds

Explicit acquisition prints JSON with schema `source-discovery-v1` and status `source_only_discovery`. It contains company/filing identity; the literal query; source URL, publication/retrieval times, full acquired-byte SHA-256, full normalized-text SHA-256, normalized code-point count and parser version; optional parent/index binding; bounded matches; and explicit false model/excerpt/derivative permission flags. The stated inspection basis grants no additional rights.

Each match has `start_character` and `end_character` for the literal occurrence, and `snippet_start_character`, `snippet_end_character`, `text` for surrounding context. All ranges are zero-based Unicode code points with an exclusive end, applied to the exact normalized snapshot identified by those hashes. The query is case-sensitive literal text, 2–200 code points, including exact table TAB/newline separators if supplied. It is not stripped, casefolded, Unicode-composed or interpreted as regex. For example, `ß` does not match `SS`, and NFC/NFD spellings remain distinct. Source indentation is normalized by the existing HTML parser, so use normalized-visible phrases rather than original markup bytes.

At most five matches are returned, with at most 1,200 source-text code points per snippet and 6,000 in total (defaults: five and 1,200). `--maximum-matches` accepts 1–5 and `--snippet-characters` accepts 200–1,200. A snippet begins up to 200 characters before the match, reduced if necessary to include the entire query in the requested size; its end is clipped to the actual document. Short documents/tails produce shorter snippets. Occurrences and snippets may overlap; repeated surrounding text still counts toward the 6,000-character limit. Discovery stops after at most one additional match to set `has_more`; it does not calculate a total match count or imply completeness. No match produces `"matches": [], "has_more": false`, never an unrelated prefix.

Source strings are untrusted data, JSON-escaped including terminal controls. Do not execute statements copied from excerpts. JSON escaping does not change offsets in the decoded source strings. Static errors disclose no raw source body, operator contact, request headers or transport exception. Failed acquisition prints no substitute or claimed receipt.

Acquisition retains the existing limits: 16,000,000 raw bytes, 3,000,000 normalized code points, HTML depth 256, five-second socket timeout, 30-second streaming budget, exact SEC archive URLs, no redirects/compression, supported strict encodings and shared SEC throttling. An optional index retains its 512,000-byte/256-row bounds. The normalization/locator work is bounded by those input sizes; the streaming deadline is not a promise of a separate whole-process CPU deadline. Normalized full text exists transiently inside the one call; only snippets and receipts are returned.

## Selecting a research window

Use discovery to choose a candidate passage, then inspect it through [source preview](SOURCE-PREVIEW.md), keeping the same symbol/filing and exhibit selection. Choose explicit `--start-character`/`--maximum-characters` from the match or snippet range; the existing preview allows 200–6,000 characters. Discovery does not expand preview/generation limits or automatically generate a financial context.

A later preview or generation performs a new source acquisition. Compare the full raw and normalized hashes, parser version, selected document/index and range before relying on discovered offsets. Changed snapshots require a new inspection; discovery does not reserve source versions. Check fiscal column headings, currency/scale, reporting duration, qualifiers and relevant surrounding disclosures separately. A primary 8-K may only be a cover page. The parser preserves normalized visible rows/cell separators but does not use browser/external CSS or establish complete financial coverage.

No AI generation, paid provider call, ledger mutation, source-body storage, human-review claim, public display grant or publication occurs. Existing selection/window APIs, model input/output caps and research policies are unchanged.
