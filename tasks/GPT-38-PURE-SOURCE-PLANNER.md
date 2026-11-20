# Pure literal source planner prototype

November20,2026. Source-only implementation from Root b51ed6b. No existing DocumentClient, generation, API, wire contract, native or budget edits. No acquisition, model/provider execution, operator files or actual source snapshots accessed. No actual issuer rules/coverage are shipped.

## Interface

`NormalizedSourceSnapshot(filing: FilingIdentity, source_url, retrieved_at, raw_sha256, normalized_sha256, parser_version, text, indexed_document: IndexedDocument|None=None)` accepts an explicitly supplied full normalized snapshot. It recomputes the complete normalized UTF8 SHA-256; verifies supported parser, exact primary/index-bound URL/filing identity and ordered publication/index/retrieval clocks; and bounds text to3,000,000 code points. Raw bytes are intentionally absent: the caller must supply the raw hash from its real bounded acquisition. This module does not independently certify that raw-body receipt.

`PassageRule(role,start_heading,end_heading,period_literals,unit_literals,required_literals,forbidden_literals=...,minimum_characters=200,maximum_characters=2000)` contains server-owned exact literals. Each period/unit/content witness group is mandatory and bounded. Headings and literals are2–200 code points; each witness group has at most4 unique literals. Default excluded content includes explicit Table of Contents markers; rules can carry additional curated exclusions. No lowercasing, Unicode normalization, regex selection, or automatic inferred heading is performed.

`SelectionRule(rule_id,document_scope,forms,passages)` permits1–3 ordered current/current_context/supporting_context roles. Initial scopes are10-Q/10-K primary and8-K exact index-bound EX-99.1. Unsupported/amended/foreign layouts do not silently become coverage. An8-K cover is not treated as its earnings exhibit; a supplied acquired index binding is required for that scope.

`plan_passages(snapshot,rule) -> SelectionOutcome` returns:

- ready: immutable exact ranges/text, witness locations and source/index receipt, plus stable source-selection identity;
- needs_source_selection: static reason and source receipt, with NO selected passages or partial primary fallback.

The result is internal source-only data, not an app/API research result. `PlannedPassage.window` constructs the existing typed DocumentWindow. Source receipts preserve full raw/norm hashes, normalized length, parser, original publication/retrieval clocks and exact parent-index binding. No raw/full normalized body is copied into the output; only chosen windows are retained there.

## Selection guards

Existing locate_passages performs exact bounded literal matching. A sixth match establishes has_more and blocks ambiguity; no total match count or first/last-location guess is claimed. Selected headings must occupy complete lines. A section cannot jump over another explicit start/closing heading to absorb later real context merely because a short TOC entry lacks it. Every selected interval is complete,200–2000 code points, contains its declared period/unit/content literals, and excludes declared forbidden context. Multiple qualifying intervals block. All roles must succeed; pairwise overlap blocks; adjacent intervals are allowed. Chosen role order stays deterministic even though overlap checking sorts temporary ranges. Total chosen text never exceeds6,000 code points.

A typical TOC candidate lacks the required context; explicit exclusions and ambiguity refusal add guards. These are structural/literal checks, not a semantic proof against every possible TOC, table or source layout. The warnings explicitly retain that literal period/unit markers do not establish financial-column alignment, accounting/currency meaning or comparable fiscal periods. NO normalized financial facts, YoY calculation, human review, model permission, excerpt-display grant or publication is created.

The deterministic selection ID includes complete source content hashes/identity, parser, rule content, ranges/text and witnesses. It excludes document/index acquisition clocks, while the returned receipts retain both original clocks. Rechecking identical bytes does not create a new work identity solely due to retrieval time. Actual raw/norm/rule/range/index changes do alter identity.

## Integration boundary

Root must provide permitted actual public-source snapshots and curate/QA rule data before claiming any real issuer coverage. There is no automatic job or model enablement. The later acquisition adapter should acquire/normalize once for all anchors using existing DocumentClient bounds and an explicit permitted basis. This prototype does not add that adapter or refactor DocumentClient; it takes supplied snapshots only. Promotion to PreparedResearchPlan still needs explicit server-side model/storage permission/configuration and the generation service's independent reacquisition/hash checks. An unsupported/ambiguous layout remains a useful, honest needs_source_selection result.

## Verification

17 focused tests passed (0.136s), including exact Unicode/late-heading offsets, all witness spans, frozen receipts, TOC-to-real-section boundaries, duplicate ambiguity/one-extra-match, no match/case/NFC differences/no prefix fallback, witnesses outside selected ranges, explicit TOC exclusions/line boundaries, complete range bounds, exactly6,000 selected characters, overlap/adjacency and all-or-nothing roles, stable IDs versus changed hashes/rules/clocks, exact EX99.1 index identity/acquisition clocks, malformed snapshots/bools/rules, and a fresh-process import with environment access forbidden.

Full offline suite:602 tests passed in5.193s with ResourceWarnings-as-errors. Reader v1:7 fixtures passed. compileall and git diff --check passed. These are authored source fixtures; no real SEC/provider/credential or app-container call occurred.
