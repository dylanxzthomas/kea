# CLAUDE-86 result: where Amazon, Meta and Microsoft earn revenue

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-revenue-drivers-86`, created from integrated `a745397` after committing CLAUDE-85 (`dc032e5` on `claude/kea-earnings-exhibit-85`). I read `AGENTS.md`, the revenue section of `docs/FINANCIAL-HISTORY-API.md`, and `REVENUE_MIX_LAYOUTS` / `QUARTERLY_INLINE_MIX` in `backend/annual_revenue_mix.py` at that base.

Not changed or used: backend, simulator, the stock screen, other teams' code, API charges, deployment, signing or device installation.

## Changes

- **`App/OwnerFinancialHistory.swift`** (`RevenueMix`):
  - **Components:** the backend's exact keys, with labels as filed:
    - **Amazon:** Online stores, Physical stores, Third-party seller services, Advertising services, Subscription services, Amazon Web Services (AWS), Other.
    - **Meta:** Family of Apps, Reality Labs.
    - **Microsoft FY2026:** Productivity and Business Processes, Intelligent Cloud, More Personal Computing.
    - **Microsoft FY2027:** Agents and Infra, Devices and Consumer.
  - **Kinds:** `amazon_sales_categories` ("Net sales by category"), `meta_business_segments`, `microsoft_fy2026_segments` and `microsoft_fy2027_segments` (each "Revenue by segment"). Each kind accepts only its own components.
  - **Basis notes:** `Kind.basisNote` returns a compact filed-basis note for each of Microsoft's two kinds.
  - **Report identities:** six exact entries, each with issuer, accession, primary document, filed date, fiscal quarter, periods and USD:

    | Company | Report | Accession | Document | Filed | Periods |
    |---|---|---|---|---|---|
    | Amazon | 10-K | `0001018724-26-000004` | `amzn-20251231.htm` | 2026-02-06 | FY2025–FY2023 |
    | Amazon | 10-Q | `0001018724-26-000040` | `amzn-20260930.htm` | 2026-10-30 | Q3 2026, Q3 2025 |
    | Meta | 10-K | `0001628280-26-003942` | `meta-20251231.htm` | 2026-01-29 | FY2025–FY2023 |
    | Meta | 10-Q | `0001628280-26-066773` | `meta-20260930.htm` | 2026-10-22 | Q3 2026, Q3 2025 |
    | Microsoft | 10-K | `0001193125-26-323660` | `msft-20260630.htm` | 2026-07-29 | FY2026–FY2024 |
    | Microsoft | 10-Q (FY2027 segments) | `0001193125-26-436133` | `msft-20260930.htm` | 2026-10-28 | Q1 FY2027 and restated Q1 FY2026 |

  - **Unchanged rules:** the existing strict validation and growth apply. Components must reconcile to the total, be non-negative, and match the expected keys exactly. Growth is computed only within one report, from the adjacent period.
- **`App/OwnerFinancialHistoryView.swift`** (`RevenueMixSection`): shows `basisNote` under the header for Microsoft's annual and quarterly views (identifier `financials.revenueMix.basis`). Nothing else changed.
- **`App/OwnerResearchAPIClient.swift`:** Financials sends `OwnerResearchAPIClient.financialsHeaders`. That keeps `Kea-Earnings-Archive: 2`, `Kea-Revenue-Breakdown: 2` and `Kea-Financial-History: 2`, and adds `Kea-Company-Revenue-Mix: 3`.
- **`App/CompanyAbout.swift`:**
  - **Microsoft text:** "Reports revenue in two segments: Agents and Infra, and Devices and Consumer." It also says these replaced the three segments in the previous annual report.
  - **Microsoft source:** **Microsoft Q1 FY2027 quarterly report**, quarter ended Sep 30, 2026, linking to the original 10-Q `msft-20260930.htm`.
  - **Revenue breakdown CTA:** Amazon, Meta and Microsoft now show it, because `RevenueMix.supports(cik:)` covers them. The existing reader opens on the quarter with the period control.
- **Tests:**
  - **New:** `tests/native/company_revenue_mix_check.swift` and `tests/native/check_company_revenue_mix.py`.
  - **Extended:** `tests/native/company_about_check.swift`, with Microsoft About assertions.

## Checks

- **`python3 tests/native/check_company_revenue_mix.py`: passed**, against authored bytes. The task's stated figures are used exactly: Amazon Q3 $201.944B total and $45.984B AWS, Meta Q3 $64.601B, Microsoft Q1 $76.795B and $15.484B. The other lines are authored to reconcile. It covers:
  - **The six reports:** each validates with its exact kind, original URL, quarter, USD and source title.
  - **Labels and figures:** filed labels; AWS share of the latest quarter; AWS growth against the prior-year quarter in the same 10-Q; Microsoft growth against its restated quarter.
  - **Older periods:** FY2024 and FY2023 remain readable; growth needs an adjacent period.
  - **No growth across Microsoft's restructuring:** neither view carries the other structure's segments.
  - **Older responses:** without the optional fields, all three companies still validate; annual-only also works.
  - **8 Microsoft vocabulary interchanges refused:** each kind on the other report, each segment set in the other view, the annual report used as quarterly and the reverse, Q1 labelled Q3, annual dates in the quarter.
  - **16 identity and reconciliation rejections:** one issuer's mix under another; another kind, accession, filed date, document, host or currency; annual cadence for the quarter; an unreconciled total; a missing, extra or negative category; unordered or unfiled periods; retrieved before filing.
  - **Headers on the real request,** through a stub transport: both revenue headers plus the existing two, on `/owner/v1/financials?symbol=AMZN`.
- **`python3 tests/native/check_company_about.py`: passed.** It keeps the existing no-figures and no-years rule, so my first Microsoft wording with "fiscal 2027" was caught and rewritten. It adds the Microsoft text, report, source and exact 10-Q URL.
- **Mutation sanity:** each of these made the check fail, and the files were restored and compared with `cmp`:
  - the Microsoft quarter taking the annual vocabulary;
  - the FY2027 kind accepting FY2026 segments;
  - another Amazon accession;
  - an "AWS" label instead of the filed name;
  - a generic Microsoft basis note;
  - dropping `Kea-Company-Revenue-Mix: 3`;
  - dropping `Kea-Revenue-Breakdown: 2`.

  An earlier "note missing" attempt only failed to compile, so I replaced it with the generic-note mutation, which failed at runtime.
- **`check_owner_http.py`** (with `PYTHONPATH=.`): passed.
- **Full suite:** `python3 scripts/check_owner_native.py` passed, including the existing `owner_financial_history` ("Native Financials receipt and comparison checks passed") and `owner_api` Financials checks.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

## Screen test for root

Connect to the private service, with all six reports retained.

1. **Amazon** (Companies → AMZN):
   1. Under About → How it makes money, tap **Revenue breakdown** (`company.about.revenueMix`).
   2. The sheet opens on **Quarterly**: "Net sales by category · Q3 ended Sep 30, 2026 · USD" and consolidated revenue **201.94B USD**. AWS reads "Amazon Web Services (AWS)" at **45.98B USD**, with its share of total and growth year over year. The seven lines are in filed order.
   3. **Original 10-Q revenue breakdown** opens `amzn-20260930.htm`.
   4. Switch to **Annual**: the FY2025 10-K. The menu (`financials.revenueMix.year`) offers FY2025, FY2024 and FY2023. FY2023 shows no growth line. **Original 10-K revenue breakdown** opens `amzn-20251231.htm`.
2. **Meta** (META): the same steps. "Revenue by segment" shows Family of Apps and Reality Labs. Q3 is **64.6B USD**, with links to `meta-20260930.htm` and `meta-20251231.htm`.
3. **Microsoft** (MSFT):
   1. About reads "Reports revenue in two segments: Agents and Infra, and Devices and Consumer." The attribution is "From the Microsoft Q1 FY2027 quarterly report, quarter ended Sep 30, 2026." The link opens `msft-20260930.htm`.
   2. In **Revenue breakdown**, Quarterly shows "Q1 ended Sep 30, 2026": Agents and Infra **76.8B USD** and Devices and Consumer **15.48B USD**, with the basis note about the restated prior-year quarter. The menu offers Q1 FY2027 and Q1 FY2026.
   3. Annual shows the three FY2026 10-K segments, with the note that they aren't comparable with the quarterly view. Neither view shows the other structure's segments.
4. **Regression:** NVDA, AAPL, GOOG/GOOGL and TSM breakdowns open as before.

## Unverified

- **No on-screen check:** I didn't run the simulator or a device. Layout, the notes' wrapping and number formatting haven't been seen.
- **No live data:** I didn't use a live private-service response; all values are authored.
- **Microsoft segment labels:** "Agents and Infra" and "Devices and Consumer" follow the backend keys and XBRL member names (`AgentsAndInfraMember`, `DevicesAndConsumerMember`). Root should confirm them against the 10-Q's segment headings in the screen test.
- **Pre-existing behavior kept:** an invalid breakdown still rejects the whole Financials response. The existing tests rely on this.
