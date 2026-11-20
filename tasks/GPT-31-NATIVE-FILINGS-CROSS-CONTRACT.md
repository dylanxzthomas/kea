# Native filing-check cross-contract review

Read-only review of the native foundation in the evaluation08 worktree against the actual metadata-only root receipts filings-live-02.json/03.json. No native production edits, owner/API token access, app container access, network request or paid call.

## Outcome

No material native/backend contract incompatibility found in the reviewed snapshot. The actual complete ANT issuer receipt validates and its cached clocks survive a compiled Store replay. This does not claim a full five-company actual HTTP/native transport test; root owns the separately configured endpoint and final integration.

| Surface | Evidence and finding |
| --- | --- |
| Schema/closed fields/permissions | Native expects the exact sec-disclosure-check-v1 internal shape, baseline schema and scope. Required nullable keys match backend output; model/excerpt/derivative flags remain false and basis/warnings bounded. |
| Receipt status versus transport | Native GET deliberately sends no prior baseline, so success must be unseen with items matching all current IDs. Actual CLI02/03 were run with baselines: four/all issuers are quiet with empty items. Rejecting those raw CLI receipts as native GET data is expected, not a decode bug. |
| Actual ANT descriptors | Extracted only the existing ANT02 result and matching next-baseline entry; all13 real descriptors pass compiled native validation. Forms424B4,8-A12B,FWP,S-1,S-1/A, agent accession prefix distinct from issuer CIK, `.000Z` publication times, false hasMore and original network clocks are accepted. No source value/date/URL was invented. |
| Cache clocks | ANT03 has exactly the same13 current IDs and original retrieval as ANT02. A clearly labeled GET-equivalent combines its actual cache/attempt clocks with those exact acquired descriptors and unseen status. Compiled validation accepts source_checked_at null / cached_retrieved_at original and does not advance source contact. This is a mechanical equivalent, not an actual new HTTP response. |
| In-memory baseline/session | Compiled Store replay of the cached equivalent then actual network subset yields firstSnapshot then noNewWithinCheckedWindow, retaining the correct source-clock fields and hiding snapshots for another session. Root clarified successful cached/unknown snapshots may advance last-observed-ID memory; this is intentional and separate from source contact. |
| Forms/aliases/truncation/failures | Exact native allowed form set equals backend FORMS. Static trace matches selected-symbol CIK grouping/order,100-ID bound/hasMore implication and both failure codes metadata_unavailable_or_invalid/check_deadline_exceeded. No-baseline GET omits failed issuers from nextBaseline, matching native validation. Actual AAPL/TSM CLI rows have100 IDs/hasMore true; their complete GET descriptors were not yet available for this replay. |
| Filename rules | Native matches research_api.filing_url's metadata filename alphabet and whole-dot exclusions, including leading dots/doubledots inside a filename. I initially compared the stricter body-acquisition DocumentClient rule; that was the wrong seam. No metadata filename change is recommended. |
| Client/Store bridge | Filing GET carries symbols only and reuses the owner header-only,20-second resource transport. Bridge checks cancellation/session before and after awaiting and does not mutate foreground detail/list/save state. The server's12-second checker fits that transport margin; actual end-to-end request timing remains root's test. |

## Reproduction and snapshot

Temporary copied inputs/runner/data: `/tmp/owner-filings31-review`; compiled Swift5/Foundation replay prints PASS for actual ANT/form/fractional-date validation, cached GET-equivalent, cached→network baseline and session isolation. Those safe data copies are not committed. Local Python comparison verifies form enum and metadata filename parity.

- OwnerFilingChecks.swift SHA256: `011bfdfc1f8ecb320ca8829b2f38accda50457c54a0a6cd03dca58ac864f2363`
- ResearchModels.swift: `2241c1ed6c4ec93016fb1fa9408b26df7ecb96c9fa47453966a4cc7283c5a28c`
- ResearchAPI.swift: `2965a3f102ec2855de59af34600654485e70eef9e379c48685ca7bc0f65d8518`

Current native production code remained untouched. Root's forthcoming no-baseline actual GET can validate the remaining complete issuer descriptors, all five results and actual authenticated Swift transport; no unseen descriptors should be fabricated from IDs to manufacture that pass.

## Follow-up: complete actual five-company GET replay

Root subsequently supplied the actual authenticated no-baseline endpoint receipt `filings-owner-get-01.json`. Its114,225 bytes have SHA256 `54b3f68d00bc792458571cbe94934cb7e9a44b1a5562b08442f3c2004066512a`. A small Foundation-only executable decoded that exact unchanged file through ResearchJSON and OwnerFilingCheckValidator. All375 real descriptors pass: NVDA88, ANT13, AAPL100, TSM100, GOOG74; hasMore is true only for the two100-row windows. All five unseen/network receipts preserve source_checked_at==metadata_retrieved_at, null cached clocks and false model/display permissions. Source/form/publication/URL/issuer/baseline consistency checks pass without synthesizing missing descriptors.

The three copied Swift source files match root's then-current integrated files byte-for-byte. This supersedes the earlier “remaining complete descriptors unavailable” limitation. It remains an offline decoder/validator replay of an actual root-acquired HTTP response, not an additional authenticated Swift transport request, app build, UI observation or source contact. Executable/runner remain under `/tmp/owner-filings31-review/full`; no active native file, key, network, app container or paid API was used.
