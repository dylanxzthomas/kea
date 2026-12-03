import Foundation

// owner-filing-watch-v1 `reported_revenue` (sec-earnings-revenue-v1). Authored fictional
// values only; no network, model, operator cache or credential.
@main struct ReportedRevenueWatchCheck {
    static func main() throws {
        var passed = 0
        func check(_ c: Bool, _ n: String) { precondition(c, "FAIL: \(n)"); passed += 1 }
        let now = ISO8601DateFormatter().date(from: "2026-10-31T12:00:00Z")!
        let acc = "0000320193-26-000101", path = "000032019326000101"
        let goodExhibit = "https://www.sec.gov/Archives/edgar/data/320193/\(path)/a8-kex991q4202609272026.htm"
        func revenue(_ overrides: [String: Any] = [:]) -> [String: Any] {
            var r: [String: Any] = ["schema_version": "sec-earnings-revenue-v1", "exhibit_url": goodExhibit,
                                    "source_sha256": String(repeating: "a1", count: 32), "retrieved_at": "2026-10-30T21:05:00Z",
                                    "currency": "USD",
                                    "current": ["period_end": "2026-09-27", "amount_millions": "102466"],
                                    "prior": ["period_end": "2025-09-27", "amount_millions": "94930"]]
            for (k, v) in overrides { r[k] = v }
            return r
        }
        func receipt(item extra: [String: Any]?, symbol: String = "AAPL", cik: String = "0000320193", eventAcc: String = acc,
                     form: String = "8-K", published: String = "2026-10-30T20:30:00Z", status: String = "queued") throws -> Data {
            var item: [String: Any] = ["symbol": symbol, "event_id": "sec:\(cik):\(eventAcc)", "form": form, "published_at": published,
                                       "source_url": "https://www.sec.gov/Archives/edgar/data/\(Int(cik)!)/\(eventAcc.replacingOccurrences(of: "-", with: ""))/\(eventAcc)-index.htm",
                                       "status": status, "version_id": NSNull()]
            if let extra { item["reported_revenue"] = extra }
            let object: [String: Any] = ["schema_version": "owner-filing-watch-v1", "last_checked_at": "2026-10-31T11:00:00Z",
                                         "next_check_at": NSNull(), "status": "active", "budget_status": NSNull(),
                                         "issuers": [["cik": cik, "symbols": [symbol], "state": "watching", "checked_at": "2026-10-31T11:00:00Z"]],
                                         "items": [item]]
            return try JSONSerialization.data(withJSONObject: object)
        }
        func read(_ data: Data) throws -> OwnerFilingWatch {
            let watch = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: data)
            try watch.validate(companies: ResearchCompany.initial, now: now)
            return watch
        }
        func verified(_ data: Data) throws -> OwnerFilingWatch.VerifiedRevenue? { try read(data).items[0].verifiedRevenue(now: now) }

        // Older receipts without the field stay readable.
        let legacy = try read(try receipt(item: nil))
        check(legacy.items.count == 1 && legacy.items[0].reportedRevenue == nil && legacy.items[0].verifiedRevenue(now: now) == nil, "legacy receipt readable, no figure")

        // Valid figure.
        let good = try verified(try receipt(item: revenue()))
        check(good?.current.amountMillions == Decimal(string: "102466") && good?.prior.amountMillions == Decimal(string: "94930"), "exact amounts")
        check(good?.currency == "USD" && good?.exhibit.absoluteString == goodExhibit, "currency and exhibit kept")
        let eps: [String: Any] = [
            "schema_version": "sec-earnings-diluted-eps-v1", "exhibit_url": goodExhibit,
            "source_sha256": String(repeating: "a1", count: 32), "retrieved_at": "2026-10-30T21:05:00Z",
            "unit_label": "reported dollars per diluted share", "currency": "USD",
            "current": ["period_end": "2026-09-27", "amount_per_share": "2.10"],
            "prior": ["period_end": "2025-09-27", "amount_per_share": "-0.50"],
        ]
        var withEPS = try JSONSerialization.jsonObject(with: receipt(item: revenue())) as! [String: Any]
        var items = withEPS["items"] as! [[String: Any]]
        items[0]["reported_eps"] = eps
        withEPS["items"] = items
        let validEPS = try read(JSONSerialization.data(withJSONObject: withEPS)).items[0].verifiedDilutedEPS(now: now)
        check(validEPS?.current.amount == Decimal(string: "2.10") && validEPS?.prior.amount == Decimal(string: "-0.50"),
              "exact quarterly diluted EPS and loss")
        for (key, value) in [
            ("exhibit_url", goodExhibit + "?other" as Any),
            ("source_sha256", String(repeating: "b", count: 64) as Any),
            ("retrieved_at", "2026-10-30T22:00:00Z" as Any),
            ("current", ["period_end": "2026-06-27", "amount_per_share": "2.10"] as Any),
            ("currency", "TWD" as Any),
        ] {
            items[0]["reported_eps"] = eps.merging([key: value], uniquingKeysWith: { _, new in new })
            withEPS["items"] = items
            let item = try read(JSONSerialization.data(withJSONObject: withEPS)).items[0]
            check(item.verifiedDilutedEPS(now: now) == nil && item.verifiedRevenue(now: now) != nil, "EPS binding rejects \(key) independently")
        }
        let expected = (Decimal(string: "102466")! - Decimal(string: "94930")!) / Decimal(string: "94930")! * 100
        check(good?.changePercent == expected, "percentage from exact Decimal amounts")
        let us = Locale(identifier: "en_US")
        check(good.map { $0.changePercent.formatted(.percent.scale(1).precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(us)) } == "+7.9%", "displayed as +7.9%")
        check(try verified(try receipt(item: revenue(["currency": NSNull()])))?.currency == nil, "absent currency stays absent (reported millions)")
        check(try verified(try receipt(item: revenue(["current": ["period_end": "2026-09-27", "amount_millions": "102466.5"]]))) != nil, "up to 4 decimals")
        check(try verified(try receipt(item: revenue(), published: "2026-09-27", status: "failed")) != nil, "same-day publication allowed; failed brief still shows the figure")
        let goog = try verified(try receipt(item: revenue(["exhibit_url": "https://www.sec.gov/Archives/edgar/data/1652044/000165204426000090/googexhibit991q32026.htm"]),
                                         symbol: "GOOG", cik: "0001652044", eventAcc: "0001652044-26-000090"))
        check(goog != nil, "GOOG exact 8-K allowed")
        let nvda = try verified(try receipt(item: revenue(["exhibit_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000077/exhibit991.htm", "currency": NSNull()]),
                                            symbol: "NVDA", cik: "0001045810", eventAcc: "0001045810-26-000077"))
        check(nvda != nil && nvda?.currency == nil, "NVDA exact 8-K allowed without inferring currency")
        let grossOptions: [String: Any] = [
            "exhibit_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000077/exhibit991.htm",
            "currency": NSNull(),
            "current": ["period_end": "2026-09-27", "amount_millions": "100", "gross_profit_millions": "70", "cost_of_revenue_millions": "30"],
            "prior": ["period_end": "2025-09-27", "amount_millions": "80", "gross_profit_millions": "48", "cost_of_revenue_millions": "32"],
        ]
        func nvidiaRevenue(_ options: [String: Any]) throws -> OwnerFilingWatch.VerifiedRevenue? {
            try verified(try receipt(item: revenue(options), symbol: "NVDA", cik: "0001045810", eventAcc: "0001045810-26-000077"))
        }
        let provenMargin = try nvidiaRevenue(grossOptions)?.grossMargin
        check(provenMargin?.current == Decimal(string: "0.7") && provenMargin?.prior == Decimal(string: "0.6")
              && provenMargin?.changePoints == 10, "only reconciled same-release periods produce gross margins")
        var mismatchedGross = grossOptions
        mismatchedGross["prior"] = ["period_end": "2025-09-27", "amount_millions": "80", "gross_profit_millions": "48", "cost_of_revenue_millions": "31"]
        let mismatch = try nvidiaRevenue(mismatchedGross)
        check(mismatch?.prior.amountMillions == 80 && mismatch?.grossMargin == nil, "bad optional margin leaves revenue intact")

        // Invalid nested data loses only the figure; the item and receipt remain.
        func dropsOnly(_ extra: Any, _ name: String, symbol: String = "AAPL", cik: String = "0000320193", eventAcc: String = acc,
                       form: String = "8-K", published: String = "2026-10-30T20:30:00Z") throws {
            let data: Data
            if let extra = extra as? [String: Any] { data = try receipt(item: extra, symbol: symbol, cik: cik, eventAcc: eventAcc, form: form, published: published) }
            else {
                var object = try JSONSerialization.jsonObject(with: try receipt(item: nil, symbol: symbol, cik: cik, eventAcc: eventAcc, form: form, published: published)) as! [String: Any]
                var items = object["items"] as! [[String: Any]]; items[0]["reported_revenue"] = extra; object["items"] = items
                data = try JSONSerialization.data(withJSONObject: object)
            }
            let watch = try read(data)
            check(watch.items.count == 1 && watch.items[0].verifiedRevenue(now: now) == nil, name)
        }
        try dropsOnly("not an object", "malformed type")
        try dropsOnly(["schema_version": "sec-earnings-revenue-v1"], "missing nested fields")
        try dropsOnly(revenue(["schema_version": "sec-earnings-revenue-v2"]), "unknown schema version")
        try dropsOnly(revenue(["exhibit_url": "https://www.sec.gov/Archives/edgar/data/320193/000032019326000999/x.htm"]), "exhibit from another accession")
        try dropsOnly(revenue(["exhibit_url": "https://www.sec.gov/Archives/edgar/data/1652044/\(path)/x.htm"]), "exhibit from another issuer")
        try dropsOnly(revenue(["exhibit_url": "https://www.sec.gov/Archives/edgar/data/320193/\(path)/x.pdf"]), "non-HTML exhibit")
        try dropsOnly(revenue(["exhibit_url": "http://www.sec.gov/Archives/edgar/data/320193/\(path)/x.htm"]), "non-HTTPS exhibit")
        try dropsOnly(revenue(["source_sha256": String(repeating: "A1", count: 32)]), "uppercase hash")
        try dropsOnly(revenue(["currency": "EUR"]), "currency other than USD")
        try dropsOnly(revenue(["retrieved_at": "2026-10-30"]), "date-only retrieval")
        try dropsOnly(revenue(["retrieved_at": "2026-10-30T20:00:00Z"]), "retrieved before publication")
        try dropsOnly(revenue(["retrieved_at": "2026-11-02T00:00:00Z"]), "retrieved in the future")
        try dropsOnly(revenue(["current": ["period_end": "2026-10-31", "amount_millions": "102466"]]), "current ends after publication")
        try dropsOnly(revenue(["prior": ["period_end": "2026-06-28", "amount_millions": "94930"]]), "periods not a year apart")
        try dropsOnly(revenue(["current": ["period_end": "2026-09-27", "amount_millions": "0"]]), "zero amount")
        try dropsOnly(revenue(["current": ["period_end": "2026-09-27", "amount_millions": "0102466"]]), "leading zero")
        try dropsOnly(revenue(["current": ["period_end": "2026-09-27", "amount_millions": "1.23456"]]), "more than 4 decimals")
        try dropsOnly(revenue(["current": ["period_end": "2026-09-27", "amount_millions": "123456789012345"]]), "more than 14 digits")
        try dropsOnly(revenue(), "8-K/A not eligible", form: "8-K/A")
        let msft = try verified(try receipt(item: revenue(["exhibit_url": "https://www.sec.gov/Archives/edgar/data/789019/000078901926000077/x.htm"]),
                                         symbol: "MSFT", cik: "0000789019", eventAcc: "0000789019-26-000077"))
        check(msft != nil, "MSFT exact 8-K allowed")
        // META is a known company without reported-revenue coverage. Keep its source identity consistent
        // so this case rejects issuer support rather than an unrelated exhibit or accession mismatch.
        check(OwnerFilingWatch.reportedRevenueIssuers["META"] == nil, "unsupported issuer fixture remains outside coverage")
        try dropsOnly(revenue(["exhibit_url": "https://www.sec.gov/Archives/edgar/data/1326801/000132680126000077/x.htm"]), "unsupported issuer",
                      symbol: "META", cik: "0001326801", eventAcc: "0001326801-26-000077")

        let tsmCIK = "0001046179", tsmAccession = "0001046179-26-000901"
        let monthURL = "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000901/tsm-revenue20261012.htm"
        let monthly: [String: Any] = ["schema_version": "sec-tsm-monthly-revenue-v1", "currency": "TWD",
                                      "source_sha256": String(repeating: "0", count: 64), "retrieved_at": "2026-10-12T15:05:00Z",
                                      "current": ["period_end": "2026-09-30", "amount_thousands": "12345"],
                                      "prior": ["period_end": "2025-09-30", "amount_thousands": "10000"]]
        func monthReport(top: [String: Any]? = [:], fields: [String: Any] = [:], inUpdates: Bool = false,
                         history: [[String: Any]]? = nil, duplicate: Bool = false) throws -> OwnerFilingWatch {
            let blank = try receipt(item: nil, symbol: "TSM", cik: tsmCIK, eventAcc: tsmAccession, form: "6-K",
                                    published: "2026-10-12T15:00:00Z", status: "filing_available")
            var object = try JSONSerialization.jsonObject(with: blank) as! [String: Any]
            var item = (object["items"] as! [[String: Any]])[0]
            item["source_url"] = monthURL
            item["reported_monthly_revenue"] = monthly.merging(fields) { _, replacement in replacement }
            object["items"] = inUpdates ? [item] : []
            if let top { object["tsm_monthly_revenue"] = item.merging(top) { _, replacement in replacement } }
            if let history { object["tsm_monthly_revenue_history"] = duplicate ? history + [item] : history }
            return try read(JSONSerialization.data(withJSONObject: object))
        }
        let tsm = try monthReport(inUpdates: true)
        let month = tsm.latestTSMMonthlyRevenue(now: now)
        check(month?.currentTWD == 12_345_000 && month?.priorTWD == 10_000_000, "TSMC thousands expand to exact TWD")
        check(month?.change == Decimal(string: "0.2345"), "monthly year-over-year uses the paired exact month")
        check(month?.filing.absoluteString == monthURL && month?.currentEnd == "2026-09-30", "source and month end are retained")
        check(tsm.lead(now: now)?.verifiedMonthlyRevenue(now: now) == month, "new monthly report can lead without a brief job")
        let tsmOverviewOnly = try monthReport()
        check(tsmOverviewOnly.lead(now: now) == nil && tsmOverviewOnly.latestTSMMonthlyRevenue(now: now) == month, "older monthly report remains company-only")
        check(tsmOverviewOnly.tsmMonthlyRevenueSeries(now: now) == [month!], "an older server can still show its one monthly report")
        let olderAccession = "0001046179-26-000880"
        let older: [String: Any] = ["symbol": "TSM", "form": "6-K", "event_id": "sec:\(tsmCIK):\(olderAccession)",
                                   "published_at": "2026-09-10T15:00:00Z", "status": "filing_available", "version_id": NSNull(),
                                   "source_url": "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000880/tsm-revenue20260910.htm",
                                   "reported_monthly_revenue": monthly.merging(["retrieved_at": "2026-09-10T15:05:00Z",
                                       "current": ["period_end": "2026-08-31", "amount_thousands": "10000"],
                                       "prior": ["period_end": "2025-08-31", "amount_thousands": "9000"]]) { _, new in new }]
        let series = try monthReport(history: [older, older], duplicate: true).tsmMonthlyRevenueSeries(now: now)
        check(series.map(\.currentEnd) == ["2026-09-30", "2026-08-31"] && series.first == month,
              "monthly history is newest-first and coalesces duplicate source receipts")
        let wrongListing = older.merging(["symbol": "GOOG"]) { _, new in new }
        check(try monthReport(history: [wrongListing]).tsmMonthlyRevenueSeries(now: now) == [month!], "monthly history checks issuer and listing")
        let conflict = older.merging(["reported_monthly_revenue": (older["reported_monthly_revenue"] as! [String: Any]).merging([
            "current": ["period_end": "2026-08-31", "amount_thousands": "11000"]]) { _, new in new }]) { _, new in new }
        check(try monthReport(history: [older, conflict]).tsmMonthlyRevenueSeries(now: now) == [month!], "conflicting figures withhold only the affected month")
        check(try monthReport(history: Array(repeating: older, count: 13)).tsmMonthlyRevenueSeries(now: now) == [month!], "oversized monthly history keeps the latest figure")
        check(try monthReport(top: nil).latestTSMMonthlyRevenue(now: now) == nil, "old watch response without TSM data is valid")
        let badMonthly: [[String: Any]] = [
            ["currency": "USD"], ["retrieved_at": "2026-10-12T14:59:59Z"], ["retrieved_at": "2026-11-02T00:00:00Z"],
            ["current": ["period_end": "2026-09-29", "amount_thousands": "12345"]],
            ["prior": ["period_end": "2025-08-31", "amount_thousands": "10000"]],
            ["prior": ["period_end": "2025-09-30", "amount_thousands": "010000"]],
        ]
        for (index, bad) in badMonthly.enumerated() {
            let watch = try monthReport(fields: bad, inUpdates: true)
            check(watch.latestTSMMonthlyRevenue(now: now) == nil && watch.items.count == 1 && watch.lead(now: now) == nil,
                  "invalid monthly field \(index) drops the figure only")
        }
        check(try monthReport(top: ["source_url": monthURL.replacingOccurrences(of: "tsm-revenue20261012", with: "tsm-revenue20261010")]).latestTSMMonthlyRevenue(now: now) == nil,
              "TSMC document date must match the SEC filing date")
        check(try monthReport(top: ["source_url": monthURL.replacingOccurrences(of: "000104617926000901", with: "000104617926000902")]).latestTSMMonthlyRevenue(now: now) == nil,
              "a different SEC accession cannot replace the report")

        func notice(_ field: Any, form: String = "8-K") throws -> OwnerFilingWatch.Item {
            var object = try JSONSerialization.jsonObject(with: receipt(item: nil, form: form, status: "filing_available")) as! [String: Any]
            var item = (object["items"] as! [[String: Any]])[0]
            item["notice_kind"] = field
            object["items"] = [item]
            return try read(JSONSerialization.data(withJSONObject: object)).items[0]
        }
        check(try notice("director_or_officer_notice").noticeKind == .directorOrOfficerNotice, "known SEC filing topic is available")
        check(try notice("unsupported_topic").noticeKind == nil, "unknown topic preserves generic filing")
        check(try notice("earnings_release", form: "10-Q").noticeKind == nil, "current report topic is limited to Form 8-K")

        print("Reported revenue watch checks: \(passed) passed. Authored values only.")
    }
}
