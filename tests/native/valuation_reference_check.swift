import Foundation

@main enum ValuationReferenceCheck {
    static let apple = ResearchCompany.initial.first { $0.symbol == "AAPL" }!
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T21:45:00Z")!
    static let accession = "0000320193-26-000026"

    static func read(changed: [String: Any] = [:], envelope: [String: Any] = [:]) throws -> SECValuationReference {
        let report: [String: Any] = [
            "form": "10-K", "period_start": "2025-09-28", "period_end": "2026-09-26", "filed_at": "2026-10-28",
            "accession": accession, "filing_url": "https://www.sec.gov/Archives/edgar/data/320193/000032019326000026/\(accession)-index.html",
            "unit": "USD", "accounting_basis": "US GAAP", "retrieved_at": "2026-11-23T21:00:00Z",
            "source_sha256": String(repeating: "a", count: 64), "operating_cash_flow": "5000", "capital_expenditure": "1000",
            "outlay_basis": "property_and_equipment", "cash_equivalents": "11000", "term_debt_current": "1000",
            "term_debt_noncurrent": "9000", "term_debt": "10000", "commercial_paper": "500", "common_shares": "90000000",
            "net_debt_proxy": "-500", "free_cash_flow_proxy": "4000"
        ]
        let body: [String: Any] = ["schema_version": "sec-valuation-reference-v1", "symbol": apple.symbol, "cik": apple.cik,
                                   "status": "available", "report": report.merging(changed) { _, value in value }]
        let data = try JSONSerialization.data(withJSONObject: body.merging(envelope) { _, value in value })
        let receipt = try ResearchJSON.decoder.decode(SECValuationReference.self, from: data)
        try receipt.validate(company: apple, now: now)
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

        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--receipts" {
            let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
            for receipt in try ResearchJSON.decoder.decode([SECValuationReference].self, from: data) {
                let company = ResearchCompany.initial.first { $0.symbol == receipt.symbol }!
                try receipt.validate(company: company, now: Date())
                precondition(receipt.report?.shares != nil)
                print("\(receipt.symbol) filed inputs verified.")
            }
        }
        print("DCF reference checked for exact source, interval, currency and both formulas.")
    }
}
