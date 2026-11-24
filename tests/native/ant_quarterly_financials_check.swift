import Foundation

/// Anthropic quarterly Financials (CLAUDE-100): latest-first selection, quarter labels and dates, same-quarter prior
/// comparison only when filed, operating results kept apart from the financing revaluation, and older servers.
/// Uses an authored fixture, and root's read-only capture when its path is given.
@main enum ANTQuarterlyFinancialsCheck {
    static let ends = ["2025-03-31", "2025-06-30", "2025-09-30", "2025-12-31", "2026-03-31", "2026-06-30", "2026-09-30"]
    static let starts = ["2025-01-01", "2025-04-01", "2025-07-01", "2025-10-01", "2026-01-01", "2026-04-01", "2026-07-01"]
    // (revenue, operating income, net income, fair-value change), USD.
    static let rows: [(Int64, Int64, Int64, Int64)] = [
        (376_000_000, -935_000_000, -6_592_000_000, -5_701_000_000), (787_000_000, -1_200_000_000, -6_377_000_000, -5_241_000_000),
        (1_382_000_000, -3_089_000_000, -12_138_000_000, -9_165_000_000), (2_040_000_000, -2_836_000_000, -16_858_000_000, -14_201_000_000),
        (4_731_000_000, -1_667_000_000, -14_439_000_000, -12_791_000_000), (11_555_000_000, 974_000_000, -66_309_000_000, -59_597_000_000),
        (16_956_000_000, -567_000_000, -23_291_000_000, -21_936_000_000),
    ]

    static func fixture(status: String = "available") throws -> OwnerProspectusFinancials {
        let quarters: [[String: Any]] = zip(zip(starts, ends), rows).map { dates, row in
            let (revenue, operating, net, fair) = row
            return ["period_start": dates.0, "period_end": dates.1, "revenue": String(revenue), "compute_and_infrastructure": "0",
                    "operating_expenses": String(revenue - operating), "operating_income": String(operating),
                    "convertible_fair_value_change": String(fair), "other_income_expense": String(net - operating), "income_tax": "0",
                    "net_income": String(net)]
        }
        let report: [String: Any] = ["accession": "0001628280-26-074944",
                                     "original_url": "https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm",
                                     "filed_at": "2026-11-19", "retrieved_at": "2026-11-20T12:00:00Z", "source_sha256": String(repeating: "d", count: 64),
                                     "currency": "USD", "accounting_basis": "US GAAP", "scope": "consolidated", "audit_status": "unaudited",
                                     "quarterly": quarters]
        let body: [String: Any] = ["schema_version": "sec-prospectus-financials-v1", "symbol": "ANT", "cik": "0002130357", "status": status,
                                   "report": status == "available" ? report : NSNull()]
        let value = try ResearchJSON.decoder.decode(OwnerProspectusFinancials.self, from: JSONSerialization.data(withJSONObject: body))
        try value.validate(now: OwnerFilingCheckValidator.timestamp("2026-11-23T12:00:00Z")!)
        return value
    }

    static func verify(_ financials: OwnerProspectusFinancials, source: String) {
        guard let reading = ANTQuarterReading(financials) else { fatalError("\(source): no reading") }
        // Latest first, with its exact dates.
        precondition(reading.latest.periodEnd == "2026-09-30" && ANTQuarterReading.label(reading.latest) == "Q3 2026", source)
        precondition(reading.quarter(nil).id == "2026-09-30" && reading.quarter("unknown").id == "2026-09-30", "\(source): latest leads")
        precondition(reading.quarters.map(ANTQuarterReading.label) == ["Q1 2025", "Q2 2025", "Q3 2025", "Q4 2025", "Q1 2026", "Q2 2026", "Q3 2026"])
        let september = reading.lines(for: reading.latest)!
        precondition(september.results.map(\.kind) == [.revenue, .operating, .net] && september.financing.kind == .fairValue,
                     "\(source): financing revaluation kept apart from operating results")
        precondition(september.results[0].value == 16_956_000_000 && september.results[0].prior == 1_382_000_000
                     && september.results[0].change == 15_574_000_000, source)
        precondition(september.results[1].value == -567_000_000 && september.results[2].value == -23_291_000_000
                     && september.financing.value == -21_936_000_000 && september.financing.prior == -9_165_000_000, source)
        // June 2026: an operating profit and a net loss.
        let june = reading.lines(for: reading.quarter("2026-06-30"))!
        precondition(june.results[1].value == 974_000_000 && june.results[2].value < 0 && reading.priorYear(of: reading.quarter("2026-06-30"))?.periodEnd == "2025-06-30")
        // No same quarter a year earlier in this filing.
        precondition(reading.priorYear(of: reading.quarter("2025-12-31")) == nil && reading.lines(for: reading.quarter("2025-12-31"))!.results.allSatisfy { $0.change == nil })
        precondition(reading.priorYear(of: reading.quarter("2025-03-31")) == nil)

        let company = ResearchCompany.initial.first { $0.symbol == "ANT" }!
        let latest = CompanyLatestReport.from(financials, for: company)
        precondition(latest?.quarterly == true && latest?.isUnaudited == true && latest?.current.end == reading.latest.id)
        precondition(latest?.current.amount == 16_956_000_000 && latest?.prior?.amount == 1_382_000_000)
        precondition(latest?.current.filingURL == latest?.prior?.filingURL && latest?.current.filingURL.lastPathComponent == "anthropicpbc-424b4.htm")
        precondition(latest?.operatingMargin?.current == Decimal(-567) / Decimal(16_956))
        precondition(latest?.operatingMargin?.prior == Decimal(-3_089) / Decimal(1_382))
        let watch = WatchlistRevenue.latest(for: company, filed: latest, watch: nil, now: .now)
        precondition(watch?.isUnaudited == true && watch?.period == .quarter && watch?.end == reading.latest.id)
        let wrongIssuer = ResearchCompany(symbol: "ANT", name: "Another company", cik: "0000320193")
        precondition(CompanyLatestReport.from(financials, for: wrongIssuer) == nil)
    }

    static func main() throws {
        verify(try fixture(), source: "authored")
        if CommandLine.arguments.count > 1 {
            let capture = try ResearchJSON.decoder.decode(OwnerProspectusFinancials.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
            try capture.validate(now: Date())
            verify(capture, source: "capture")
        }
        // Formatting: USD as filed, signed differences.
        precondition(ANTQuarterReading.usd(16_956_000_000) == "$16.956B" && ANTQuarterReading.usd(-567_000_000) == "-$567M")
        precondition(ANTQuarterReading.usd(-21_936_000_000) == "-$21.936B" && ANTQuarterReading.usd(15_574_000_000, signed: true) == "+$15.574B")
        precondition(ANTQuarterReading.usd(974_000_000, signed: true) == "+$974M" && ANTQuarterReading.usd(0, signed: true) == "$0M")
        // Older or unavailable server: no quarterly reading; the audited annual path remains.
        let unavailable = try fixture(status: "unavailable")
        precondition(ANTQuarterReading(nil) == nil && ANTQuarterReading(unavailable) == nil)
        precondition(CompanyLatestReport.from(unavailable, for: ResearchCompany.initial.first { $0.symbol == "ANT" }!) == nil)

        print("ANT quarterly financials: latest-first selection, quarter labels and dates, same-quarter prior only when filed, Sep 2026 and June 2026 figures, separate financing revaluation, signed USD formatting and older-server fallback passed\(CommandLine.arguments.count > 1 ? " (with the read-only capture)" : "").")
    }
}
