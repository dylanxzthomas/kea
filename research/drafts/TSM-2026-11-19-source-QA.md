# TSM: official source route and bounded acquisition QA

**UNPUBLISHED, source-only internal inspection, November 19, 2026.** No model call, generated research packet, review approval, publication or live-reader coverage. Model use, excerpt display and derivative display remain **false**. This is source discovery for the investing product; the user's position size and private portfolio records were neither requested nor accessed.

## Verified issuer and selected sources

Actual [SEC submissions JSON](https://data.sec.gov/submissions/CIK0001046179.json), retrieved **2026-11-19T19:32:29Z**, identifies Taiwan Semiconductor Manufacturing Co Ltd, CIK **0001046179**, **TSM / NYSE** and TSMWF / OTC, fiscal year end December 31. The [issuer's October revenue release](https://pr.tsmc.com/english/news/3349) separately identifies NYSE TSM and Taiwan-listed 2330; these are different security identifiers, not interchangeable tickers.

The acquired current-recent array has 1,001 aligned rows, within the existing 5,000-row operator inspection bound. No older submissions archive was requested. In received order, the newest overall record is a November 18 Form 4. The newest 6-K is the November 13 financial package below. “Latest quarterly package” must not be presented as “latest filing of every type.”

| Purpose | Verified official path | Filing metadata / limitation |
| --- | --- | --- |
| Quarterly statements | [6-K index, 0001046179-26-000801](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/0001046179-26-000801-index.htm) | Filed November 13; report date September 30, 2026; SEC JSON acceptance **2026-11-13T11:02:30.000Z**. |
| Cover versus useful document | [Primary 6-K cover](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/tsm-fsx20261113x6k.htm) → explicit index-listed [EX-99.1 statements](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/a2026q3consolidatedreport-.htm) | Cover only identifies the attached statements. The acquired financial content is **the exhibit**, not the primary cover. |
| More recent monthly operating disclosure | [November 10 6-K primary](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000796/tsm-revenue20261110.htm) | October revenue; [index](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000796/0001046179-26-000796-index.htm) and SEC JSON acceptance **2026-11-10T12:01:33.000Z**. Public contents inspected through the search connector; no raw-body/normalizer receipt is claimed for it. |
| Annual reference | [20-F index, 0001628280-26-025362](https://www.sec.gov/Archives/edgar/data/1046179/000162828026025362/0001628280-26-025362-index.htm) | Latest 20-F in the acquired recent array: filed April 16, 2026, year ended December 31, 2025. Index lists primary **10,355,816 bytes**, above the unchanged **8,000,000-byte** downloader cap. It was **not downloaded** by this worker; this is an index-reported gap, not a reproduced network-size failure. |

Issuer IR also offers [quarterly results](https://investor.tsmc.com/english/quarterly-results/2026/q3), an [earnings release PDF](https://investor.tsmc.com/english/encrypt/files/encrypt_file/reports/2026-10/526b65af7305df2dde6b9ece6812b1fdf1e49f9b/3Q26%20EarningsRelease.pdf) and [monthly revenue](https://investor.tsmc.com/english/monthly-revenue/2026). The quarterly page timed out in one connector read; the SEC exhibit supplied useful HTML without needing PDF/OCR or issuer-site scraping. No PDF body was acquired or parsed here.

## Actual exhibit receipts

Used the unchanged lower-level `SECClient.submissions` with an explicitly verified issuer dictionary, then `DocumentClient.fetch` on the exact index-listed exhibit URL. The already authorized SEC operator contact was supplied per command only, never guessed or stored in these artifacts. No curated-company/form allowlist was changed or monkeypatched. Existing socket/stream/byte/text limits and no-redirect transport remained in force.

Both acquisitions accepted **4,899,111 raw bytes** as HTML; the index lists 4,899,006 bytes. Report the accepted snapshot size, rather than treating the index size as an exact transport receipt. Both snapshots have:

- raw SHA-256: `9a95037c8f1b2fbefdcacd54a6f4dfaa4ca062f0c2a879e0704111c23efcac64`;
- normalized SHA-256: `0e6b002bc8d5e33d1fe52883f07d9d7f50da040bc1417011144975c2c7028d97`;
- normalizer `sec-visible-html/1.0.0`, full normalized length **156,074 Unicode code points**.

| Acquisition | Original retrieval, UTC | Zero-based half-open selected range |
| --- | --- | --- |
| Bounded initial context | 2026-11-19T19:32:30Z | [0,12000) — lower-level inspection, not a 6,000-character generation selection |
| Explicit income window | 2026-11-19T19:33:51Z | **[10200,16200)** — 6,000 characters |

Their overlapping [10200,12000) text agrees exactly. The second receipt contains the statement header, currency/scale, quarterly and nine-month column identities, operating results and per-share section. These hash/overlap checks establish acquisition consistency, not independent authentication of issuer truth.

**Role limitation:** the reused normalizer's existing receipt/limitations say “primary document.” That wording is retained in the companion receipt for transparency; it does **not** convert this EX-99.1 into accepted primary-filing evidence. No `adapt_document` output or `source-preview-v1` CLI success is represented. The research-only receipt explicitly records the exhibit role and unsupported adapter boundary.

## Financial-context QA

The selected statement is consolidated, in **New Taiwan dollars at scale 1,000**, with per-share exceptions. Read the first two amount columns for **July 1–September 30, 2026 versus 2025**; later columns are **nine-month YTD**, not additional quarters.

| Selected quarterly measure, TWD thousands | Prior 2025 | Current 2026 | Independently calculated YoY |
| --- | ---: | ---: | ---: |
| Revenue | 989,918,318 | 1,494,243,284 | 50.95% |
| Income from operations | 500,684,818 | 876,445,164 | 75.05% |

Row starts are normalized offsets **10636** and **11616**. Calculations use Decimal precision 50 and half-even rounding to two places. This supports a bounded candidate finding that operating income grew faster than revenue; durability and cause remain unexamined. Total net income and income attributable to the parent are separate rows. Do not substitute one for the other or confuse local per-share earnings with ADR earnings.

The acquired initial context identifies **IAS 34 as endorsed in the Republic of China / Taiwan-IFRS**, an independent auditors' **review**, and an English translation subject to the Chinese original. It does not establish a U.S. GAAP basis or an audit opinion. Basis references at offsets **1548/3109** are **outside** the 6,000-character income window. As with the Apple source QA, separate inspections do not create a supported joined generation window; no automatic joining or cap increase was added. Preserve the ROC qualification rather than silently equating all IFRS regimes. The underlying table's complete qualifiers remain available in the temporary acquired windows.

The [monthly source](https://www.sec.gov/Archives/edgar/data/1046179/000104617926000796/tsm-revenue20261110.htm) separately uses a rounded TWD-million release table and a more precise TWD-thousand table for October and January–October. The [issuer monthly page](https://investor.tsmc.com/english/monthly-revenue/2026) labels the figures unaudited and explains its Taiwan-endorsed IFRS convention. Do not combine their scales, relabel a month or YTD as a quarter, or infer USD values from the exchange where the ADR trades.

## Smallest next interface, for root review

1. **Verified issuer/forms:** explicitly add TSM/CIK to the curated issuer mapping and foreign forms 6-K/20-F to supported metadata only after review. Current `PreviewConfig`, `select_recent` and `adapt_document` refuse TSM; form filters also exclude its filings. Do not turn an unsupported issuer into a successful empty feed.
2. **Explicit exhibit binding:** for this useful quarterly path, bind the index-listed EX-99.1 filename/role to its parent accession and issuer, validate the same official archive, preserve clocks/hashes, and represent exhibit scope truthfully. A catalog/form addition alone would still fetch a cover page. Replacing the primary URL while keeping the primary-evidence scope is insufficient. No general arbitrary-URL or automatic linked-file crawler is needed for this first reviewed exhibit.
3. **Accounting context:** resolve the separated basis context through an approved bounded source-selection interface or an explicitly reviewed evidence set. The core can represent quarter/TWD/IFRS shapes today, but it does not encode Taiwan endorsement as a separate basis enum. Retain that qualification in source/definition context and assess comparability; do not claim a generation-ready packet from this QA. Monthly and nine-month types are currently unsupported and should remain honest source-only disclosures until deliberately modeled. The oversized annual filing remains unavailable under current limits; the smaller quarterly exhibit is the focused route to examine first.

This is a source-adapter handoff, not a request for more UI features, broad coverage, a price feed or a larger input/body cap. Root owns any source interface changes and all paid calls.

## Reproducibility and checks

Companion [receipt manifest](TSM-2026-11-19-source-receipts.json) records the actual clocks, hashes, ranges, identity, selected metadata and false permission flags **without raw HTML or excerpt text**. Full bounded analysis receipts are temporarily at `/tmp/investment-tsm-source13/{metadata-inspection.json,financial-prefix-inspection.json,income-window-inspection.json}`. The acquisition scripts there read only the explicitly supplied SEC contact variable; no API credential/model configuration was read. Temporary files may expire. No private holding or contact appears in committed data.

[Offline compatibility checks](TSM-2026-11-19-compatibility-check.py) pass **11 tests** using actual backend validation boundaries and the receipt manifest: current issuer/form refusal; archive-versus-issuer route limits; exhibit URL acceptance versus missing role binding; unchanged body-size boundary; receipt consistency; denied downstream permissions; TWD/IFRS quarter shape and operating-income arithmetic; rejection of month/YTD coercion and mismatched currency/scale/basis. Shape checks are not source/evidence approval. They make no network/model request and do not monkeypatch a supported universe.

Run `python3 research/drafts/TSM-2026-11-19-compatibility-check.py`. `git diff --check` passes. No production source, App, project, persistence, API or backend implementation file changed. No build is needed for these research artifacts; native/source-interface runtime behavior remains unimplemented by this lane.
