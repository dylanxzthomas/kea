import Foundation

/// Authored-byte checks for the Overview previews (CLAUDE-105): latest filings from a loaded listing
/// receipt, insider rows with totals only under verified full-window coverage, and a same-industry rail
/// limited to supported companies whose ticker and issuer both match. No SEC request, no SwiftUI.
@main enum CompanyOverviewPreviewCheck {
    typealias Row = [String: Any]
    static let pltr = SECListing(symbol: "PLTR", name: "Palantir Technologies Inc.", cik: "0001321655", exchange: "Nasdaq")
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T12:00:00Z")!
    static let folder = "https://www.sec.gov/Archives/edgar/data/1321655/"
    static let owner: Row = ["name": "Example Officer", "roles": ["Officer"], "title": "Chief Financial Officer"]

    static func filing(_ accession: String, filed: String, form: String = "4", original: Any = NSNull()) -> Row {
        ["accession": accession, "filed_at": filed, "form": form, "original_filing_date": original, "scheduled_plan": NSNull(),
         "source_url": folder + accession.replacingOccurrences(of: "-", with: "") + "/" + accession + "-index.htm"]
    }

    static func trade(_ id: String, day: String, code: String, filing: Row) -> Row {
        ["id": id, "transaction_date": day, "code": code, "security_title": "Class A Common Stock", "shares": "1000",
         "price_per_share": "175.25", "shares_after": "50000", "ownership": "D", "has_footnotes": false,
         "reporting_owners": [owner], "filing": filing]
    }

    static func archive(_ quarter: String, retrieved: String) -> Row {
        ["quarter": quarter, "source_url": "https://www.sec.gov/files/structureddata/data/insider-transactions-data-sets/\(quarter)_form345.zip",
         "sha256": String(repeating: "a", count: 64), "retrieved_at": retrieved]
    }

    static let novemberFiling = filing("0001321655-26-000090", filed: "2026-11-20")
    // Filed newest first, as the history is ordered.
    static let rowA = trade("0001321655-26-000090:1001", day: "2026-11-18", code: "S", filing: novemberFiling)
    static let rowB = trade("0001321655-26-000090:1002", day: "2026-11-17", code: "P", filing: novemberFiling)
    static let rowC = trade("0001321655-26-000050:2001", day: "2026-09-12", code: "S", filing: filing("0001321655-26-000050", filed: "2026-09-15"))
    static let rowD = trade("0001321655-26-000030:3001", day: "2026-08-05", code: "P", filing: filing("0001321655-26-000030", filed: "2026-08-10"))
    static let archives = [archive("2026q3", retrieved: "2026-10-15T12:00:00Z"), archive("2026q2", retrieved: "2026-07-10T12:00:00Z")]
    static let recent: Row = ["checked_at": "2026-11-23T10:00:00Z", "since": "2026-10-01", "examined_filings": 3, "has_unread_reports": false]

    static func history(status: String = "available", archives: [Row] = archives, rows: [Row] = [rowA, rowB, rowC, rowD],
                        hasMore: Bool = false, recentCheck: Any? = recent) -> SECInsiderHistory {
        var value: Row = ["schema_version": "sec-insider-history-v1", "status": status, "archives": archives,
                          "transactions": rows, "has_more": hasMore,
                          "listing": ["symbol": pltr.symbol, "name": pltr.name, "cik": pltr.cik, "exchange": pltr.exchange]]
        if let recentCheck { value["recent_check"] = recentCheck }
        let decoded = try! ResearchJSON.decoder.decode(SECInsiderHistory.self, from: JSONSerialization.data(withJSONObject: value))
        try! decoded.validate(expected: pltr, now: now)   // every fixture must be a history the store would accept
        return decoded
    }

    static func withheld(_ summary: CompanyOverviewPreview.InsiderSummary?, _ fragment: String, _ label: String) {
        guard case let .withheld(reason)? = summary?.totals else { preconditionFailure("\(label): totals must be withheld") }
        precondition(reason.contains(fragment), "\(label): \(reason)")
    }

    static func main() throws {
        try insider()
        try filings()
        try peers()
        print("Company Overview preview checks passed; authored fixtures, no network.")
    }

    static func insider() throws {
        // Verified coverage: contiguous data sets reach back past the window, the recent check has no unread reports,
        // the page isn't truncated. Window is 90 days ending on the recent check's day.
        let full = CompanyOverviewPreview.insider(history())
        precondition(full?.rows.map(\.id) == [rowA, rowB, rowC].map { $0["id"] as! String }, "latest three reported rows, in filed order")
        precondition(full?.totals == .verified(start: "2026-08-25", end: "2026-11-23", purchases: 1, sales: 2),
                     "August 5 purchase is outside the window: \(String(describing: full?.totals))")
        precondition(CompanyOverviewPreview.totalsText(full!.totals)
                     == "1 purchase and 2 sales with transaction dates \(ResearchDate.display("2026-08-25")) to \(ResearchDate.display("2026-11-23")).")
        let quiet = CompanyOverviewPreview.insider(history(rows: [rowD]))
        precondition(quiet?.totals == .verified(start: "2026-08-25", end: "2026-11-23", purchases: 0, sales: 0))
        precondition(CompanyOverviewPreview.totalsText(quiet!.totals).hasPrefix("No purchases or sales with transaction dates"))

        // Anything short of full coverage shows the dated rows but no totals.
        withheld(CompanyOverviewPreview.insider(history(recentCheck: nil)), "haven’t been checked", "no recent check")
        var unread = recent; unread["has_unread_reports"] = true
        withheld(CompanyOverviewPreview.insider(history(recentCheck: unread)), "haven’t been read yet", "unread reports")
        precondition(CompanyOverviewPreview.insider(history(recentCheck: unread))?.rows.count == 3, "rows still shown without totals")
        withheld(CompanyOverviewPreview.insider(history(archives: [archives[0], archive("2026q1", retrieved: "2026-04-10T12:00:00Z")])),
                 "don’t cover", "gap between quarterly data sets")
        withheld(CompanyOverviewPreview.insider(history(archives: [archives[0]]), windowDays: 180), "don’t cover the full 180 days",
                 "window older than the oldest data set")
        precondition(CompanyOverviewPreview.insider(history(archives: [archives[0]]))?.totals
                     == .verified(start: "2026-08-25", end: "2026-11-23", purchases: 1, sales: 2), "one quarter suffices for 90 days")
        // A truncated page is complete for the window only when it already reaches a filing before the window.
        precondition(CompanyOverviewPreview.insider(history(hasMore: true))?.totals
                     == .verified(start: "2026-08-25", end: "2026-11-23", purchases: 1, sales: 2), "page reaches past the window")
        withheld(CompanyOverviewPreview.insider(history(rows: [rowA, rowB, rowC], hasMore: true)), "Only the latest 40", "truncated inside window")
        let amended = trade("0001321655-26-000070:4001", day: "2026-10-02", code: "S",
                            filing: filing("0001321655-26-000070", filed: "2026-10-20", form: "4/A", original: "2026-10-05"))
        withheld(CompanyOverviewPreview.insider(history(rows: [rowA, rowB, amended, rowC, rowD])), "Amended", "amendment in window")
        let earlierTrade = trade("0001321655-26-000070:4001", day: "2026-08-23", code: "S",
                                 filing: filing("0001321655-26-000070", filed: "2026-10-20", form: "4/A", original: "2026-09-03"))
        withheld(CompanyOverviewPreview.insider(history(rows: [rowA, rowB, earlierTrade, rowC, rowD])),
                 "Amended", "amended transaction moved outside the window")
        precondition(CompanyOverviewPreview.insider(history(status: "unavailable", archives: [], rows: [], recentCheck: nil)) == nil,
                     "no ownership source, no preview")

        precondition(CompanyOverviewPreview.quarterStart("2026q1") == "2026-01-01" && CompanyOverviewPreview.quarterStart("2026q4") == "2026-10-01")
        precondition(CompanyOverviewPreview.quarterStart("2026q5") == nil && CompanyOverviewPreview.quarterStart("26q1") == nil)
        precondition(CompanyOverviewPreview.contiguous(["2026q1", "2025q4", "2025q3"]), "year boundary")
        precondition(!CompanyOverviewPreview.contiguous(["2026q3", "2026q1"]) && !CompanyOverviewPreview.contiguous([]))
        precondition(!CompanyOverviewPreview.contiguous(["2026q2", "2026q3"]), "oldest first is not newest-first contiguous")
        let row = full!.rows[0]
        precondition(CompanyOverviewPreview.rowTitle(row) == "Sale · Example Officer")
        precondition(CompanyOverviewPreview.rowDetail(row, shares: "1,000")
                     == "1,000 shares · Transaction \(ResearchDate.display("2026-11-18")) · Reported \(ResearchDate.display("2026-11-20"))")
    }

    static func filings() throws {
        let nvda = SECListing(symbol: "NVDA", name: "NVIDIA CORP", cik: "0001045810", exchange: "Nasdaq")
        func filed(_ form: String, _ accession: String, _ day: String, folder: String = "https://www.sec.gov/Archives/edgar/data/1045810/") -> Row {
            ["form": form, "accession": accession, "filed_at": day,
             "document_url": folder + accession.replacingOccurrences(of: "-", with: "") + "/doc.htm"]
        }
        func receipt(_ filings: [Row], retrieved: Any = "2026-11-23T11:00:00Z") -> SECListingDetailReceipt {
            let object: Row = ["schema_version": "sec-listing-detail-v1",
                               "listing": ["symbol": nvda.symbol, "name": nvda.name, "cik": nvda.cik, "exchange": nvda.exchange],
                               "filings_retrieved_at": retrieved, "financials_retrieved_at": "2026-11-23T11:00:00Z",
                               "filings": filings, "annual_metrics": []]
            return try! ResearchJSON.decoder.decode(SECListingDetailReceipt.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let rows = [filed("10-Q", "0001045810-26-000040", "2026-08-27"), filed("8-K", "0001045810-26-000050", "2026-11-19"),
                    filed("10-K", "0001045810-26-000021", "2026-02-25"), filed("8-K", "0001045810-26-000049", "2026-11-19"),
                    filed("8-K", "0009999999-26-000001", "2026-11-22", folder: "https://www.sec.gov/Archives/edgar/data/9999999/")]
        let latest = CompanyOverviewPreview.latestFilings(receipt(rows), listing: nvda)
        precondition(latest.map(\.accession) == ["0001045810-26-000050", "0001045810-26-000049", "0001045810-26-000040"],
                     "newest first, accession breaks a tie, another issuer's folder is never linked: \(latest.map(\.accession))")
        precondition(CompanyOverviewPreview.latestFilings(receipt(rows), listing: nvda, limit: 1).count == 1)
        precondition(CompanyOverviewPreview.latestFilings(receipt([], retrieved: NSNull()), listing: nvda).isEmpty, "unchecked filings stay hidden")
    }

    static func peers() throws {
        let nvda = SECListing(symbol: "NVDA", name: "NVIDIA CORP", cik: "0001045810", exchange: "Nasdaq")
        func assignment(_ cik: String) -> Row {
            ["code": "3674", "name": "Semiconductors & Related Devices", "checked_at": "2026-11-20T00:00:00Z",
             "source_url": "https://data.sec.gov/submissions/CIK\(cik).json"]
        }
        func candidate(_ symbol: String, _ name: String, _ cik: String) -> Row {
            ["listing": ["symbol": symbol, "name": name, "cik": cik, "exchange": "Nasdaq"], "assignment": assignment(cik)]
        }
        func decode(status: String = "available", candidates: [Row]) -> SECIndustryPeers {
            var object: Row = ["schema_version": "sec-industry-peers-v1", "status": status,
                               "listing": ["symbol": nvda.symbol, "name": nvda.name, "cik": nvda.cik, "exchange": nvda.exchange],
                               "classification_source_url": SECIndustryPeers.source.absoluteString, "candidates": candidates]
            object["classification"] = status == "available" ? assignment(nvda.cik) : NSNull()
            let peers = try! ResearchJSON.decoder.decode(SECIndustryPeers.self, from: JSONSerialization.data(withJSONObject: object))
            try! peers.validate(expected: nvda, now: now)
            return peers
        }
        let supported = [ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810"),
                         ResearchCompany(symbol: "AMD", name: "Advanced Micro Devices", cik: "0000002488"),
                         ResearchCompany(symbol: "TSM", name: "TSMC", cik: "0001046179"),
                         ResearchCompany(symbol: "AVGO", name: "Broadcom", cik: "0001730168")]
        let peers = decode(candidates: [
            candidate("AMD", "ADVANCED MICRO DEVICES INC", "0000002488"),   // supported: ticker and CIK match
            candidate("INTC", "INTEL CORP", "0000050863"),                  // not covered by Kea
            candidate("AVGO", "Another Issuer", "0000000777"),              // supported ticker, different issuer
            candidate("TSM", "TAIWAN SEMICONDUCTOR", "0001046179"),
        ])
        let rail = CompanyOverviewPreview.peers(peers, supported: supported, excluding: nvda)
        precondition(rail?.companies.map(\.symbol) == ["AMD", "TSM"], "only exact supported matches, SEC order kept: \(String(describing: rail))")
        precondition(rail?.industry == "Semiconductors & Related Devices" && rail?.code == "3674")
        precondition(CompanyOverviewPreview.peers(peers, supported: supported, excluding: nvda, limit: 1)?.companies.map(\.symbol) == ["AMD"])
        // Two supported entries with the same ticker and issuer is ambiguous, so neither is offered.
        let doubled = supported + [ResearchCompany(symbol: "AMD", name: "AMD duplicate", cik: "0000002488")]
        precondition(CompanyOverviewPreview.peers(peers, supported: doubled, excluding: nvda)?.companies.map(\.symbol) == ["TSM"])
        precondition(CompanyOverviewPreview.peers(decode(candidates: [candidate("INTC", "INTEL CORP", "0000050863")]),
                                                  supported: supported, excluding: nvda) == nil, "no supported peer, no rail")
        precondition(CompanyOverviewPreview.peers(decode(status: "unclassified", candidates: []), supported: supported, excluding: nvda) == nil)
    }
}
