import Foundation

@main enum TrailingFinancialsCheck {
    static let company = ResearchCompany.initial.first { $0.symbol == "GOOG" }!
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T23:50:00Z")!

    static func data(metric: [String: Any] = [:], summary: [String: Any] = [:]) throws -> Data {
        let cik = company.cik
        func filing(_ form: String, number: String, filed: String, start: String, end: String) -> [String: String] {
            let accession = cik + "-26-" + number
            let url = "https://www.sec.gov/Archives/edgar/data/1652044/\(accession.replacingOccurrences(of: "-", with: ""))/\(accession)-index.html"
            return ["accession": accession, "form": form, "filed_at": filed, "period_start": start, "period_end": end, "filing_url": url]
        }
        let annual = filing("10-K", number: "000001", filed: "2026-02-15", start: "2025-01-01", end: "2025-12-31")
        let interim = filing("10-Q", number: "000002", filed: "2026-08-04", start: "2026-01-01", end: "2026-06-30")
        let revenue = ["id": "revenue", "concept": "RevenueFromContractWithCustomerExcludingAssessedTax", "annual": "400",
                       "current_ytd": "280", "prior_ytd": "170", "trailing": "510"] as [String: Any]
        let report: [String: Any] = [
            "period_start": "2025-07-01", "period_end": "2026-06-30", "unit": "USD", "accounting_basis": "US GAAP",
            "method": "annual_plus_ytd", "retrieved_at": "2026-11-22T00:00:00Z", "source_sha256": String(repeating: "a", count: 64),
            "annual_filing": annual, "interim_filing": interim, "prior_ytd_end": "2025-06-30",
            "metrics": [revenue.merging(metric) { _, new in new }]
        ]
        return try JSONSerialization.data(withJSONObject: [
            "schema_version": "sec-trailing-financials-v1", "symbol": company.symbol, "cik": cik, "status": "available",
            "report": report.merging(summary) { _, new in new }
        ])
    }

    static func load(_ data: Data) throws -> SECTrailingFinancials {
        let value = try ResearchJSON.decoder.decode(SECTrailingFinancials.self, from: data)
        try value.validate(company: company, now: now)
        return value
    }

    static func main() throws {
        let report = try load(data()).report!
        precondition(report.periodStart == "2025-07-01" && report.metrics.first?.value == 510)
        precondition(report.alignsForComparison(with: report))
        for metric in [["current_ytd": "281"], ["trailing": "511"], ["concept": "Revenue"], ["prior_ytd": "0"]] {
            precondition((try? load(data(metric: metric))) == nil)
        }
        for report in [
            ["prior_ytd_end": "2025-07-19"], ["unit": "CAD"], ["period_start": "2025-06-30"],
            ["accounting_basis": "IFRS"], ["interim_filing": NSNull()], ["method": "annual"],
            ["retrieved_at": "2026-11-25T00:00:00Z"],
        ] as [[String: Any]] {
            precondition((try? load(data(summary: report))) == nil)
        }
        for variant in [["period_start": "2025-07-09"], ["period_end": "2026-07-08"], ["unit": "TWD"], ["accounting_basis": "IFRS"]] {
            let other = try ResearchJSON.decoder.decode(SECTrailingFinancials.self, from: data(summary: variant)).report!
            precondition(!report.alignsForComparison(with: other))
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--receipts" {
            let bytes = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
            let receipts = try ResearchJSON.decoder.decode([SECTrailingFinancials].self, from: bytes)
            for receipt in receipts {
                let issuer = ResearchCompany.initial.first { $0.symbol == receipt.symbol }!
                try receipt.validate(company: issuer, now: Date())
                print(receipt.symbol, receipt.report?.periodEnd ?? "unavailable")
            }
            if let apple = receipts.first(where: { $0.symbol == "AAPL" })?.report,
               let alphabet = receipts.first(where: { $0.symbol == "GOOG" })?.report,
               let nvidia = receipts.first(where: { $0.symbol == "NVDA" })?.report {
                precondition(apple.alignsForComparison(with: alphabet))
                precondition(!nvidia.alignsForComparison(with: alphabet))
            }
        }
        print("Trailing financials verified for exact issuer, period, amount, method and comparable filing windows.")
    }
}
