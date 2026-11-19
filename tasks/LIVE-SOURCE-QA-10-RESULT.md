# LIVE-SOURCE-QA-10 result

November 19, 2026. Independent AI inspection of root's actual acquired MSFT source-only previews. This worker made no network request, read no credential/operator contact and created no model/provider/reviewer/publication receipt.

## Delivered

`research/drafts/MSFT-2026-11-19-source-QA.md` records the public primary-source URL, canonical issuer/accession, original source/publication and retrieval clocks, exact chosen/surrounding ranges and retained raw/normalized hashes without copying the source body. It gives one bounded useful finding and identifies unacquired context from the older draft.

## Observed source scope

- The cover identifies Microsoft, Form 10-Q and quarter ended September 30, 2026.
- Income-statement header identifies three months ended September 30, current 2026 then prior 2025, in millions except per-share amounts, unaudited.
- Wider selected window [3711,9711) contains Note 1's complete first accounting-principles sentence at offset 9431, explicitly supporting U.S. GAAP and consolidated interim statements. The later sentence is cut by the chosen end; separately labeled surrounding context contains the interim/full-year caveat.
- Revenue 92,279/77,673, operating income 45,915/37,961 and net income 36,629/27,747 match the acquired rows, starting at offsets 3891, 4159 and 4310. Dollar signs are present; the literal abbreviation USD is not spelled out in the inspected window, so USD is described as operator normalization rather than a quoted header.

## Checks actually run

Used a separate short Decimal calculation, not a model or the product projection helper: precision 50, relative change `(current − prior) / prior × 100`, half-even two-place rounding. Results are **18.80%**, **20.95%**, **32.01%**, with respective differences 14,606, 7,954 and 8,882 in stated millions.

Checked source-table arithmetic for other income/expense: `38 − (−3,660) = 3,698` before tax; `45,915 + 38 = 45,953`; `37,961 − 3,660 = 34,301`; after subtracting the table's tax provisions, `45,953 − 9,324 = 36,629` and `34,301 − 6,554 = 27,747`. No underlying investment cause was inferred from those arithmetic identities.

Programmatically checked all three chosen text lengths against their half-open ranges, equal retained URLs/hashes and exact overlap: prefix [3711,5711) matches the income preview, and the wider context's first 2,000 code points match it too. The explicit accounting sentence is complete inside the wider chosen window. This does not independently authenticate remote source bytes or recompute full-artifact hashes from partial previews.

Compared the older unpublished MSFT ledger: the three GAAP inputs/growth rates agree. Its adjusted/OpenAI reconciliation remains outside this acquisition's inspected scope and was not promoted into the new source proof. No old analyst dependency or dataset was touched.

Documentation-only slice. `git diff --check` passed. No reversible-documentation tests were added. No public release, native runtime, real model quality, human source review, investment result or broader company coverage is established.
