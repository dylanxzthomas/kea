# Preferred compact quarterly prepared-source proposal

Supersedes the larger OI&E-table option in `e163ada`. Source-curation/report only;
no production code, auto rule, operator config, source grant, source/model request,
database or credential access changed. Read exactly the authorized public
`goog-snapshot.json`; no full source body is committed.

Exact bodyless proposal: `tasks/GPT-54-GOOG-QUARTER-CONTEXT-SELECTION.json`.

| Role | Range, zero-based Unicode code points, end exclusive | Length |
|---|---|---:|
| current: complete income statement, unchanged | `[12211,13383)` | 1172 |
| current_context: complete quarterly OI&E management paragraph | `[162412,162745)` | 333 |
| supporting_context: Cloud heading and complete quarterly paragraph | `[160410,160798)` | 388 |

Total **1893**, disjoint and within existing6000 selected-text/2000-per-context
bounds. Both paragraph selections include their original final newline. Literal
discovery uniquely finds `OI&E, net decreased` and the Cloud heading/paragraph
prefix. Each ends at its full paragraph boundary, immediately before a separate
nine-month paragraph. Nothing is joined from noncontiguous ranges or clipped
within a sentence. The complete main statement retains its period/unit headers,
operating/other/net-income rows and all comparative columns.

OI&E context retains the complete three-month2025→2026 period,21.0billion decline,
**primarily**, both **largely** qualifications, marketable unrealized losses largely
from SpaceX, and decreased nonmarketable unrealized gains largely from a private
company. The main statement supplies the full “Other income (expense), net” label;
its quarterly change is−20,980million, consistent with the rounded21.0billion.
The abbreviation is not expanded by manufacturing a new quote. An interpretation
connecting that paragraph to net/operating income should cite **both** contexts.

Cloud retains the complete quarter dates,7.5billion operating-income increase,
**primarily** revenue-driven explanation and **partially offset** inventory/related
TPU-system-sale costs plus technical-infrastructure usage costs. It establishes
management's selected quarterly driver statement, not Cloud sales mix, exact profit
contribution percentage, normalized metrics, cash flow or a forecast. Separate
nine-month Cloud and OI&E narratives are deliberately not selected; no contradictory
duration is blended into the quarterly explanation.

Original receipt: filing `sec:0001652044:0001652044-26-000084`, source
`goog-20260930.htm`, raw SHA-256
`36bfff2dc8b5836e928254246b4a8c4665fe6583f54b0d759977bb9c92de1a20`,
normalized SHA-256
`4f02158f78f98e204cc911233c15eaebb5d90e776dc139248745993719f08921`,
parser `sec-visible-html/1.0.0`, full normalized length226277. Normalized hash was
recomputed; raw hash/clocks remain trusted artifact receipts, not a new acquisition.
Root must preserve ordinary fresh acquisition/hash/clock validation.

## Resolved-output size

Projected exact selected texts through pure extraction/evidence/catalog functions
with all permissions false and authored prose solely to count sizes. No generated
draft was stored, accepted as model output, published or approved. Counting uses
the indexed→v2-equivalent JSON before deterministic displayed fact/summary expansion,
not the larger owner DTO. Each of three extractive facts cites its whole source;
one interpretation may cite the necessary complete contexts.

The JSON records exact case-specific counts. The representative all-three-context
qualified explanation is about6.3K resolved characters, comfortably below8K; a
500-character explanation with maximum title/question lengths remains below7K.
The extreme allowed2000-character explanation plus maximum title/question can
still exceed8K. The cap is unchanged and must reject such output. Actual wording,
escaping and citation choices affect size; this is practical headroom, not a
guarantee or permission to repair/truncate a response.

Recommendation: this is a reasonable **one bounded** exact prepared-plan generation
candidate followed by a focused Cloud-driver question if a valid version exists.
It is substantially safer than repeating the full OI&E table and both duration
paragraphs. Root owns the actual server-only config, preserved model/rights/budget,
full input/receipt/unknown preflight, acquisition, execution and quality review.
All five existing auto policies remain untouched. No retry loop, new model cap,
heuristic planner coverage or artificial first-value success is introduced.
