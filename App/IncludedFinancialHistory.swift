import Foundation

/// A dated collection of public SEC figures included with the app, available before connecting.
enum IncludedFinancialHistory {
    private static let symbols: Set<String> = ["AAPL", "GOOG", "GOOGL", "NVDA", "TSM"]

    private static let histories: [String: OwnerFinancialHistory] = {
        let entries = ResearchCompany.initial.filter { symbols.contains($0.symbol) }.compactMap { company in
            validatedHistory(for: company, data: resource(company.symbol)).map { (company.symbol, $0) }
        }
        return Dictionary(uniqueKeysWithValues: entries)
    }()

    static func recent(for company: ResearchCompany) -> OwnerFinancialHistory? {
        guard let history = histories[company.symbol], history.cik == company.cik else { return nil }
        return history
    }

    static let tsmQuarter: OwnerTSMQuarterReport? = {
        guard let report: OwnerTSMQuarterReport = decode(resource("TSM-quarter-report")),
              (try? report.validate()) != nil, report.status == .available else { return nil }
        return report
    }()

    static let antQuarter: OwnerProspectusFinancials? = {
        guard let report: OwnerProspectusFinancials = decode(resource("ANT-prospectus-financials")),
              (try? report.validate()) != nil, report.status == .available else { return nil }
        return report
    }()

    static func validatedHistory(for company: ResearchCompany, data: Data?, now: Date = Date()) -> OwnerFinancialHistory? {
        guard let history: OwnerFinancialHistory = decode(data),
              (try? history.validate(for: company, now: now)) != nil, history.status == .available else { return nil }
        return history
    }

    private static func resource(_ name: String) -> Data? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "IncludedFinancials") else { return nil }
        return try? Data(contentsOf: url)
    }

    private static func decode<T: Decodable>(_ data: Data?) -> T? {
        guard let data, !data.isEmpty, data.count <= 256_000 else { return nil }
        return try? ResearchJSON.decoder.decode(T.self, from: data)
    }
}
