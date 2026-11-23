import Foundation

@main struct InvestorDigestCheck {
    static func main() throws {
        let today = "2026-11-23"
        precondition(InvestorDigest.publishedDay(today) == today)
        precondition(InvestorDigest.publishedDay("2026-11-23T01:00:00Z") == "2026-11-22")
        precondition(InvestorDigest.pickerDate(today).map(InvestorDigest.day) == today)
        let apple = ResearchCompany.initial.first { $0.symbol == "AAPL" }!
        let nvidia = ResearchCompany.initial.first { $0.symbol == "NVDA" }!
        let directory = [apple, nvidia]
        func item(_ c: ResearchCompany, _ suffix: String, _ kind: String?) -> [String: Any] {
            let accession = "\(c.cik)-26-\(suffix)"
            var row: [String: Any] = ["symbol": c.symbol, "event_id": "sec:\(c.cik):\(accession)", "form": "8-K", "published_at": "2026-11-19",
                                      "source_url": "https://www.sec.gov/Archives/edgar/data/\(Int(c.cik)!)/\(accession.replacingOccurrences(of: "-", with: ""))/index.htm",
                                      "status": "filing_available"]
            row["notice_kind"] = kind
            return row
        }
        let now = ISO8601DateFormatter().date(from: "2026-11-23T19:00:00Z")!
        let attention = item(nvidia, "000001", "earnings_release")
        let items = [item(apple, "000003", nil), item(nvidia, "000002", "director_or_officer_notice"), attention]
        var raw: [String: Any] = ["schema_version": "owner-filing-watch-v1", "last_checked_at": "2026-11-21T00:00:00Z", "status": "active",
                                  "issuers": directory.map { ["cik": $0.cik, "symbols": [$0.symbol], "state": "quiet"] as [String: Any] }, "items": items]
        func project(_ watched: [ResearchCompany]) throws -> InvestorDigest {
            let receipt = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: raw))
            return try InvestorDigest.from(receipt: receipt, directory: directory, watched: watched, now: now)
        }
        let result = try project(directory)
        let groups = result.groups(on: "2026-11-19")
        precondition(groups.count == 2 && groups.first?.company == nvidia && groups[0].entries.map(\.title) == ["Earnings release", "Director or officer notice"])
        precondition(result.earlier(than: today) == "2026-11-19" && result.earlier(than: "2026-11-19") == nil)
        let scope = PortfolioDigestScope(name: "Long-term", symbols: ["AAPL", "UNSUPPORTED"], isSample: false)
        precondition(scope.companies(in: directory) == [apple])
        precondition(PortfolioDigestScope(name: "Empty", symbols: [], isSample: false).companies(in: directory).isEmpty)
        let newsURL = URL(string: "https://www.apple.com/au/newsroom/2026/11/example/")!
        let newsSource = IssuerHeadlineReceipt.Source(symbol: "AAPL", publisher: "Apple Newsroom Australia",
                                                     feedUrl: "https://www.apple.com/au/newsroom/rss-feed.rss",
                                                     status: .available, retrievedAt: "2026-11-20T02:00:00Z")
        let receipt = IssuerHeadlineReceipt(schemaVersion: "issuer-news-v1", sources: [newsSource],
                                            items: [.init(symbol: "AAPL", publisher: "Apple Newsroom Australia", title: "Example issuer release",
                                                          url: newsURL, timestamp: "2026-11-20T01:30:00Z", timestampKind: .published)])
        try receipt.validate(requested: ["AAPL"], now: now)
        let held = scope.companies(in: directory)
        let scoped = try project(held).addingHeadlines(receipt, watched: held, directory: directory)
        precondition(scoped.groups(on: "2026-11-19").count == 1 && scoped.entries.count == 2)
        precondition(scoped.entries.allSatisfy { $0.company.symbol == "AAPL" })
        precondition(scoped.entries.contains { $0.id == "news:\(newsURL.absoluteString)" && $0.source == newsURL && $0.filing == nil })
        precondition(InvestorDigest(entries: []).addingHeadlines(receipt, watched: [nvidia], directory: directory).entries.isEmpty)
        let filtered = try project([apple])
        precondition(filtered.entries.count == 1 && filtered.entries.first?.company == apple)
        let batch = PortfolioFilingLookup.batches(ResearchCompany.initial)
        precondition(batch.allSatisfy { $0.count <= 5 } && batch.flatMap { $0 }.count == Set(ResearchCompany.initial.map(\.cik)).count)
        let otherClass = ResearchCompany(symbol: "APPL.B", name: "Example class", cik: apple.cik)
        precondition(PortfolioFilingLookup.batches([otherClass, apple]).flatMap { $0 }.count == 1)
        // Watchlist digest uses the same projection as holdings while preserving the actual selected listing.
        let withAlias = directory + [otherClass]
        let selectedAlias = InvestorDigest(entries: []).addingHeadlines(receipt, watched: [otherClass], directory: withAlias)
        precondition(selectedAlias.entries.map(\.company) == [otherClass])
        precondition(selectedAlias.entries.first?.detail == "Apple Newsroom Australia · Published")
        let bothClasses = selectedAlias.addingHeadlines(receipt, watched: [apple, otherClass], directory: withAlias)
        precondition(bothClasses.entries.count == 1 && bothClasses.groups(on: "2026-11-19").count == 1)
        let invalidIssuer = ResearchCompany(symbol: otherClass.symbol, name: otherClass.name, cik: "0000000123")
        precondition(InvestorDigest.publisherListings(watched: [invalidIssuer], directory: withAlias).isEmpty)
        precondition(InvestorDigest.publisherListings(watched: [otherClass], directory: directory).isEmpty)
        precondition(InvestorDigest.publisherListings(watched: [], directory: directory).isEmpty)
        let watchlist = try project(directory).addingHeadlines(receipt, watched: directory, directory: directory)
        precondition(watchlist.entries.filter { $0.filing != nil }.map(\.id) == result.entries.map(\.id))
        precondition(watchlist.entries.filter { $0.filing != nil }.map(\.source) == result.entries.map(\.source))
        precondition(watchlist.groups(on: "2026-11-19").first?.entries.first?.title == "Earnings release")
        let offlinePublisher = try project(directory).addingHeadlines(nil, watched: directory, directory: directory)
        precondition(offlinePublisher.entries.map(\.id) == result.entries.map(\.id))
        let exactPreferred = InvestorDigest(entries: []).addingHeadlines(receipt, watched: [otherClass, apple], directory: withAlias)
        precondition(exactPreferred.entries.map(\.company) == [apple])

        func checkReceipt(_ primary: String) throws -> OwnerFilingCheckReceipt {
            let row = item(apple, "000003", nil)
            let id = row["event_id"] as! String
            let at = "2026-11-19T12:00:00Z"
            let issuer: [String: Any] = [
                "company_cik": apple.cik, "symbols": [apple.symbol], "status": "unseen", "attempt_started_at": at,
                "attempt_completed_at": at, "metadata_retrieved_at": at, "acquisition": "cached_snapshot", "source_checked_at": NSNull(),
                "cached_retrieved_at": at, "items": [["filing_id": id, "form": "8-K", "published_at": "2026-11-19", "primary_url": primary]],
                "current_filing_ids": [id], "has_more": false, "error_code": NSNull()
            ]
            let json: [String: Any] = [
                "schema": "sec-disclosure-check-v1", "scope": "at_most_100_supported_recent_filings_per_issuer", "results": [issuer],
                "next_baseline": ["schema": "sec-disclosure-baseline-v1", "issuers": [apple.cik: [id]]],
                "permissions": ["basis": "Authored example", "model_use": false, "excerpt_display": false, "derivative_display": false],
                "warnings": ["Bounded filing metadata"]
            ]
            return try ResearchJSON.decoder.decode(OwnerFilingCheckReceipt.self, from: JSONSerialization.data(withJSONObject: json))
        }
        var lookup = PortfolioFilingLookup()
        let source = item(apple, "000003", nil)["source_url"] as! String
        let recent = try checkReceipt(source)
        try lookup.accept(recent, requested: [apple.symbol], directory: directory, held: [apple], now: now)
        precondition(lookup.combined(with: filtered, held: [apple]).entries.count == filtered.entries.count)
        let manualOnly = lookup.combined(with: .init(entries: []), held: [apple])
        precondition(manualOnly.entries.count == 1 && manualOnly.entries[0].filing == nil && manualOnly.entries[0].source?.absoluteString == source)
        precondition(lookup.combined(with: .init(entries: []), held: [nvidia]).entries.isEmpty)
        lookup.recordFailure(apple)
        precondition(lookup.issuers[apple.cik]?.failed == true && lookup.issuers[apple.cik]?.entries.count == 1)
        do { try lookup.accept(recent, requested: [apple.symbol], directory: directory, held: [nvidia], now: now); preconditionFailure("Accepted non-held issuer") }
        catch OwnerFilingCheckError.invalidSelection {}
        do { try lookup.accept(checkReceipt("https://example.com/file"), requested: [apple.symbol], directory: directory, held: [apple], now: now); preconditionFailure("Accepted incorrect document") }
        catch OwnerFilingCheckError.invalidReceipt {}
        raw["items"] = [attention, attention]
        do { _ = try project(directory); preconditionFailure("Duplicate accession accepted") }
        catch OwnerResearchError.invalidResponse { }
        var invalid = attention
        invalid["source_url"] = "https://www.example.com/unverified"
        raw["items"] = [invalid]
        do { _ = try project(directory); preconditionFailure("Unverified destination accepted") }
        catch OwnerResearchError.invalidResponse { }
        let samples = ResearchSamples.feed(symbols: ["NVDA", "AAPL"], companies: directory)
        let sample = InvestorDigest.sample(briefs: samples + samples, watched: [nvidia])
        precondition(sample.entries.count == 3 && sample.days.count == 3 && sample.entries.allSatisfy { $0.filing == nil && $0.source == nil && $0.company == nvidia })
        print("Digest checks passed for filing day, ranking, issuer selection, sample routes, date gaps and source identity.")
    }
}
