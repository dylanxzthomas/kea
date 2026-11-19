# LIVE-SOURCE-QA-10 result

November 19, 2026. Independent AI inspection of root's actual acquired MSFT source-only previews. This worker made no network request, read no credential/operator contact and created no model/provider/reviewer/publication receipt.

## Delivered

`research/drafts/MSFT-2026-11-19-source-QA.md` records the public primary-source URL, canonical issuer/accession, original source/publication and retrieval clocks, exact chosen/surrounding ranges and retained raw/normalized hashes without copying the source body. It gives one bounded useful finding and identifies unacquired context from the older draft.

## Observed source scope

- The cover identifies Microsoft, Form 10-Q and quarter ended September 30, 2026.
- Income-statement header identifies three months ended September 30, current 2026 then prior 2025, in millions except per-share amounts, unaudited.
- Wider selected window [3711,9711) contains Note 1's complete first accounting-principles sentence at offset 9431, explicitly supporting U.S. GAAP and consolidated interim statements. The later sentence is cut by the chosen end; separately labeled surrounding context contains the interim/full-year caveat.
- Revenue 92,279/77,673, operating income 45,915/37,961 and net income 36,629/27,747 match the acquired rows, starting at offsets 3891, 4159 and 4310. Visible dollar signs/millions header were subsequently supplemented by matching-snapshot inline markup: `U_USD` maps to `iso4217:USD`, and all six target figure groups use that unit with scale 6. The original absence of a literal visible USD abbreviation no longer leaves the normalization unsupported.

## Checks actually run

Used a separate short Decimal calculation, not a model or the product projection helper: precision 50, relative change `(current − prior) / prior × 100`, half-even two-place rounding. Results are **18.80%**, **20.95%**, **32.01%**, with respective differences 14,606, 7,954 and 8,882 in stated millions.

Checked source-table arithmetic for other income/expense: `38 − (−3,660) = 3,698` before tax; `45,915 + 38 = 45,953`; `37,961 − 3,660 = 34,301`; after subtracting the table's tax provisions, `45,953 − 9,324 = 36,629` and `34,301 − 6,554 = 27,747`. No underlying investment cause was inferred from those arithmetic identities.

Programmatically checked all three chosen text lengths against their half-open ranges, equal retained URLs/hashes and exact overlap: prefix [3711,5711) matches the income preview, and the wider context's first 2,000 code points match it too. The explicit accounting sentence is complete inside the wider chosen window. This does not independently authenticate remote source bytes or recompute full-artifact hashes from partial previews.

Compared the older unpublished MSFT ledger: the three GAAP inputs/growth rates agree. Its adjusted/OpenAI reconciliation remains outside this acquisition's inspected scope and was not promoted into the new source proof. No old analyst dependency or dataset was touched.

Documentation-only slice. `git diff --check` passed. No reversible-documentation tests were added. No public release, native runtime, real model quality, human source review, investment result or broader company coverage is established.

## Follow-up: explicit inline USD and scale verification

Independently inspected `/tmp/investment-source08/msft-unit-inspection.json`, retrieved `2026-11-19T17:56:08Z`, reporting 5,482,965 accepted raw bytes. Programmatically checked that its source URL/raw hash match the normalized previews. For each of the three target `us-gaap` concepts and its current/prior context reference, every matching occurrence has the expected visible number, `unitref=U_USD`, `unit_measure=iso4217:USD`, `scale=6` and no negative sign attribute. Six target identity groups are supported; the receipt contains 22 occurrences including repeats/other net-income contexts, not six unique rows or a complete XBRL context decode.

This resolves USD/1,000,000 normalization using source markup rather than assuming that a visible dollar sign alone names a currency. The original exact normalized source text is unchanged. Full context dates/entity/dimensions are not parsed by this small receipt, so period ordering still relies on the acquired visible header; no general XBRL extraction/completeness capability is claimed. No raw body was committed, fetched by this worker or independently authenticated; no provider, research version, human receipt or publication was created.

## Follow-up: first typed pilot within the unchanged input cap

Read root's local `msft-2026-11-19-source-only.json` and `msft-financial-context.json` without changing them. Reconstructed typed SourceEvidence, NormalizedFact, ComparableChange and ResearchPacket objects in memory, reproduced the original packet hash and exact 14,005-character complete model payload, then evaluated every nonempty comparison subset. No model, budget reservation, storage/publication operation or network call ran.

With the exact same 6,000-character source window and all nine unknowns/provenance/limitations preserved, one comparison fits (revenue 10,957; operating income 10,987; net income 10,963 characters). Every two-comparison selection fails the 12,000-character cap (12,469–12,499), as does the original three-comparison selection. The draft records all exact sizes and byte counts.

Recommended/root-agreed first typed selection is O25/O26 plus their existing operating-income YoY calculation: **10,987 characters, 11,003 UTF-8 bytes, 1,013 characters of headroom**, reduced packet hash `c2ff3a89cb21a9b6d7f08c3acde6527e4082ff60419014a58fa35cbf09bd8bd6`. Its single finding is 37,961 → 45,915 USD millions, calculated growth **20.95%**. No cap expansion or source/receipt compression is needed.

The reduced typed packet cannot claim the revenue/net-income growth contrast from the larger internal evaluation. Their source rows remain in the acquired window, but quoted source facts and omitted deterministic calculations are distinct. Permission flags remain false; size fit does not authorize model execution, human review, publication or activation. Root alone will prepare any reduced local artifact; this worker edited only the assigned QA/report documents.
