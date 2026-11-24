import Foundation

@main enum ValuationReferenceCheck {
    static let apple = ResearchCompany.initial.first { $0.symbol == "AAPL" }!
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T21:45:00Z")!
    static let accession = "0000320193-26-000026"

    static func read(changed: [String: Any] = [:], envelope: [String: Any] = [:], company: ResearchCompany = apple) throws -> SECValuationReference {
        let report: [String: Any] = [
            "form": "10-K", "period_start": "2025-09-28", "period_end": "2026-09-26", "filed_at": "2026-10-28",
            "accession": accession, "filing_url": "https://www.sec.gov/Archives/edgar/data/320193/000032019326000026/\(accession)-index.html",
            "unit": "USD", "accounting_basis": "US GAAP", "retrieved_at": "2026-11-23T21:00:00Z",
            "source_sha256": String(repeating: "a", count: 64), "operating_cash_flow": "5000", "capital_expenditure": "1000",
            "outlay_basis": "property_and_equipment", "cash_equivalents": "11000", "term_debt_current": "1000",
            "term_debt_noncurrent": "9000", "term_debt": "10000", "commercial_paper": "500", "common_shares": "90000000",
            "net_debt_proxy": "-500", "free_cash_flow_proxy": "4000"
        ]
        let body: [String: Any] = ["schema_version": "sec-valuation-reference-v1", "symbol": company.symbol, "cik": company.cik,
                                   "status": "available", "report": report.merging(changed) { _, value in value }]
        let data = try JSONSerialization.data(withJSONObject: body.merging(envelope) { _, value in value })
        let receipt = try ResearchJSON.decoder.decode(SECValuationReference.self, from: data)
        try receipt.validate(company: company, now: now)
        return receipt
    }

    static func main() throws {
        let filed = try read().report!
        precondition(filed.startingCash == 4000 && filed.netDebt == -500 && filed.shares == 90_000_000)
        for invalid in [
            ["free_cash_flow_proxy": "4001"], ["net_debt_proxy": "1500"], ["capital_expenditure": "-10"],
            ["term_debt_noncurrent": "8000"], ["commercial_paper": NSNull()], ["common_shares": "90000000.3"],
            ["filing_url": "https://www.sec.gov/Archives/edgar/data/1045810/000032019326000026/\(accession)-index.html"],
            ["period_start": "2026-06-27"], ["retrieved_at": "2026-11-24T04:00:00Z"], ["outlay_basis": "productive_assets"]
        ] as [[String: Any]] {
            precondition((try? read(changed: invalid)) == nil)
        }
        precondition((try? read(envelope: ["cik": "0001045810"])) == nil)
        precondition((try? read(envelope: ["status": "unavailable"])) == nil)
        let unavailable = try read(envelope: ["status": "unavailable", "report": NSNull()])
        precondition(unavailable.report == nil)
        try verifyTreasury()

        let tsm = ResearchCompany.initial.first { $0.symbol == "TSM" }!
        let tsmOriginal = "https://www.sec.gov/Archives/edgar/data/1046179/000162828026025362/0001628280-26-025362-index.htm"
        let asFiled: [String: Any] = [
            "form": "20-F", "period_start": "2025-01-01", "period_end": "2025-12-31", "filed_at": "2026-04-16",
            "accession": "0001628280-26-025362", "filing_url": tsmOriginal, "unit": "TWD", "accounting_basis": "IFRS",
            "commercial_paper": NSNull(), "net_debt_proxy": "-1000", "common_shares": "25000000003", "ordinary_shares_per_ads": 5,
            "borrowings": ["current_bonds": "700", "noncurrent_bonds": "8000", "current_bank_loans": "300", "noncurrent_bank_loans": "1000"]
        ]
        let tsmReport = try read(changed: asFiled, company: tsm).report!
        precondition(tsmReport.shares == 25_000_000_003 && tsmReport.valuationShares == Decimal(string: "5000000000.6"))
        precondition(tsmReport.original?.absoluteString == tsmOriginal)
        for mutation in [["ordinary_shares_per_ads": 4], ["unit": "USD"], ["borrowings": NSNull()], ["form": "10-K"],
                         ["net_debt_proxy": "-500"]] as [[String: Any]] {
            precondition((try? read(changed: asFiled.merging(mutation) { _, value in value }, company: tsm)) == nil)
        }

        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--receipts" {
            let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
            for receipt in try ResearchJSON.decoder.decode([SECValuationReference].self, from: data) {
                let company = ResearchCompany.initial.first { $0.symbol == receipt.symbol }!
                try receipt.validate(company: company, now: Date())
                precondition(receipt.report?.shares != nil)
                if receipt.symbol == "TSM" {
                    let tsm = receipt.report!
                    precondition(tsm.valuationShares == Decimal(string: "5186504904.2") && tsm.netDebt == -1_599_062_700_000)
                }
                print("\(receipt.symbol) filed inputs verified.")
            }
        }
        print("DCF reference checked for exact source, interval, currency and both formulas.")
    }

    private static func verifyTreasury() throws {
        let body: [String: Any] = [
            "schema_version": "fred-treasury-reference-v1", "series": "DGS10", "currency": "USD", "unit": "percent",
            "source_url": "https://fred.stlouisfed.org/series/DGS10", "status": "available", "retrieved_at": "2026-11-23T21:30:00Z",
            "source_sha256": String(repeating: "a", count: 64),
            "observations": [["date": "2026-11-19", "percent": "4.81"], ["date": "2026-11-20", "percent": "4.72"]]
        ]
        func reference(_ changes: [String: Any] = [:]) throws -> TreasuryReference {
            let bytes = try JSONSerialization.data(withJSONObject: body.merging(changes) { _, new in new })
            let result = try ResearchJSON.decoder.decode(TreasuryReference.self, from: bytes)
            try result.validate(now: now)
            return result
        }
        let values = try reference().observations
        precondition(values.last?.value == Decimal(string: "4.72"))
        for mutation in [
            ["series": "DGS2"], ["currency": "TWD"], ["source_sha256": "wrong"],
            ["retrieved_at": "2026-11-24T21:30:00Z"], ["status": "unavailable"],
            ["observations": [["date": "2026-11-21", "percent": "4.72"]]],
            ["observations": [["date": "2026-11-20", "percent": "NaN"]]],
            ["observations": [["date": "2026-11-18", "percent": "4.72"]]]
        ] as [[String: Any]] {
            precondition((try? reference(mutation)) == nil)
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--treasury" {
            let bytes = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
            let actual = try ResearchJSON.decoder.decode(TreasuryReference.self, from: bytes)
            try actual.validate(now: .now)
            precondition(actual.observations.last?.date == "2026-11-20" && actual.observations.last?.value == Decimal(string: "4.92"))
        }
    }
}
