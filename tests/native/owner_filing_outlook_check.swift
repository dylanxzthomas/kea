import Foundation

@main enum OwnerFilingOutlookCheck {
    static func main() throws {
        let source = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000088/q3fy27pr.htm"
        let digest = String(repeating: "a", count: 64)
        let checked = "2026-11-23T23:50:00Z"
        let now = OwnerFilingCheckValidator.timestamp(checked)!
        let outlook: [String: Any] = [
            "schema_version": "sec-nvidia-quarterly-outlook-v1", "exhibit_url": source, "source_sha256": digest,
            "retrieved_at": checked, "currency": NSNull(), "fiscal_year": 2027, "fiscal_quarter": 4,
            "reported_period_end": "2026-10-25",
            "revenue_midpoint_millions": "130000", "revenue_tolerance_percent": "3", "gross_margin_low": "71.0",
            "gross_margin_high": "72.0", "additional_week": true, "excludes_china_data_center_compute": true
        ]
        let revenue: [String: Any] = [
            "schema_version": "sec-earnings-revenue-v1", "exhibit_url": source, "source_sha256": digest,
            "retrieved_at": checked, "currency": NSNull(),
            "current": ["period_end": "2026-10-25", "amount_millions": "115844"],
            "prior": ["period_end": "2025-10-26", "amount_millions": "57006"]
        ]
        func parsed(overrides: [String: Any] = [:]) throws -> OwnerFilingWatch.Item {
            let data: [String: Any] = [
                "symbol": "NVDA", "event_id": "sec:0001045810:0001045810-26-000088", "form": "8-K",
                "published_at": "2026-11-17T21:00:00Z",
                "source_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000088/nvda-20261117.htm",
                "status": "filing_available", "reported_revenue": revenue,
                "reported_outlook": outlook.merging(overrides) { _, value in value }
            ]
            return try ResearchJSON.decoder.decode(OwnerFilingWatch.Item.self, from: JSONSerialization.data(withJSONObject: data))
        }
        let filed = try parsed().verifiedOutlook(now: now)!
        precondition(filed.fiscalYear == 2027 && filed.fiscalQuarter == 4)
        precondition(filed.revenueMillions == 126100...133900 && filed.grossMargin == 71...72)
        precondition(filed.additionalWeek && filed.excludesChinaDataCenterCompute && filed.exhibit.absoluteString == source)
        for bad in [
            ["exhibit_url": source.replacingOccurrences(of: "000088", with: "000087")],
            ["source_sha256": "invalid"], ["reported_period_end": "2026-10-24"], ["revenue_tolerance_percent": "80"],
            ["fiscal_quarter": 5], ["fiscal_year": 2030], ["gross_margin_low": NSNull()],
            ["retrieved_at": "2026-11-25T00:00:00Z"], ["currency": "CAD"],
            ["additional_week": "yes"]
        ] as [[String: Any]] {
            let item = try parsed(overrides: bad)
            precondition(item.verifiedOutlook(now: now) == nil && item.verifiedRevenue(now: now) != nil)
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--receipt" {
            let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
            let original = try ResearchJSON.decoder.decode(OwnerFilingWatch.Item.self, from: data)
            let exact = original.verifiedOutlook(now: Date())!
            precondition(exact == filed)
        }
        print("Issuer outlook checks passed for exact release, dates, economic range, independent quarterly results and quoted basis.")
    }
}
