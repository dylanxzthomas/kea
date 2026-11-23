/// Compatibility and comparability regression for listed-company financial history (CLAUDE-80).
/// Authored receipts only; no network.
@main enum SECListingSeriesCheck {
    static let listing = SECListing(symbol: "NVDA", name: "NVIDIA CORP", cik: "0001045810", exchange: "Nasdaq")
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T12:00:00Z")!
    static let folder = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000150/"

    static func quarter(_ value: String, _ start: String, _ end: String, form: String = "10-Q", filed: String? = nil,
                        url: String? = nil, accession: String = "0001045810-26-000150") -> [String: Any] {
        ["value": value, "period_start": start, "period_end": end, "form": form, "filed_at": filed ?? end,
         "accession": accession, "filing_url": url ?? folder + "nvda-q.htm"]
    }

    static let threeQuarters: [[String: Any]] = [
        quarter("57006000000", "2026-07-28", "2026-10-26", filed: "2026-11-19"),
        quarter("46743000000", "2026-04-28", "2026-07-27", form: "10-Q/A", filed: "2026-08-27"),
        quarter("44062000000", "2026-01-26", "2026-04-27", filed: "2026-05-28"),
    ]

    static func metric(_ id: String, label: String? = nil, unit: String? = nil, basis: String = "US GAAP", _ points: [[String: Any]]) -> [String: Any] {
        let labels = ["revenue": "Revenue", "diluted_eps": "Diluted EPS", "net_income": "Net income", "operating_income": "Operating income",
                      "operating_cash_flow": "Operating cash flow"]
        return ["id": id, "label": label ?? labels[id] ?? id, "unit": unit ?? (id == "diluted_eps" ? "USD/shares" : "USD"),
                "accounting_basis": basis, "points": points]
    }

    static func receipt(quarterly: Any?, includeKey: Bool = true, financialsRetrieved: Any = "2026-11-23T11:00:00Z",
                        annualUnit: String = "USD", extended: Bool = false) -> SECListingDetailReceipt {
        var object: [String: Any] = [
            "schema_version": "sec-listing-detail-v1",
            "listing": ["symbol": "NVDA", "name": "NVIDIA CORP", "cik": "0001045810", "exchange": "Nasdaq"],
            "filings_retrieved_at": NSNull(), "financials_retrieved_at": financialsRetrieved, "filings": [],
            "annual_metrics": financialsRetrieved is NSNull ? [] : [metric("revenue", unit: annualUnit, [
                ["value": "130497000000", "period_start": "2025-01-27", "period_end": "2026-01-25", "form": "10-K", "filed_at": "2026-02-25",
                 "accession": "0001045810-26-000021", "filing_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000021/nvda-20260125.htm"]])]
        ]
        if includeKey { object["quarterly_metrics"] = quarterly ?? NSNull() }
        if extended { object["financials_depth"] = "extended" }
        let decoded = try! ResearchJSON.decoder.decode(SECListingDetailReceipt.self, from: JSONSerialization.data(withJSONObject: object))
        try! decoded.validate(expected: listing, now: now)   // annual always remains valid and usable
        return decoded
    }

    static func ids(_ receipt: SECListingDetailReceipt) -> [String] { receipt.validatedQuarterlyMetrics(now: now).map(\.id) }

    static func main() {
        // Older servers: absent, null or unreadable quarterly data; annual still works and is chosen.
        for old in [receipt(quarterly: nil, includeKey: false), receipt(quarterly: nil), receipt(quarterly: "not an array"),
                    receipt(quarterly: [["id": "revenue"]])] {
            precondition(ids(old).isEmpty && old.annualMetrics.count == 1)
            let resolved = SECListingSeries.resolve(.init(period: .quarterly, metric: "revenue"), receipt: old, now: now)
            precondition(resolved.period == .annual && resolved.metric?.id == "revenue", "annual when quarterly is absent")
        }

        // Valid quarterly series (10-Q and 10-Q/A, 91–92 inclusive days), revenue first.
        let eps = metric("diluted_eps", [quarter("2.31", "2026-07-28", "2026-10-26", filed: "2026-11-19")])
        let full = receipt(quarterly: [eps, metric("revenue", threeQuarters)])
        precondition(ids(full) == ["diluted_eps", "revenue"] && SECListingSeries.metrics(full, period: .quarterly, now: now).map(\.id) == ["revenue", "diluted_eps"])
        let chosen = SECListingSeries.resolve(.init(period: .quarterly, metric: "diluted_eps"), receipt: full, now: now)
        precondition(chosen.period == .quarterly && chosen.metric?.id == "diluted_eps")
        let fallback = SECListingSeries.resolve(.init(period: .quarterly, metric: "net_income"), receipt: full, now: now)
        precondition(fallback.metric?.id == "revenue", "a metric not reported for the period falls back to revenue")
        let revenue = SECListingSeries.metrics(full, period: .quarterly, now: now)[0]
        precondition(SECListingSeries.chronological(revenue).map(\.periodEnd) == ["2026-04-27", "2026-07-27", "2026-10-26"])
        precondition(SECListingSeries.nearest(revenue, to: OwnerFilingCheckValidator.timestamp("2026-08-10", dateAllowed: true)!)?.periodEnd == "2026-07-27")
        let locale = Locale(identifier: "en_US")
        precondition(SECListingSeries.valueText(revenue.points[0], unit: "USD", locale: locale) == "USD 57.01B")
        let perShare = OwnerFinancialHistory.Point(value: "2.31", periodStart: "2026-07-28", periodEnd: "2026-10-26", form: "10-Q",
                                                   filedAt: "2026-11-19", accession: "0001045810-26-000150", filingUrl: folder + "nvda-q.htm")
        precondition(SECListingSeries.valueText(perShare, unit: "USD/shares", locale: locale) == "USD 2.31 per diluted share")
        precondition(SECListingSeries.unitText("USD/shares") == "US dollars per diluted share" && SECListingSeries.unitText("USD") == "US dollars")
        let originalCurrency = receipt(quarterly: [metric("revenue", unit: "EUR", threeQuarters)], annualUnit: "EUR")
        let euro = originalCurrency.validatedQuarterlyMetrics(now: now).first!
        precondition(euro.unit == "EUR" && SECListingSeries.valueText(euro.points[0], unit: euro.unit, locale: locale) == "EUR 57.01B")

        // Each invalid series is dropped on its own; valid ones remain.
        let invalid: [(String, [String: Any])] = [
            ("annual form", metric("net_income", [quarter("1", "2026-07-28", "2026-10-26", form: "10-K")])),
            ("8-K form", metric("net_income", [quarter("1", "2026-07-28", "2026-10-26", form: "8-K")])),
            ("too long", metric("net_income", [quarter("1", "2026-01-26", "2026-07-27")])),
            ("too short", metric("net_income", [quarter("1", "2026-09-01", "2026-10-26")])),
            ("filed before end", metric("net_income", [quarter("1", "2026-07-28", "2026-10-26", filed: "2026-10-01")])),
            ("filed after retrieval", metric("net_income", [quarter("1", "2026-07-28", "2026-10-26", filed: "2026-11-24")])),
            ("other issuer", metric("net_income", [quarter("1", "2026-07-28", "2026-10-26", url: "https://www.sec.gov/Archives/edgar/data/2488/000104581026000150/x.htm")])),
            ("other accession", metric("net_income", [quarter("1", "2026-07-28", "2026-10-26", accession: "0001045810-26-000999")])),
            ("bad value", metric("net_income", [quarter("1,000", "2026-07-28", "2026-10-26")])),
            ("duplicate period", metric("net_income", [quarter("1", "2026-07-28", "2026-10-26"), quarter("2", "2026-07-28", "2026-10-26")])),
            ("label", metric("net_income", label: "Profit", [quarter("1", "2026-07-28", "2026-10-26")])),
            ("income in per-share units", metric("net_income", unit: "EUR/shares", [quarter("1", "2026-07-28", "2026-10-26")])),
            ("basis", metric("net_income", basis: "JGAAP", [quarter("1", "2026-07-28", "2026-10-26")])),
            ("unsupported id", metric("gross_profit", label: "Gross profit", [quarter("1", "2026-07-28", "2026-10-26")])),
            ("empty", metric("net_income", [])),
            ("thirteen", metric("net_income", (0..<13).map { quarter("\($0)", "20\(10 + $0)-07-28", "20\(10 + $0)-10-26") })),
        ]
        for (name, bad) in invalid {
            precondition(ids(receipt(quarterly: [metric("revenue", threeQuarters), bad])) == ["revenue"], "invalid series dropped: \(name)")
        }
        // A metric id given twice is ambiguous: both copies are dropped.
        precondition(ids(receipt(quarterly: [metric("revenue", threeQuarters), metric("revenue", threeQuarters), eps])) == ["diluted_eps"])
        // More than five series, or no retrieval time: no quarterly data at all.
        precondition(ids(receipt(quarterly: Array(repeating: eps, count: 6))).isEmpty)
        precondition(ids(receipt(quarterly: [metric("revenue", threeQuarters)], financialsRetrieved: NSNull())).isEmpty)
        // Twelve standalone quarters are allowed; gaps (missing quarters) are fine.
        let twelve = (0..<12).map { quarter("\($0 + 1)", "20\(14 + $0)-07-28", "20\(14 + $0)-10-26", filed: "20\(14 + $0)-11-19") }
        precondition(ids(receipt(quarterly: [metric("revenue", twelve)])) == ["revenue"])
        precondition(ids(receipt(quarterly: [metric("revenue", twelve + [threeQuarters[0]])])).isEmpty)
        let extended = receipt(quarterly: [metric("revenue", [threeQuarters[0]] + twelve.reversed())], extended: true)
        precondition(extended.validatedQuarterlyMetrics(now: now).first?.points.count == 13)

        // Selection persists per listing; corrupt storage starts fresh.
        var store = SECListingSeries.Store()
        store.byListing[listing.id] = .init(period: .quarterly, metric: "diluted_eps")
        let restored = SECListingSeries.Store.decode(try! JSONEncoder().encode(store))
        precondition(restored.byListing[listing.id] == .init(period: .quarterly, metric: "diluted_eps"))
        precondition(SECListingSeries.Store.decode(Data("junk".utf8)) == SECListingSeries.Store())
        // Memberwise construction elsewhere still works without quarterly data.
        let built = SECListingDetailReceipt(schemaVersion: "sec-listing-detail-v1", listing: listing, filingsRetrievedAt: nil, financialsRetrievedAt: nil,
                                            filings: [], annualMetrics: [])
        precondition(built.quarterlyMetrics == nil && built.validatedQuarterlyMetrics(now: now).isEmpty)

        print("SEC listing series: absent/null/unreadable quarterly keeps annual, revenue-first quarterly metrics, saved period/metric with fallbacks, 16 invalid series dropped individually, duplicate ids, limits, gaps and persistence passed.")
    }
}
