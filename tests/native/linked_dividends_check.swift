import Foundation

/// Linked Upcoming reports → Dividends (CLAUDE-96): exact held dividend issuers, TSM ADS and NVIDIA common
/// rows from their validated sources, dates and order, stale and unavailable sources, past and missing
/// payments, and uncovered holdings. Authored receipts only; no network.
@main enum LinkedDividendsCheck {
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T23:50:00Z")!

    static func tsmSchedule(status: String = "checked", payments: [[String: Any]]? = nil) throws -> IssuerDividendSchedule {
        func payment(_ year: Int, _ quarter: Int, ex: String, record: String, paid: String, ads: String, news: String) -> [String: Any] {
            ["fiscal_year": year, "fiscal_quarter": quarter, "ex_dividend_date": ex, "announcement_url": "https://pr.tsmc.com/english/news/\(news)",
             "ads": ["currency": "USD", "amount": ads, "estimated": true, "record_date": record, "payment_date": paid],
             "common": ["currency": "TWD", "amount": "5", "estimated": false, "record_date": record, "payment_date": paid]]
        }
        let rows = payments ?? [
            payment(2026, 1, ex: "2026-09-11", record: "2026-09-12", paid: "2026-10-09", ads: "0.78", news: "3190"),
            payment(2026, 2, ex: "2026-12-10", record: "2026-12-11", paid: "2027-01-08", ads: "0.85", news: "3200"),
        ]
        let unavailable = status == "unavailable"
        let body: [String: Any] = ["schema_version": "issuer-dividend-schedule-v1", "symbol": "TSM", "cik": "0001046179",
                                   "source_url": IssuerDividendSchedule.source.absoluteString, "status": status,
                                   "checked_at": unavailable ? NSNull() : "2026-11-23T20:00:00Z",
                                   "source_sha256": unavailable ? NSNull() : String(repeating: "c", count: 64),
                                   "payments": unavailable ? [] : rows]
        return try ResearchJSON.decoder.decode(IssuerDividendSchedule.self, from: JSONSerialization.data(withJSONObject: body))
    }

    static func nvidiaHistory(payment: String = "2026-12-23", releases: Bool = true) throws -> OwnerFinancialHistory {
        let source = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000088/q3fy27pr.htm"
        let digest = String(repeating: "a", count: 64), checked = "2026-11-23T23:50:00Z"
        let item: [String: Any] = [
            "symbol": "NVDA", "event_id": "sec:0001045810:0001045810-26-000088", "form": "8-K", "published_at": "2026-11-17T21:00:00Z",
            "source_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000088/nvda-20261117.htm", "status": "filing_available",
            "reported_revenue": ["schema_version": "sec-earnings-revenue-v1", "exhibit_url": source, "source_sha256": digest, "retrieved_at": checked,
                                 "currency": NSNull(), "current": ["period_end": "2026-10-25", "amount_millions": "115844"],
                                 "prior": ["period_end": "2025-10-26", "amount_millions": "57006"]],
            "reported_cash_distribution": ["schema_version": "sec-quarterly-cash-distribution-v1", "exhibit_url": source, "source_sha256": digest,
                                           "retrieved_at": checked, "currency": "USD", "reported_period_end": "2026-10-25",
                                           "amount_per_share": "0.25", "record_date": "2026-12-02", "payment_date": payment],
        ]
        var body: [String: Any] = [
            "schema_version": "financial-history-v1", "symbol": "NVDA", "cik": "0001045810", "status": "unavailable",
            "source_url": "https://data.sec.gov/api/xbrl/companyfacts/CIK0001045810.json", "retrieved_at": "2026-11-23T23:00:00Z",
            "metrics": OwnerFinancialHistory.Metric.ID.core.map { metric in
                ["id": metric.rawValue, "label": metric.label, "status": "unavailable", "accounting_basis": NSNull(),
                 "taxonomy": NSNull(), "concept": NSNull(), "unit": NSNull(), "annual": [], "quarterly": []] as [String: Any]
            },
        ]
        if releases { body["earnings_releases"] = [item] }
        return try ResearchJSON.decoder.decode(OwnerFinancialHistory.self, from: JSONSerialization.data(withJSONObject: body))
    }

    static func main() throws {
        typealias Dividend = EarningsCalendarDividend
        let directory = ResearchCompany.initial
        func company(_ symbol: String) -> ResearchCompany { directory.first { $0.symbol == symbol }! }
        let tsm = company("TSM"), nvda = company("NVDA"), goog = company("GOOG"), googl = company("GOOGL"), aapl = company("AAPL")

        // Supported issuers by exact ticker and issuer; everything else is uncovered, two classes listed once each.
        precondition(Dividend.supported([tsm, aapl]).map(\.symbol) == ["TSM"] && Dividend.supported([nvda]).map(\.symbol) == ["NVDA"])
        precondition(Dividend.supported([ResearchCompany(symbol: "TSM", name: "Other", cik: "0000000001")]).isEmpty, "wrong issuer")
        precondition(Dividend.uncovered([tsm, goog, googl, aapl]) == ["AAPL", "GOOG", "GOOGL"])

        // TSM only: estimated USD per ADS with the issuer's record and payment dates; the past payment is left out.
        let tsmRead = Dividend.tsmRows(try tsmSchedule(), company: tsm, now: now)
        precondition(tsmRead.state == .checked(at: "2026-11-23T20:00:00Z"))
        precondition(tsmRead.rows.count == 1, "the October payment is past")
        let row = tsmRead.rows[0]
        precondition(row.amount == Decimal(string: "0.85") && row.currency == "USD" && row.estimated && row.unit == .perADS
                     && row.recordDay == "2026-12-11" && row.paymentDay == "2027-01-08" && row.exDividendDay == "2026-12-10"
                     && row.source.absoluteString == "https://pr.tsmc.com/english/news/3200")
        precondition(row.amountText(locale: Locale(identifier: "en_US")) == "USD 0.85 per ADS · estimated")

        // NVIDIA only: declared USD per common share, published date and exhibit, no ex-dividend date.
        let nvidiaRead = Dividend.nvidiaRows(try nvidiaHistory(), company: nvda, now: now)
        precondition(nvidiaRead.state == .checked(at: "2026-11-23T23:00:00Z") && nvidiaRead.rows.count == 1)
        let declared = nvidiaRead.rows[0]
        precondition(declared.amount == Decimal(string: "0.25") && declared.unit == .perShare && !declared.estimated
                     && declared.exDividendDay == nil && declared.publishedAt == "2026-11-17T21:00:00Z" && declared.paymentDay == "2026-12-23"
                     && declared.source.absoluteString.hasSuffix("q3fy27pr.htm"))

        // Dates and order: by scheduled payment day.
        precondition(Dividend.ordered(tsmRead.rows + nvidiaRead.rows).map(\.paymentDay) == ["2026-12-23", "2027-01-08"])

        // Unavailable, stale, missing and past.
        let unavailable = Dividend.tsmRows(try tsmSchedule(status: "unavailable"), company: tsm, now: now)
        precondition(unavailable.rows.isEmpty && unavailable.state == .unavailable)
        let stale = Dividend.tsmRows(try tsmSchedule(status: "stale"), company: tsm, now: now)
        precondition(stale.state == .stale(at: "2026-11-23T20:00:00Z") && stale.rows.allSatisfy(\.stale) && stale.rows.count == 1, "stale rows labeled")
        precondition(Dividend.tsmRows(nil, company: tsm, now: now).state == .failed)
        let schedule = try tsmSchedule()
        precondition(Dividend.tsmRows(schedule, company: nvda, now: now).rows.isEmpty, "another issuer's schedule is never used")
        let noArchive = Dividend.nvidiaRows(try nvidiaHistory(releases: false), company: nvda, now: now)
        precondition(noArchive.rows.isEmpty && noArchive.state == .unavailable, "older Financials without releases")
        let pastNvidia = Dividend.nvidiaRows(try nvidiaHistory(payment: "2026-12-01"), company: nvda, now: now)
        precondition(pastNvidia.rows.isEmpty, "an unverifiable or past payment is not upcoming")
        let laterDay = OwnerFilingCheckValidator.timestamp("2026-12-24T00:00:00Z")!
        let history = try nvidiaHistory()
        precondition(Dividend.nvidiaRows(history, company: nvda, now: laterDay).rows.isEmpty, "a payment day already past")

        print("Linked dividends: TSM ADS only, NVIDIA only, payment-day order, unavailable, stale, failed and older sources, wrong issuer, two share classes and uncovered holdings, and past or missing payments passed.")
    }
}
