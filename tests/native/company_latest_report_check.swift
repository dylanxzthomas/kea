import Foundation

// Authored figures for the selection cases. An optional saved ANT receipt exercises the real prospectus parser.
@main struct CompanyLatestReportCheck {
    private static let issuer = ResearchCompany(symbol: "AAPL", name: "Apple", cik: "0000320193")
    private static let tsm = ResearchCompany(symbol: "TSM", name: "TSMC", cik: "0001046179")
    private static let ant = ResearchCompany(symbol: "ANT", name: "Anthropic", cik: "0002130357")
    private static let asOf = "2026-11-20T12:00:00Z"

    static func main() throws {
        let current = point("13000000000", start: "2026-04-01", end: "2026-06-30", date: "2026-07-28", number: 2)
        let prior = point("10000000000", start: "2025-04-01", end: "2025-06-30", date: "2025-07-29", number: 1, year: "25")
        let year = point("42000000000", start: "2025-07-01", end: "2026-06-30", date: "2026-08-02", number: 3, form: "10-K")
        let filing = try history(quarterly: [current, prior])
        let report = CompanyLatestReport.from(filing, for: issuer)!
        precondition(report.quarterly && report.form == "10-Q" && report.basis == "US GAAP" && report.currency == "USD")
        precondition(report.current.start == "2026-04-01" && report.current.end == "2026-06-30" && report.current.amount == 13_000_000_000)
        precondition(report.prior?.start == "2025-04-01" && report.prior?.end == "2025-06-30" && report.change == Decimal(string: "0.3"))
        precondition(report.current.filingURL.lastPathComponent == "0000320193-26-000002-index.html")
        precondition(report.prior?.filingURL.lastPathComponent == "0000320193-25-000001-index.html")
        precondition(CompanyLatestReport.from(filing, for: tsm) == nil)
        precondition(CompanyLatestReport.from(filing, for: .init(symbol: "AAPL", name: "Another issuer", cik: tsm.cik)) == nil)

        let tie = CompanyLatestReport.from(try history(annual: [year], quarterly: [current, prior]), for: issuer)!
        precondition(!tie.quarterly && tie.form == "10-K" && tie.current.amount == 42_000_000_000)
        let revisedPrior = prior.merging(["filed_at": "2026-08-01"]) { _, value in value }
        let noBaseline = CompanyLatestReport.from(try history(quarterly: [current, revisedPrior]), for: issuer)
        precondition(noBaseline?.current.amount == report.current.amount && noBaseline?.prior == nil && noBaseline?.change == nil)
        precondition(report.operatingMargin == nil)
        try verifyOperatingMargin(current: current, prior: prior, revisedPrior: revisedPrior)

        let quarter = try supplemental(tsm: true, year: "2026", previous: "2025")
        let interim = try ResearchJSON.decoder.decode(OwnerTSMQuarterReport.self, from: quarter)
        try interim.validate(now: clock())
        let tsmReport = CompanyLatestReport.from(interim, for: tsm)!
        precondition(tsmReport.quarterly && tsmReport.form == "6-K" && tsmReport.currency == "TWD")
        precondition(tsmReport.basis == "Taiwan-endorsed IAS 34" && tsmReport.current.end == "2026-09-30")
        precondition(tsmReport.current.filingURL == tsmReport.prior?.filingURL && tsmReport.current.filingURL.lastPathComponent == "exhibit.htm")
        precondition(tsmReport.supersedes(tie) && !tie.supersedes(tsmReport))
        precondition(CompanyLatestReport.from(interim, for: ant) == nil)

        let annual = try supplemental(tsm: false, year: "2025", previous: "2024")
        let prospectus = try ResearchJSON.decoder.decode(OwnerANTAnnualReport.self, from: annual)
        try prospectus.validate(now: clock())
        let antReport = CompanyLatestReport.from(prospectus, for: ant)!
        precondition(!antReport.quarterly && antReport.form == "424B4" && antReport.basis == "US GAAP")
        precondition(antReport.current.end == "2025-12-31" && antReport.prior?.end == "2024-12-31")
        precondition(antReport.current.filingURL == antReport.prior?.filingURL && antReport.change == Decimal(string: "0.3"))
        precondition(CompanyLatestReport.from(prospectus, for: tsm) == nil)
        let local = Locale(identifier: "en_US")
        precondition(ReportedAmountText.signedChange(3_100_000_000, currency: "USD", perShare: false, locale: local) == "+$3.1B")
        precondition(ReportedAmountText.signedChange(-350_000_000, currency: "USD", perShare: false, locale: local) == "-$350M")
        precondition(ReportedAmountText.signedChange(0, currency: "USD", perShare: false, locale: local) == "$0")
        precondition(ReportedAmountText.signedChange(Decimal(string: "-0.0075")!, currency: "USD", perShare: true, locale: local) == "-$0.0075")
        let taiwaneseChange = ReportedAmountText.signedChange(750_000_000, currency: "TWD", perShare: false, locale: local)
        precondition(taiwaneseChange.first == "+" && taiwaneseChange.contains("TWD") && taiwaneseChange.hasSuffix("750M"))
        let annualRow = WatchlistRevenue.latest(for: ant, filed: antReport, watch: nil, now: clock())
        precondition(annualRow?.period == .year && annualRow?.end == antReport.current.end && annualRow?.change == antReport.change)
        let quarterRow = WatchlistRevenue.latest(for: issuer, filed: report, watch: nil, now: clock())
        precondition(quarterRow?.period == .quarter && quarterRow?.displayAmount(locale: local) == "USD 13B")
        precondition(WatchlistRevenue.latest(for: issuer, filed: noBaseline, watch: nil, now: clock())?.change == nil)
        precondition(WatchlistRevenue.latest(for: issuer, filed: nil, watch: nil, now: clock()) == nil)
        try verifyLatestEarningsRelease()
        try verifyRetainedPriorityReleases()
        print("Company reported revenue and aligned operating margin checks passed with authored receipts.")

        if let path = CommandLine.arguments.dropFirst().first {
            let realReceipt = try ResearchJSON.decoder.decode(OwnerANTAnnualReport.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            try realReceipt.validate()
            let realReport = CompanyLatestReport.from(realReceipt, for: ant)!
            precondition(realReport.current.end == "2025-12-31" && realReport.prior?.end == "2024-12-31")
            precondition(realReport.change != nil && realReport.current.filingURL == realReport.prior?.filingURL)
            print("Retained real ANT prospectus receipt passed.")
        }
    }

    private static func verifyOperatingMargin(current: [String: String], prior: [String: String], revisedPrior: [String: String]) throws {
        let currentIncome = current.merging(["value": "2600000000"]) { _, value in value }
        let priorIncome = prior.merging(["value": "2500000000"]) { _, value in value }
        let comparable = try history(quarterly: [current, prior], operating: [currentIncome, priorIncome])
        let margin = CompanyLatestReport.from(comparable, for: issuer)?.operatingMargin
        precondition(margin?.current == Decimal(string: "0.2") && margin?.prior == Decimal(string: "0.25"))
        precondition(margin?.changePoints == -5)

        let differentAccession = point("999", start: "2025-04-01", end: "2025-06-30", date: "2025-07-29", number: 12, year: "25")
        let unmatchedPrior = try history(quarterly: [current, prior], operating: [currentIncome, differentAccession])
        precondition(CompanyLatestReport.from(unmatchedPrior, for: issuer)?.operatingMargin?.prior == nil)
        let differentStart = currentIncome.merging(["period_start": "2026-04-02"]) { _, value in value }
        let unmatchedCurrent = try history(quarterly: [current, prior], operating: [differentStart, priorIncome])
        precondition(CompanyLatestReport.from(unmatchedCurrent, for: issuer)?.operatingMargin == nil)
        let revisedHistory = try history(quarterly: [current, revisedPrior], operating: [currentIncome, priorIncome])
        precondition(CompanyLatestReport.from(revisedHistory, for: issuer)?.operatingMargin?.changePoints == nil)

        let loss = currentIncome.merging(["value": "-1300000000"]) { _, value in value }
        let lossHistory = try history(quarterly: [current, prior], operating: [loss, priorIncome])
        precondition(CompanyLatestReport.from(lossHistory, for: issuer)?.operatingMargin?.changePoints == -35)
        let zero = current.merging(["value": "0"]) { _, value in value }
        let noRevenue = try history(quarterly: [zero, prior], operating: [currentIncome, priorIncome])
        precondition(CompanyLatestReport.from(noRevenue, for: issuer)?.operatingMargin == nil)
    }

    private static func verifyLatestEarningsRelease() throws {
        func item(_ number: String, current: String, prior: String, publication: String, retrieved: String, amount: String) -> [String: Any] {
            let accession = "0000320193-26-\(number)"
            let archive = "https://www.sec.gov/Archives/edgar/data/320193/\(accession.replacingOccurrences(of: "-", with: ""))/"
            return ["symbol": "AAPL", "event_id": "sec:\(issuer.cik):\(accession)", "form": "8-K", "published_at": publication,
                    "source_url": archive + "cover.htm", "status": "filing_available", "version_id": NSNull(),
                    "reported_revenue": ["schema_version": "sec-earnings-revenue-v1", "exhibit_url": archive + "release.htm",
                                         "source_sha256": String(repeating: "a", count: 64), "retrieved_at": retrieved,
                                         "current": ["period_end": current, "amount_millions": amount],
                                         "prior": ["period_end": prior, "amount_millions": "10000"]]]
        }
        let receipts = [
            item("000010", current: "2026-09-26", prior: "2025-09-27", publication: "2026-10-22T20:00:00Z", retrieved: asOf, amount: "14300"),
            item("000012", current: "2026-06-27", prior: "2025-06-28", publication: "2026-10-25T20:00:00Z", retrieved: asOf, amount: "12200"),
            item("000014", current: "2026-10-30", prior: "2025-10-31", publication: "2026-11-10T20:00:00Z",
                 retrieved: "2026-11-22T12:00:00Z", amount: "99999"),
        ]
        let object: [String: Any] = ["schema_version": "owner-filing-watch-v1", "last_checked_at": asOf, "status": "active",
                                     "issuers": [["cik": issuer.cik, "symbols": [issuer.symbol], "state": "quiet", "checked_at": asOf]],
                                     "items": receipts]
        let watch = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: object))
        try watch.validate(companies: [issuer], now: clock())
        let release = CompanyLatestReport.latestEarningsRevenue(in: watch, for: issuer, now: clock())
        precondition(release?.current.periodEnd == "2026-09-26" && release?.current.amountMillions == 14_300)
        let row = WatchlistRevenue.latest(for: issuer, filed: nil, watch: watch, now: clock())
        precondition(row?.period == .quarter && row?.end == release?.current.periodEnd && row?.change == Decimal(string: "0.43"))
        precondition(row?.source == release?.exhibit && row?.displayAmount(locale: Locale(identifier: "en_US")) == "14.3B reported")
        precondition(WatchlistRevenue.latest(for: tsm, filed: nil, watch: watch, now: clock()) == nil)
        precondition(release?.currency == nil && release?.exhibit.lastPathComponent == "release.htm")
        precondition(CompanyLatestReport.latestEarningsRevenue(in: watch, for: tsm, now: clock()) == nil)
        let base = CompanyLatestReport.latestEarnings(in: watch.items, for: issuer, now: clock())!
        var enriched = receipts[0]
        let revenue = enriched["reported_revenue"] as! [String: Any]
        enriched["reported_eps"] = ["schema_version": "sec-earnings-diluted-eps-v1", "exhibit_url": revenue["exhibit_url"]!,
            "source_sha256": revenue["source_sha256"]!, "retrieved_at": asOf, "unit_label": "reported dollars per diluted share",
            "current": ["period_end": "2026-09-26", "amount_per_share": "2.10"],
            "prior": ["period_end": "2025-09-27", "amount_per_share": "1.50"]] as [String: Any]
        func opening(_ input: [String: Any]) throws -> CompanyLatestReport.Earnings {
            let receipt = try ResearchJSON.decoder.decode(OwnerFilingWatch.Item.self, from: JSONSerialization.data(withJSONObject: input))
            return CompanyLatestReport.latestEarnings(in: [receipt], for: issuer, now: clock())!
        }
        let rich = try opening(enriched)
        precondition(rich.item.eventId == base.item.eventId && rich.eps?.current.amount == Decimal(string: "2.10"))
        precondition(rich.isPreferred(to: base) && !base.isPreferred(to: rich))
        let otherHash = String(repeating: "b", count: 64)
        enriched["reported_revenue"] = revenue.merging(["source_sha256": otherHash]) { _, new in new }
        let eps = enriched["reported_eps"] as! [String: Any]
        let unbound = try opening(enriched)
        precondition(unbound.eps == nil)
        enriched["reported_eps"] = eps.merging(["source_sha256": otherHash]) { _, new in new }
        let differentCapture = try opening(enriched)
        precondition(differentCapture.eps != nil && !differentCapture.isPreferred(to: base))
    }

    private static func verifyRetainedPriorityReleases() throws {
        let date = ISO8601DateFormatter().date(from: "2026-11-26T20:00:00Z")!
        func latest(_ symbol: String) throws -> CompanyLatestReport.Earnings {
            let company = ResearchCompany.initial.first { $0.symbol == symbol }!
            let data = try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/\(symbol).json"))
            let history = IncludedFinancialHistory.validatedHistory(for: company, data: data, now: date)!
            return CompanyLatestReport.latestEarnings(in: history.earningsReleases ?? [], for: company, now: date)!
        }
        let nvidia = try latest("NVDA")
        precondition(nvidia.item.eventId == "sec:0001045810:0001045810-26-000088"
                     && nvidia.revenue.current.amountMillions == 115_844 && nvidia.eps?.current.amount == Decimal(string: "2.70"))
        precondition(nvidia.eps?.exhibit == nvidia.revenue.exhibit && nvidia.revenue.grossMargin != nil)
        precondition(nvidia.isAheadOfQuarterlyStatements(through: "2026-07-26"))
        precondition(nvidia.isAheadOfQuarterlyStatements(through: nil))
        precondition(!nvidia.isAheadOfQuarterlyStatements(through: "2026-10-25"))
        precondition(!nvidia.isAheadOfQuarterlyStatements(through: "2027-01-31"))
        let alphabet = try latest("GOOG")
        precondition(alphabet.operatingMargin?.current == Decimal(40_576) / Decimal(127_577))
        precondition(alphabet.operatingMargin?.prior != nil)
        precondition(!alphabet.isAheadOfQuarterlyStatements(through: "2026-09-30"))
    }

    private static func point(_ amount: String, start: String, end: String, date: String, number: Int,
                              year: String = "26", form: String = "10-Q") -> [String: String] {
        let id = "0000320193-\(year)-\(String(format: "%06d", number))"
        return ["value": amount, "period_start": start, "period_end": end, "form": form, "filed_at": date,
                "accession": id, "filing_url": "https://www.sec.gov/Archives/edgar/data/320193/\(id.replacingOccurrences(of: "-", with: ""))/\(id)-index.html"]
    }

    private static func history(annual: [[String: String]] = [], quarterly: [[String: String]],
                                operating: [[String: String]] = []) throws -> OwnerFinancialHistory {
        let metrics: [[String: Any]] = OwnerFinancialHistory.Metric.ID.core.map { metric in
            let revenue = metric == .revenue
            let operatingIncome = metric == .operatingIncome && !operating.isEmpty
            let available = revenue || operatingIncome
            return ["id": metric.rawValue, "label": metric.label, "status": available ? "available" : "unavailable",
                    "accounting_basis": available ? "US GAAP" : NSNull(), "taxonomy": available ? "us-gaap" : NSNull(),
                    "concept": available ? (revenue ? "Revenue" : "OperatingIncomeLoss") : NSNull(), "unit": available ? "USD" : NSNull(),
                    "annual": revenue ? annual : [], "quarterly": revenue ? quarterly : (operatingIncome ? operating : [])]
        }
        let payload: [String: Any] = ["schema_version": "financial-history-v1", "symbol": issuer.symbol, "cik": issuer.cik,
                                      "status": "available", "source_url": "https://data.sec.gov/api/xbrl/companyfacts/CIK0000320193.json",
                                      "retrieved_at": asOf, "metrics": metrics]
        let receipt = try ResearchJSON.decoder.decode(OwnerFinancialHistory.self, from: JSONSerialization.data(withJSONObject: payload))
        try receipt.validate(for: issuer, now: clock())
        return receipt
    }

    private static func supplemental(tsm isTSM: Bool, year: String, previous: String) throws -> Data {
        let company = isTSM ? tsm : ant
        let id = "\(company.cik)-26-000001"
        let archive = "https://www.sec.gov/Archives/edgar/data/\(Int(company.cik)!)/\(id.replacingOccurrences(of: "-", with: ""))/"
        func period(_ year: String, value: String) -> [String: String] {
            ["period_start": year + (isTSM ? "-07-01" : "-01-01"), "period_end": year + (isTSM ? "-09-30" : "-12-31"), "value": value]
        }
        var report: [String: Any] = ["accession": id, "filed_at": "2026-11-15", "retrieved_at": asOf,
                                     "currency": isTSM ? "TWD" : "USD", "accounting_basis": isTSM ? "Taiwan-endorsed IAS 34" : "US GAAP",
                                     "current": period(year, value: "130000000"), "prior": period(previous, value: "100000000")]
        if isTSM {
            report["filing_url"] = archive + id + "-index.htm"
            report["exhibit_url"] = archive + "exhibit.htm"
        } else {
            report["original_url"] = archive + "prospectus.htm"
        }
        return try JSONSerialization.data(withJSONObject: ["schema_version": isTSM ? "tsm-quarter-report-v1" : "ant-prospectus-annual-v1",
                                                           "symbol": company.symbol, "cik": company.cik, "status": "available", "report": report])
    }

    private static func clock() -> Date { ISO8601DateFormatter().date(from: asOf)! }
}
