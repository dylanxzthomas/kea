# GOOG quarterly other-income driver: source QA

**Finding:** management supplies a material explanation for the quarterly other-income swing that GOOG03 left as an open question. Its MD&A attributes the deterioration mainly to unrealized marketable-equity losses, largely SpaceX, and reduced unrealized nonmarketable-equity gains, largely an unnamed private company. This supports an attributed explanation of the below-operating-income contrast; it does not establish a sole cause, cash loss, permanent earnings change or investment recommendation.

Source: [Alphabet September 2026 10-Q](https://www.sec.gov/Archives/edgar/data/1652044/000165204426000084/goog-20260930.htm), exact filing `sec:0001652044:0001652044-26-000084`; MD&A, Other Income (Expense), Net. One user-authorized bounded DocumentClient acquisition, existing HTML normalizer and literal locator; no model/key/config/bootstrap/database/review/publication action. Basis: explicit private inspection of this exact public SEC filing; model/excerpt/derivative flags remain false. No supplied operator contact is committed.

## Exact window for the next bounded packet

| Role | Zero-based Unicode code-point range | Characters | Recommendation |
| --- | --- | ---: | --- |
| Main income table | `[12210,13406)` |1196| Keep unchanged; exact match to GOOG03's selected source text. |
| **Compact quarterly driver** | **`[162412,162744)`** | **332** | Complete management paragraph, both three-month periods/years, rounded OI&E decline, both investment categories and all primarily/largely qualifiers. Ends before the nine-month paragraph. |
| With section heading/table | `[161707,162744)` |1037| Smallest contiguous heading-through-quarter paragraph; includes the quarter/YTD table labels and values but no nine-month causal paragraph. Optional if input capacity permits. |
| Operator QA context | `[161707,163190)` |1483| Heading/table, quarter and separate nine-month explanation, Notes 3/7 reference. Useful for QA; not necessary to expand the model packet. |

**Integration correction:** keep the accounting evidence. Both existing normalized operating-income facts cite the GAAP sentence through `current_context`; replacing that window would invalidate their citations. The actual GOOG04 packet therefore keeps the main table, selects the complete cited GAAP sentence at `[23405,23696)` (291 characters) as `current_context`, and adds the quarterly driver at `[162412,162744)` (332 characters) as the optional `supporting_context`. Total chosen text is1,819 characters. Every financial fact/calculation and accounting citation is retained. The three passages share one acquired snapshot and are not independent corroboration.

The earlier replacement-only recommendation was incomplete and was not executed. The added supporting-window path retains explicit receipts/IDs/permissions and losslessly groups identical shared restrictions only for the new three-window case. Old one-/two-window packets and hashes remain unchanged. The actual GOOG04 call fit the existing input bound and saved a private unpublished version; substantive QA remains separate from passing generation checks.

The compact paragraph's OI&E acronym is expanded by the unchanged main table's corresponding line. It names the three months ending September 30 in 2025 and 2026 directly, so a separate year label need not be guessed. Do not carry the adjacent nine-month gain explanation into a quarterly claim. The broader section separately describes SpaceX before its IPO for the nine-month period; the compact quarterly paragraph does not make IPO timing its causal claim.

Management's exact driver phrases (25 words total):

- “net unrealized losses in our marketable equity securities largely from SpaceX”
- “decreased net unrealized gains on our nonmarketable equity securities largely from a private company”

Source tag for both: `10-Q | MD&A Other Income (Expense), Net | normalized [162412,162744), snapshot below`. The paragraph frames these as the primary explanation for the quarterly OI&E decline, not a complete attribution of every net-income movement. The private company is not named in this passage. Do not label either category a realized operating/cash loss or assert a SpaceX-specific dollar loss from this compact excerpt.

## Snapshot and retained financial proof

| Acquisition field | Receipt |
| --- | --- |
| Published |`2026-10-29T00:29:06.000Z`|
| Retrieved |`2026-11-20T01:19:19Z`|
| Accepted acquired bytes | 2,530,723 |
| Raw SHA256 |`36bfff2dc8b5836e928254246b4a8c4665fe6583f54b0d759977bb9c92de1a20`|
| Normalized SHA256 |`4f02158f78f98e204cc911233c15eaebb5d90e776dc139248745993719f08921`|
| Normalized length / parser | 226,277 code points / `sec-visible-html/1.0.0`|

Raw bytes match GOOG03's actual packet receipt. They differ from the earlier `bf3aa8db0b622f998e0354c2877204ec88e6545c529e5a9ebc8ea6dbc5568b86` receipt supplied for comparison. Full normalized visible text/hash/length match that earlier snapshot; this does not by itself prove hidden markup is unchanged. Inline fact metadata was therefore inspected independently in the newly acquired bytes.

Operating-income values 31,228 / 40,576 and net income 34,979 / 26,468 use `unitRef=usd`, definition `iso4217:USD`, scale 6. Their inspected contexts `c-40`/`c-41` bind issuer 0001652044 and July 1–September 30, 2025 / July 1–September 30, 2026, respectively. The main table still carries its millions caption and three-/nine-month/year headers. The full raw snapshot matches GOOG03, preserving its existing remaining fact evidence; no fact value, period, scale or citation quote was edited here.

Old context `[23365,24020)` also exactly matches the acquired normalized text: it is the US-GAAP/interim-estimates note, not a currency or unit definition. Replacing it removes that boilerplate from the model-visible excerpt, not the checked filing/inline provenance. Retain its already inspected GAAP-basis provenance as operator fact QA; do not pretend the new causal paragraph itself repeats a GAAP certification. No human semantic-review receipt or public grant is created by this inspection.

## Bridge and supported claim boundary

The unchanged main table supports this deterministic tie-out, in USD millions: operating income increases 9,348; OI&E falls 20,980; pretax income falls 11,632; tax provision falls 3,121; net income falls 8,511. Decimal check: `9348 - 20980 - (-3121) = -8511`. Management rounds the OI&E decline to 21.0 billion in the selected quarterly paragraph. The main-source tax reduction partly offsets the pretax decline; investment marks are therefore relevant context rather than the only arithmetic input to net income.

The combined main+compact window can support a qualified explanation that investment valuation effects help explain why reported quarterly net income fell despite operating-income growth, while attributing the primary OI&E drivers to management. Every such interpretation should cite both its relevant main financial lines and the complete quarterly causal paragraph. An exact SpaceX-loss amount, identification of the unnamed private company, recurrence forecast, stock-price effect, valuation or normalized EPS is not established by this selection.

Bounded private artifacts: `/tmp/goog-driver32-quarter-window.json` (recommended exact text+receipt) and `/tmp/goog-driver32-mdna-window.json` (1483-character QA context). No full acquired body/normalized document was persisted. The transient acquisition process ended; no second source fetch occurred. Root owns any fresh generation acquisition, actual model-envelope check and separately capped paid attempt; compare both hashes/parser again on that acquisition.
