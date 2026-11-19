# NVDA02 numeric rejection and substantive support

**Exact failure: unsupported fiscal-year token2027 in the interpretation's own citation. The cited revenue/operating-income support is otherwise materially stronger than the known NVDA01 expense-citation gap.** Actual attempt remains rejected, no new version; this audit does not repair/replace NVDA01 or approve research.

Read only the four expressly allowed `nvda-private-02-{packet,model-payload,provider,attempt}.json` artifacts. Packet `563c30da08b7049e3cb55ecf0816f1f1d1d375497053f541d116ad00842d1ac1`, acquired November19 at23:19:32Z from the November17 release. No model/source call, key/session/config read, validator change, response repair or publication. Root's settled measured cost remains in its original attempt manifest.

## Exact rejection

The interpretation begins **“In the third quarter of fiscal 2027”**. It cites only `evidence:dc446a2580721d95b6f04e5dbc6b17ef370ae69fd353107c3c48b915915db308`, matching source version, **segments1–3**,980 exact characters. These contain the detailed consolidated income-statement headings for three-/nine-month periods ending October25/26, with calendar **2026/2025**, millions and revenue/operating-income rows. They do **not** contain2027.

The only narrative numeric token is2027, and it is absent from that claim's resolved quote. Local `resolve_indexed_draft → validate_draft` reproduces exactly `Interpretation introduced a number absent from its cited quotations.` The fiscal2027 label exists in the *other* release excerpt, including the first fact's headline and the summary-table heading, but was not cited for this interpretation. A true packet-level statement still needs claim-level support; no date/fiscal conversion or validator exception is warranted. Indexed payload reconstruction matches the original packet byte-exactly; no whitespace or segment corruption caused rejection.

## Substantive QA

Both named metrics actually occur in this interpretation's selected table. It compares the first two, three-month columns rather than the last two YTD columns: revenue115844 versus57006 and operating income77520 versus36010, in the table's millions. Both rise. An audit-only positive-base cross-multiplication check confirms that relative operating-income growth exceeds relative revenue growth. The other available summary table **reports** the issuer's rounded YoY rates115% and103%, although that table is not part of this claim's current citation. Both excerpts originate from the same release, not independent corroboration. No percentage or normalized fact/calculation was inserted into the packet.

Thus NVDA02 does **not** repeat an operating-expense assertion supported only by an income row: it makes no expense claim and cites both metrics it discusses. The earlier saved NVDA01 was not changed or newly validated by this task. The current table still does not provide an explicit ISO USD unit or exact quarterly start; this source proof cannot become a typed anchored figure by assumption. No net-income/cash-burn/forecast claim is made.

The two facts quote the release's headline/results paragraphs, adding data-center/shipment and margin/EPS context but repeating some revenue language. The product-superiority bullet remains an issuer assertion, not independent verification. `questions=[]`, so no material research-next-step usefulness was demonstrated. These are secondary editorial/usefulness limits; they are not the reproduced validator failure.

## One focused next direction

Keep existing sources, indexed protocol, guard and limits. If root chooses one future evaluation, make the prose-selection instruction explicit: **when a selected table gives calendar end dates rather than fiscal-year labels, use “comparable three-month periods”; do not restate or infer a fiscal-year label from another source unless that source is also cited for the claim.** This addresses the precise calendar/fiscal cross-source mistake while preserving the meaningful comparison. It does not erase the need for complete own headers or change the rejected response. The current packet already contains sufficient labels and metric evidence; no additional scraping, architecture work or speculative model upgrade is justified by this result alone. No automatic paid retry is proposed.

Reproducer `/tmp/nvda02-rejection26-audit.py`; exact tokens/ranges/result `/tmp/nvda02-rejection26-audit.json`. Offline fingerprint, exact rejection, complete relevant headers/rows, audit-only relative-direction comparison, indexed reconstruction and unchanged four-file checks pass; script exits0. `git diff --check` passes. No production files changed.
