# Focused new-inference shape after actual AAPL rejection

Isolated branch `gpt/focused-generation-20`, based on Root `ca72d99`. No provider,
source or other network request occurred; no key, operator configuration or app
container was read. The only actual evaluation artifact read was the explicitly
authorized `.cache/assistant-review20/aapl-curated-01-rejection.json` in Root's
worktree (SHA-256 `4f9f31b65f5975af8d5183977bd254a3304c732b898a5a6063efd7d9f09b9d1d`).

## Evidence from the rejected response

The artifact reports `Resolved selection draft exceeds the output size bound.`
Its exact packet reconstructs to the original hash. Two full-source facts plus
two interpretations duplicate the selected 1264/1002-character excerpts. The raw
candidate is 2591 characters; its exact resolved v2-equivalent JSON is **8978**,
over the unchanged 8000 cap. JSON escaping, metadata and repeated quotes count.

Offline **size-only** counterfactuals retaining both facts/all sources and one
question measure 6979 characters with only interpretation0 or 5346 with only
interpretation1. Neither modified candidate was validated, accepted, saved or sent
to a provider. Both original interpretations have semantic issues; smaller size
does not make them suitable. The actual rejected job/cost remains untouched.
Root's separate earlier GOOG rejection had no retained envelope in this lane;
this AAPL diagnosis does not establish the cause of that GOOG failure.

The first interpretation discusses rising operating expenses/sales and says sales
growth outpaced “expense growth.” That is ambiguous: exact Decimal arithmetic gives
sales growth about15.06%, operating-expense growth21.54%, and combined cost-of-sales
plus operating-expense growth13.30%. Sales did not outpace **operating expenses**;
the rising operating-expense/sales ratio does not establish that conclusion.
Gross-profit growth about19.67% provides a different possible bridge to operating
income. The response neither names that combined expense aggregate nor clearly
explains the gross-profit bridge. Do not label all possible meanings of the
unqualified phrase false, or attribute the inferred bridge to management.

The second interpretation turns management's statement about “various factors,
none of which were significant individually or in the aggregate” into a claim
that SG&A increases themselves were insignificant. The selected table explicitly
reports SG&A growth. Its additional inference about management's investment
priority is not an explicit management conclusion. Preserve the reported increase
separately from management's qualifications about its drivers.

## Approved request-only changes

The OpenAI request schema and adapter now require:

- 1 through `min(3, evidence count)` facts, each with exactly **one** citation and a
  distinct first/source excerpt identity; summary index remains zero-based.
- At most **one** focused interpretation. It may cite multiple necessary contexts;
  its text uses the simple pattern `^[^0-9]* may [^0-9]*$`.
- At most **one** unresolved question; empty interpretation/question lists remain
  valid when no substantive reasoning/gap is supported.

Extraneous new responses become `{}` with confirmed usage retained. The core
settles measured cost and rejects them, without truncating, repairing, retrying,
refunding or inventing a zero bill. Whole short-source citations remain required.

Prompt guidance requests one main supported contrast and one business-driver gap,
retains business overview/material result selection, complete own headers and
like-duration comparisons, and explicitly distinguishes expense-ratio logic and
management's driver qualifications. It keeps issuer assertions separate from
qualified AI synthesis and forbids advice, external facts and verification claims.
The wording was compacted to2755 characters; the actual AAPL packet's complete new
input is9847 characters, with all2266 source characters, all16 unknowns and original
packet hash retained. No source evidence or packet field was pruned.

Core/wire bounds, validation policy, index algorithm and immutable reads are
unchanged. Historical multi-citation facts, repeated fact sources, two qualified
interpretations and two questions remain readable under their original rules.
The synthetic15K input fixture now distributes calibration padding across its
existing nine notes, each at most500 characters, retaining their text, full6000
source, six facts, three calculations,15K target and actual12K/16K caps.

The prompt hash intentionally changes future prepared/automatic policy fingerprints
and call identities. That is not a reset of any prior job, failed attempt or hold,
nor permission to retry automatically. Root also plans separate explicit template
reasoning changes for the next evaluation; this is not a controlled A/B test and
any outcome cannot be attributed to this shape/prompt change alone.

## Checks and limits

- 53 focused checks passed, including positive1/2/3/4-source request shapes, empty
  analysis/gap, eight malformed/extraneous responses on a real temporary canonical
  ledger with measured settlement and exactly one fake transport each, all source
  text preserved, and historical larger-shape SQLite/private-owner replay.
- Full backend suite: **700 passed**, with ResourceWarnings treated as errors.
- All **7** public reader v1 contract fixtures passed.

This reduces the observed repeated-interpretation output failure; it does not
guarantee that every possible three-source response fits8000 resolved characters.
The unchanged cap still rejects oversized output. Simple shape/pattern and literal
citation checks do not prove financial entailment or prevent every wrong causal
explanation. Root owns the next explicitly admitted real five-target quality
evaluation and must assess fiscal columns, driver attribution, ratio logic, useful
reasoning, immediate private readability and actual cost without automatic retries.
