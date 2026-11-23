import Foundation

/// Offline check for the company filing browser model and its session-bound state.
/// Synthetic SEC-shaped metadata only: no network, provider, app data or model call.
@main struct CompanyFilingBrowserCheck {
    static let tsm = ResearchCompany(symbol: "TSM", name: "Taiwan Semiconductor Manufacturing Company Limited", cik: "0001046179")
    static let ant = ResearchCompany(symbol: "ANT", name: "Anthropic, PBC", cik: "0002130357")
    static let goog = ResearchCompany(symbol: "GOOG", name: "Alphabet Inc.", cik: "0001652044")
    static let googl = ResearchCompany(symbol: "GOOGL", name: "Alphabet Inc.", cik: "0001652044")
    static let registry = [tsm, ant, goog, googl]
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T12:00:00Z")!

    static func url(_ cik: String, _ accession: String, _ file: String) -> String {
        "https://www.sec.gov/Archives/edgar/data/\(UInt64(cik)!)/\(accession.replacingOccurrences(of: "-", with: ""))/\(file)"
    }

    static func item(_ symbol: String, _ cik: String, _ accession: String, _ form: String, _ published: String,
                     file: String = "doc.htm", source: String? = nil, notice: String? = nil) -> [String: Any] {
        var value: [String: Any] = ["symbol": symbol, "eventId": "sec:\(cik):\(accession)", "form": form, "publishedAt": published,
                                    "sourceUrl": source ?? url(cik, accession, file), "status": "filing_available"]
        if let notice { value["noticeKind"] = notice }
        return value
    }

    static func watch(_ items: [[String: Any]], issuers: [[String: Any]]) -> OwnerFilingWatch {
        let json: [String: Any] = ["schemaVersion": "owner-filing-watch-v1", "lastCheckedAt": "2026-11-23T11:00:00Z",
                                   "nextCheckAt": "2026-11-23T13:00:00Z", "status": "active", "issuers": issuers, "items": items]
        return try! JSONDecoder().decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: json))
    }

    static func issuer(_ cik: String, _ symbols: [String]) -> [String: Any] {
        ["cik": cik, "symbols": symbols, "state": "quiet", "checkedAt": "2026-11-23T11:00:00Z"]
    }

    static func receipt(cik: String, symbols: [String], items: [(String, String, String, String)], hasMore: Bool = false,
                        failed: Bool = false) -> OwnerFilingCheckReceipt {
        let descriptors = items.map { accession, form, published, file in
            ["filingId": "sec:\(cik):\(accession)", "form": form, "publishedAt": published, "primaryUrl": url(cik, accession, file)]
        }
        let null = NSNull()
        let result: [String: Any] = failed ? [
            "companyCik": cik, "symbols": symbols, "status": "failed", "attemptStartedAt": "2026-11-23T11:59:00Z",
            "attemptCompletedAt": "2026-11-23T11:59:30Z", "metadataRetrievedAt": null, "acquisition": "unavailable",
            "sourceCheckedAt": null, "cachedRetrievedAt": null, "items": [], "currentFilingIds": [], "hasMore": null,
            "errorCode": "check_deadline_exceeded"] : [
            "companyCik": cik, "symbols": symbols, "status": "unseen", "attemptStartedAt": "2026-11-23T11:59:00Z",
            "attemptCompletedAt": "2026-11-23T11:59:30Z", "metadataRetrievedAt": "2026-11-23T11:59:20Z", "acquisition": "network",
            "sourceCheckedAt": "2026-11-23T11:59:20Z", "cachedRetrievedAt": null, "items": descriptors,
            "currentFilingIds": descriptors.map { $0["filingId"]! }, "hasMore": hasMore, "errorCode": null]
        let json: [String: Any] = ["schema": "sec-disclosure-check-v1", "scope": "at_most_100_supported_recent_filings_per_issuer",
                                   "results": [result],
                                   "nextBaseline": ["schema": "sec-disclosure-baseline-v1", "issuers": [cik: failed ? [] : descriptors.map { $0["filingId"]! }]],
                                   "permissions": ["basis": "SEC public metadata", "modelUse": false, "excerptDisplay": false, "derivativeDisplay": false],
                                   "warnings": ["Metadata only."]]
        return try! JSONDecoder().decode(OwnerFilingCheckReceipt.self, from: JSONSerialization.data(withJSONObject: json))
    }

    static func main() {
        let tsmCIK = tsm.cik, antCIK = ant.cik, googCIK = goog.cik
        // TSM: many 6-Ks, one 20-F, plus a foreign-issuer item for another company in the same receipt.
        let monitor = watch([
            item("TSM", tsmCIK, "0001046179-26-000041", "6-K", "2026-11-10", file: "tsm-revenue20261110.htm"),
            item("TSM", tsmCIK, "0001046179-26-000040", "6-K", "2026-10-16"),
            item("TSM", tsmCIK, "0001046179-26-000039", "6-K", "2026-10-16"),
            item("TSM", tsmCIK, "0001046179-26-000012", "20-F", "2026-04-17", file: "tsm-20251231x20f.htm"),
            // Identity mismatch: TSM ticker with another issuer's accession prefix is ignored.
            item("TSM", antCIK, "0002130357-26-000005", "6-K", "2026-11-01"),
            // Archive mismatch: a document outside the TSM folder for this accession is ignored.
            item("TSM", tsmCIK, "0001046179-26-000030", "6-K", "2026-09-10",
                 source: url(tsmCIK, "0001046179-26-000029", "doc.htm")),
            // Future-dated and unsupported forms are ignored.
            item("TSM", tsmCIK, "0001046179-26-000050", "6-K", "2026-12-01"),
            item("TSM", tsmCIK, "0001046179-26-000051", "SC 13G", "2026-11-02"),
            // Anthropic prospectus forms.
            item("ANT", antCIK, "0002130357-26-000009", "424B4", "2026-10-02", file: "ant-424b4.htm"),
            item("ANT", antCIK, "0002130357-26-000008", "FWP", "2026-09-29"),
            item("ANT", antCIK, "0002130357-26-000004", "S-1/A", "2026-09-20"),
            item("ANT", antCIK, "0002130357-26-000001", "S-1", "2026-08-15"),
            item("ANT", antCIK, "0002130357-26-000010", "8-A12B", "2026-10-01"),
            item("ANT", antCIK, "0002130357-26-000011", "8-K", "2026-11-05", notice: "earnings_release"),
            // Alphabet: one issuer, two tickers.
            item("GOOGL", googCIK, "0001652044-26-000090", "10-Q", "2026-10-29"),
        ], issuers: [issuer(tsmCIK, ["TSM"]), issuer(antCIK, ["ANT"]), issuer(googCIK, ["GOOG", "GOOGL"])])

        // MARK: TSM 6-K filtering, ordering and source URLs
        guard let tsmIndex = CompanyFilingIndex.build(company: tsm, companies: registry, watch: monitor, check: nil, now: now) else {
            preconditionFailure("TSM index")
        }
        precondition(tsmIndex.entries.map(\.accession) == ["0001046179-26-000041", "0001046179-26-000040", "0001046179-26-000039", "0001046179-26-000012"],
                     "newest first, accession breaks the same-day tie; mismatched, future and unsupported records excluded")
        precondition(tsmIndex.count(.current) == 3 && tsmIndex.count(.annual) == 1 && tsmIndex.count(.offerings) == 0)
        precondition(tsmIndex.filtered(.current).allSatisfy { $0.form == "6-K" && $0.kind == "Foreign issuer report" })
        precondition(tsmIndex.filtered(.annual).first?.title == "Annual report · Form 20-F")
        precondition(tsmIndex.filtered(.current, order: .oldest).map(\.accession).first == "0001046179-26-000039")
        precondition(tsmIndex.forms(in: .all) == ["6-K", "20-F"], "most frequent form first")
        let newest = tsmIndex.entries[0]
        precondition(newest.id == "sec:0001046179:0001046179-26-000041")
        precondition(newest.document.absoluteString == "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000041/tsm-revenue20261110.htm")
        precondition(newest.index.absoluteString == "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000041/0001046179-26-000041-index.htm")
        precondition(tsmIndex.monitorCheckedAt == "2026-11-23T11:00:00Z" && tsmIndex.withheld == 0)

        // MARK: Anthropic prospectus forms
        guard let antIndex = CompanyFilingIndex.build(company: ant, companies: registry, watch: monitor, check: nil, now: now) else {
            preconditionFailure("ANT index")
        }
        precondition(antIndex.count(.offerings) == 5 && antIndex.count(.current) == 1)
        precondition(Set(antIndex.forms(in: .offerings)) == ["424B4", "FWP", "S-1/A", "S-1", "8-A12B"])
        precondition(antIndex.filtered(.offerings, form: "424B4").map(\.title) == ["Final prospectus · Form 424B4"])
        precondition(antIndex.filtered(.offerings, form: "S-1").count == 1 && antIndex.filtered(.quarterly).isEmpty)
        precondition(antIndex.filtered(.current).first?.kind == "Earnings release")

        // MARK: Ambiguous identities
        // A second share class of the same issuer gets the issuer's filings.
        precondition(CompanyFilingIndex.build(company: goog, companies: registry, watch: monitor, check: nil, now: now)?.entries.count == 1)
        // Wrong CIK for a ticker, a duplicated ticker in the registry, or an unregistered company: no index.
        precondition(CompanyFilingIndex.build(company: .init(symbol: "TSM", name: "Other", cik: antCIK), companies: registry,
                                              watch: monitor, check: nil, now: now) == nil)
        let duplicated = registry + [.init(symbol: "TSM", name: "Impostor", cik: "0000000001")]
        precondition(CompanyFilingIndex.build(company: tsm, companies: duplicated, watch: monitor, check: nil, now: now) == nil)
        precondition(CompanyFilingIndex.build(company: tsm, companies: [ant], watch: monitor, check: nil, now: now) == nil)
        precondition(CompanyFilingIndex.build(company: .init(symbol: "X", name: "No issuer", cik: ""), companies: registry,
                                              watch: monitor, check: nil, now: now) == nil)
        // A watched issuer that doesn't list this ticker contributes nothing.
        let wrongIssuer = watch([item("TSM", tsmCIK, "0001046179-26-000041", "6-K", "2026-11-10")], issuers: [issuer(tsmCIK, ["TSMX"])])
        precondition(CompanyFilingIndex.build(company: tsm, companies: registry, watch: wrongIssuer, check: nil, now: now)?.entries.isEmpty == true)

        // MARK: Canonical deduplication with an explicit check
        let check = receipt(cik: tsmCIK, symbols: ["TSM"], items: [
            ("0001046179-26-000042", "6-K", "2026-11-20", "new.htm"),            // new since the monitor
            ("0001046179-26-000041", "6-K", "2026-11-10", "primary.htm"),        // same filing: one entry, primary document
            ("0001046179-26-000040", "20-F", "2026-10-16", "doc.htm"),           // disagrees on form: withheld
            ("0001046179-26-000039", "6-K", "2026-10-17", "doc.htm"),            // disagrees on date: withheld
        ], hasMore: true)
        guard let merged = CompanyFilingIndex.build(company: tsm, companies: registry, watch: monitor, check: check, now: now) else {
            preconditionFailure("merged index")
        }
        precondition(merged.entries.map(\.accession) == ["0001046179-26-000042", "0001046179-26-000041", "0001046179-26-000012"])
        precondition(Set(merged.entries.map(\.id)).count == merged.entries.count, "one entry per canonical filing")
        precondition(merged.entries[1].document.lastPathComponent == "primary.htm", "the check's primary document is preferred")
        precondition(merged.withheld == 2 && merged.checkHasMore && merged.checkRetrievedAt == "2026-11-23T11:59:20Z")
        // A check for another issuer, or a failed check, adds nothing.
        let other = receipt(cik: antCIK, symbols: ["ANT"], items: [("0002130357-26-000020", "424B4", "2026-11-20", "x.htm")])
        precondition(CompanyFilingIndex.build(company: tsm, companies: registry, watch: monitor, check: other, now: now)?.entries.count == 4)
        let failed = receipt(cik: tsmCIK, symbols: ["TSM"], items: [], failed: true)
        precondition(CompanyFilingIndex.build(company: tsm, companies: registry, watch: monitor, check: failed, now: now)?.entries.count == 4)

        // MARK: Source URL rules
        let accession = "0001046179-26-000041"
        precondition(CompanyFilingIndex.documentURL(url(tsmCIK, accession, "a.htm"), issuer: 1046179, accession: accession) != nil)
        for bad in ["http://www.sec.gov/Archives/edgar/data/1046179/000104617926000041/a.htm",
                    "https://sec.gov.example.com/Archives/edgar/data/1046179/000104617926000041/a.htm",
                    "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000041/a.htm?x=1",
                    "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000041/../b.htm",
                    "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000041/sub/a.htm",
                    "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000041/",
                    "https://www.sec.gov/Archives/edgar/data/2130357/000104617926000041/a.htm",
                    "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000040/a.htm"] {
            precondition(CompanyFilingIndex.documentURL(bad, issuer: 1046179, accession: accession) == nil, bad)
        }

        // MARK: Session-bound state and stale connections
        let sessionA = UUID(), sessionB = UUID()
        let keyA = CompanyFilingBrowserState.Key(session: sessionA, symbol: "TSM", cik: tsmCIK)
        let keyB = CompanyFilingBrowserState.Key(session: sessionB, symbol: "TSM", cik: tsmCIK)
        let keyANT = CompanyFilingBrowserState.Key(session: sessionA, symbol: "ANT", cik: antCIK)
        var state = CompanyFilingBrowserState()
        state.reset(to: keyA)
        precondition(state.apply(watch: .some(monitor), for: keyA, company: tsm, companies: registry, now: now))
        precondition(state.visible(for: keyA)?.entries.count == 4)
        // A transient failure keeps the last verified list and explains itself.
        precondition(state.fail("Temporary", for: keyA))
        precondition(state.visible(for: keyA)?.entries.count == 4 && state.failure == "Temporary")
        // An explicit check merges with the retained monitor list and clears the failure.
        precondition(state.apply(check: check, for: keyA, company: tsm, companies: registry, now: now))
        precondition(state.visible(for: keyA)?.entries.count == 3 && state.failure == nil)
        // Another session or company never sees it, and a late result from the old key is discarded.
        precondition(state.visible(for: keyB) == nil && state.visible(for: nil) == nil)
        state.reset(to: keyB)
        precondition(state.index == nil && state.watch == nil && state.check == nil && state.failure == nil)
        precondition(!state.apply(watch: .some(monitor), for: keyA, company: tsm, companies: registry, now: now), "stale session result")
        precondition(!state.fail("Old", for: keyA) && state.failure == nil)
        precondition(state.visible(for: keyB) == nil)
        // A result whose company doesn't match its key is refused.
        precondition(!state.apply(watch: .some(monitor), for: keyB, company: ant, companies: registry, now: now))
        state.reset(to: keyANT)
        precondition(state.apply(watch: .some(monitor), for: keyANT, company: ant, companies: registry, now: now))
        precondition(state.visible(for: keyANT)?.symbol == "ANT" && state.visible(for: keyA) == nil)
        // Disconnecting (no key) clears the list.
        state.reset(to: nil)
        precondition(state.index == nil && state.visible(for: keyANT) == nil)
        // Same key again keeps state (refreshing the same view doesn't drop the list).
        state.reset(to: keyA)
        state.apply(watch: .some(monitor), for: keyA, company: tsm, companies: registry, now: now)
        state.reset(to: keyA)
        precondition(state.visible(for: keyA)?.entries.count == 4)

        // MARK: CLAUDE-74 local search
        typealias Q = CompanyFilingIndex.Query
        // Accession: formatted, compact, inside a filing ID or an archive URL, with spaces around it.
        precondition(CompanyFilingIndex.parse("0001046179-26-000041") == Q.accession("0001046179-26-000041"))
        precondition(CompanyFilingIndex.parse(" 000104617926000041 ") == Q.accession("0001046179-26-000041"))
        precondition(CompanyFilingIndex.parse("sec:0001046179:0001046179-26-000041") == Q.accession("0001046179-26-000041"))
        precondition(CompanyFilingIndex.parse("https://www.sec.gov/Archives/edgar/data/1046179/000104617926000041/tsm-revenue20261110.htm")
                     == Q.accession("0001046179-26-000041"))
        precondition(CompanyFilingIndex.parse("00010461792600004") != Q.accession("0001046179-26-000041"), "17 digits isn't an accession")
        // Dates, months and years against the filing date; invalid ones fall back to words.
        precondition(CompanyFilingIndex.parse("2026-10-16") == Q.filed("2026-10-16") && CompanyFilingIndex.parse("2026-10") == Q.filed("2026-10")
                     && CompanyFilingIndex.parse("2026") == Q.filed("2026"))
        precondition(CompanyFilingIndex.parse("2026-02-30") == Q.words(["2026", "02", "30"]) && CompanyFilingIndex.parse("2026-13") == Q.words(["2026", "13"]))
        precondition(CompanyFilingIndex.parse("   ") == Q.empty && CompanyFilingIndex.parse("—") == Q.empty)

        // Exact accession opens exactly one filing, with its original document and index.
        let exact = merged.search("000104617926000041", category: .all)
        precondition(exact.count == 1 && exact[0].id == "sec:0001046179:0001046179-26-000041")
        precondition(exact[0].document.lastPathComponent == "primary.htm" && exact[0].index.lastPathComponent == "0001046179-26-000041-index.htm")
        precondition(merged.search("0001046179-26-000040", category: .all).isEmpty, "a withheld (conflicting) filing is never searchable")
        precondition(merged.search("0002130357-26-000009", category: .all).isEmpty, "another issuer's accession never matches here")
        // Dates.
        precondition(tsmIndex.search("2026-10-16", category: .all).map(\.accession) == ["0001046179-26-000040", "0001046179-26-000039"])
        precondition(tsmIndex.search("2026-04", category: .all).map(\.form) == ["20-F"] && tsmIndex.search("2026", category: .all).count == 4)
        precondition(tsmIndex.search("2025", category: .all).isEmpty)
        precondition(tsmIndex.search("2026-10", category: .all).map(\.accession) == ["0001046179-26-000040", "0001046179-26-000039"],
                     "a month matches the filing date's month, not a day of 10 (2026-11-10)")
        // Form and notice words: hyphenated, compact, case- and accent-insensitive, combined words.
        precondition(tsmIndex.search("6-K", category: .all).count == 3 && tsmIndex.search("6k", category: .all).count == 3)
        precondition(tsmIndex.search("20-f", category: .all).map(\.form) == ["20-F"] && tsmIndex.search("annual", category: .all).count == 1)
        precondition(tsmIndex.search("foreign issuer", category: .all).count == 3 && tsmIndex.search("Fóreign", category: .all).count == 3)
        precondition(antIndex.search("424b4", category: .all).map(\.title) == ["Final prospectus · Form 424B4"])
        precondition(antIndex.search("prospectus", category: .all).map(\.form).sorted() == ["424B4", "FWP"])
        precondition(antIndex.search("S-1", category: .all).map(\.form).sorted() == ["S-1", "S-1/A"] && antIndex.search("s1a", category: .all).map(\.form) == ["S-1/A"])
        precondition(antIndex.search("earnings", category: .all).map(\.form) == ["8-K"] && antIndex.search("earnings release", category: .all).count == 1)
        precondition(antIndex.search("quarterly", category: .all).isEmpty)
        // Works with the existing category, form and order filters.
        precondition(antIndex.search("prospectus", category: .current).isEmpty && antIndex.search("prospectus", category: .offerings).count == 2)
        precondition(antIndex.search("prospectus", category: .offerings, form: "FWP").map(\.form) == ["FWP"])
        precondition(tsmIndex.search("6-K", category: .current, order: .oldest).map(\.accession).first == "0001046179-26-000039")
        // An empty query is the unsearched list.
        precondition(tsmIndex.search("", category: .current) == tsmIndex.filtered(.current))

        print("Company filing browser: TSM 6-K and Anthropic prospectus filters, ordering, exact ticker/issuer identity, canonical deduplication with withheld conflicts, SEC archive URL rules, session-bound stale-result handling and local accession, date and form search passed.")
    }
}
