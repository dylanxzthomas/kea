import Foundation

// Company Sources: which checked filings are shown for an issuer. Authored fictional values
// only (invented accession numbers); no network, model, credential or real filing.
@main struct CompanyRecentFilingsCheck {
    static func main() throws {
        var passed = 0
        func check(_ c: Bool, _ n: String) { precondition(c, "FAIL: \(n)"); passed += 1 }
        let now = ISO8601DateFormatter().date(from: "2026-11-22T18:00:00Z")!
        let registry = ResearchCompany.initial
        func company(_ symbol: String) -> ResearchCompany { registry.first { $0.symbol == symbol }! }
        func item(_ symbol: String, _ seq: String, form: String = "8-K", published: String, status: String = "filing_available") -> [String: Any] {
            let cik = company(symbol).cik, acc = "\(cik)-26-\(seq)", path = acc.replacingOccurrences(of: "-", with: "")
            return ["symbol": symbol, "event_id": "sec:\(cik):\(acc)", "form": form, "published_at": published,
                    "source_url": "https://www.sec.gov/Archives/edgar/data/\(Int(cik)!)/\(path)/\(acc)-index.htm",
                    "status": status, "version_id": NSNull()]
        }
        func watch(_ items: [[String: Any]], issuers: [[String: Any]], status: String = "active", scheduled: Any = NSNull()) throws -> OwnerFilingWatch {
            let object: [String: Any] = ["schema_version": "owner-filing-watch-v1", "last_checked_at": "2026-11-22T17:00:00Z", "next_check_at": scheduled,
                                         "status": status, "budget_status": NSNull(), "issuers": issuers, "items": items]
            let w = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: object))
            try w.validate(companies: registry, now: now)
            return w
        }
        func issuer(_ symbols: [String], checked: Any = "2026-11-22T17:00:00Z") -> [String: Any] {
            ["cik": company(symbols[0]).cik, "symbols": symbols, "state": "quiet", "checked_at": checked]
        }
        let nvda = [item("NVDA", "000004", form: "10-Q", published: "2026-11-20T21:00:00Z"),
                    item("NVDA", "000001", published: "2026-08-27T20:20:00Z"),
                    item("NVDA", "000003", published: "2026-11-19T21:20:00Z"),
                    item("NVDA", "000002", published: "2026-09-15"),
                    item("NVDA", "000009", published: "2026-03-01T21:00:00Z")]
        let alphabet = [item("GOOG", "000101", published: "2026-10-28T20:05:00Z")]
        let both = try watch(nvda + alphabet, issuers: [issuer(["NVDA"]), issuer(["GOOG"]), issuer(["AAPL"], checked: NSNull())])

        // Issuer match, publication order newest first, at most three.
        let shown = both.recentFilings(for: company("NVDA"), companies: registry, now: now)
        check(shown?.items.map { String($0.eventId.suffix(6)) } == ["000004", "000003", "000002"], "newest three for the issuer, in publication order")
        check(shown?.items.allSatisfy { $0.symbol == "NVDA" && $0.sourceUrl.contains("/data/1045810/") } == true, "only this issuer's filings and SEC links")
        check(shown?.checkedAt == "2026-11-22T17:00:00Z", "the issuer's own last-checked time")
        check(shown?.items.first?.form == "10-Q" && shown?.items.first?.publishedAt == "2026-11-20T21:00:00Z", "form and exact filing time are kept")
        check(both.recentFilings(for: company("NVDA"), companies: registry, now: now, limit: 1)?.items.count == 1, "the limit is honored")
        // A filing outside the recent window is left to the SEC index.
        check(shown?.items.contains { $0.eventId.hasSuffix("000009") } == false, "an old filing is not shown as recent")
        let onlyOld = try watch([item("NVDA", "000009", published: "2026-03-01T21:00:00Z")], issuers: [issuer(["NVDA"])])
        check(onlyOld.recentFilings(for: company("NVDA"), companies: registry, now: now) == nil, "only old filings: no section")

        // Same issuer, another registered share class: the same official filing. Another issuer: never.
        check(company("GOOGL").cik == company("GOOG").cik, "fixture: two registered share classes share one CIK")
        let classA = both.recentFilings(for: company("GOOGL"), companies: registry, now: now)
        check(classA?.items.map(\.eventId) == both.recentFilings(for: company("GOOG"), companies: registry, now: now)?.items.map(\.eventId) && classA?.items.count == 1,
              "a second share class opens the same issuer filing")
        check(classA?.items.allSatisfy { $0.eventId.hasPrefix("sec:\(company("GOOG").cik):") } == true, "the alias never shows another issuer")
        check(both.recentFilings(for: company("AAPL"), companies: registry, now: now) == nil, "a watched issuer with no filings: no section")
        check(both.recentFilings(for: company("TSM"), companies: registry, now: now) == nil, "an issuer the monitor does not watch: no section")

        // The company must be the registered symbol with that exact CIK.
        let wrongIssuer = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: company("AAPL").cik)
        check(both.recentFilings(for: wrongIssuer, companies: registry, now: now) == nil, "a symbol paired with another issuer's CIK shows nothing")
        let unregistered = ResearchCompany(symbol: "ZZZZ", name: "Unregistered", cik: company("NVDA").cik)
        check(both.recentFilings(for: unregistered, companies: registry, now: now) == nil, "an unregistered symbol shows nothing, even with a watched CIK")
        check(both.recentFilings(for: company("NVDA"), companies: registry.filter { $0.symbol != "NVDA" }, now: now) == nil, "a company missing from the current registry shows nothing")
        check(both.recentFilings(for: ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: ""), companies: registry, now: now) == nil, "no CIK: nothing")

        // Empty receipt, ties and date-only values.
        check(try watch([], issuers: [issuer(["NVDA"])]).recentFilings(for: company("NVDA"), companies: registry, now: now) == nil, "empty receipt: no section")
        let tied = try watch([item("NVDA", "000021", published: "2026-11-10"), item("NVDA", "000022", published: "2026-11-10")], issuers: [issuer(["NVDA"])])
        check(tied.recentFilings(for: company("NVDA"), companies: registry, now: now)?.items.map { String($0.eventId.suffix(6)) } == ["000022", "000021"], "equal dates order the same way every time")
        let priorFiling = [item("NVDA", "000023", published: "2026-11-10")]
        check(try watch(priorFiling, issuers: [issuer(["NVDA"], checked: NSNull())])
            .recentFilings(for: company("NVDA"), companies: registry, now: now) == nil, "an unchecked issuer has no section")
        check(try watch(priorFiling, issuers: [issuer(["NVDA"])], status: "check_failed")
            .recentFilings(for: company("NVDA"), companies: registry, now: now) == nil, "failed poll leaves the source index")
        check(try watch(priorFiling, issuers: [issuer(["NVDA"])], scheduled: "2026-11-22T17:55:00Z")
            .recentFilings(for: company("NVDA"), companies: registry, now: now) != nil, "the existing five-minute poll grace is honored")
        check(try watch(priorFiling, issuers: [issuer(["NVDA"])], scheduled: "2026-11-22T17:54:59Z")
            .recentFilings(for: company("NVDA"), companies: registry, now: now) == nil, "an overdue poll leaves the source index")

        print("Company recent filings checks: \(passed) passed. Authored values only.")

    }
}
