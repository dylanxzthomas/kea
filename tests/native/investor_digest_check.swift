import Foundation

@main struct InvestorDigestCheck {
    static func main() throws {
        let today = "2026-11-23"
        verifyLinkedPosition()
        try verifyQuarterStatement()
        try verifyCurrentReport()
        try verifyEquityPlacement()
        try verifyLeadershipChange()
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
        let separateDate = InvestorDigest.Entry(id: "earlier-aapl", day: "2026-10-30", company: apple,
                                                title: "Earlier release", detail: nil, priority: 0, filing: nil, source: result.entries.last?.source)
        let timeline = InvestorDigest(entries: result.entries + [separateDate])
        let appleOnly = timeline.focused(on: apple.cik)
        precondition(appleOnly.days == ["2026-11-19", "2026-10-30"] && appleOnly.earlier(than: "2026-11-19") == "2026-10-30")
        precondition(timeline.focused(on: nvidia.cik).days == ["2026-11-19"])
        precondition(timeline.focused(on: nil).entries.map(\.id) == timeline.entries.map(\.id))
        precondition(timeline.focused(on: "0000000999").groups(on: "2026-11-19").isEmpty)
        let appleBriefing = DigestBriefingScript.make(groups: appleOnly.groups(on: "2026-11-19"), day: "2026-11-19",
                                                     scope: apple.displayName, isSample: false)!
        precondition(!appleBriefing.segments.contains { $0.speech.contains("NVIDIA") })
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
        precondition(InvestorDigest.companyChoices([nvidia, apple, otherClass]) == [apple, nvidia])
        let otherIssuer = ResearchCompany(symbol: apple.symbol, name: "Alternate issuer", cik: "0000000999")
        precondition(InvestorDigest.companyChoices([otherIssuer, apple]).count == 2)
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
        try reportedFigureChecks()
        try checkTransaction()
        print("Digest checks passed for filing day, ranking, issuer selection, sample routes, date gaps, source identity, reported figures and the spoken briefing script.")
    }

    private static func verifyLinkedPosition() {
        let session = UUID()
        let day = "2026-11-26T21:00:00Z"
        func lot(_ ticker: String, _ quantity: String, venue: String = "XNAS", currency: String = "USD") -> BrokeragePortfolioReceipt.Position {
            .init(id: "share-class", kind: .stock, ticker: ticker, name: ticker, exchange: venue, quantity: quantity,
                  averageCost: nil, currency: currency)
        }
        func account(_ id: String, _ positions: [BrokeragePortfolioReceipt.Position]?,
                     connection: BrokeragePortfolioReceipt.Account.ConnectionStatus? = nil) -> BrokeragePortfolioReceipt.Account {
            .init(id: id, name: "Same label", positionsAsOf: positions == nil ? nil : day, cashAsOf: nil, positions: positions, cash: nil,
                  unsupportedPositions: 0, connectionStatus: connection)
        }
        func receipt(_ accounts: [BrokeragePortfolioReceipt.Account]) -> BrokeragePortfolioReceipt {
            .init(schemaVersion: "brokerage-portfolio-v1", status: .available, source: "SnapTrade", retrievedAt: day, accounts: accounts)
        }
        let original = lot("GOOG", "2")
        let other = account("another", [original])
        let reference = PortfolioDigestScope.LinkedPosition(session: session, accountID: "chosen", position: original)
        precondition(reference.scopeID != PortfolioDigestScope.LinkedPosition(session: session, accountID: other.id, position: original).scopeID)
        var previous = LinkedPortfolioLastReported()
        previous.update([other, account("chosen", [original])])
        if case .verified(let display, let position, let retained) = reference.read(receipt([other, account("chosen", nil)]),
                                                                                         previous: previous, session: session) {
            precondition(retained && display.id == "chosen" && display.positionsAsOf == day && position.quantity == "2")
        } else { preconditionFailure("A partial account read can retain its exact dated position") }
        if case .verified(let display, let position, let retained) = reference.read(receipt([other, account("chosen", [lot("GOOG", "5", venue: "XNGS")])]),
                                                                                         previous: previous, session: session) {
            precondition(!retained && display.id == "chosen" && position.quantity == "5")
        } else { preconditionFailure("A confirmed snapshot can update quantity on an equivalent Nasdaq venue") }
        for accounts: [BrokeragePortfolioReceipt.Account] in [[other], [other, account("chosen", [])],
             [account("chosen", [lot("GOOGL", "5")])], [account("chosen", [lot("GOOG", "5", venue: "XNYS")])],
             [account("chosen", [lot("GOOG", "5", currency: "CAD")])], [account("chosen", [lot("GOOG", "0")])]] {
            if case .removed = reference.read(receipt(accounts), previous: previous, session: session) { continue }
            preconditionFailure("An authoritative removal never borrows another account or share class")
        }
        guard case .unavailable = reference.read(receipt([account("chosen", nil, connection: .needsReconnect)]), previous: previous, session: session),
              case .unavailable = reference.read(receipt([account("chosen", [original])]), previous: previous, session: UUID()),
              case .unavailable = reference.read(nil, previous: previous, session: session) else {
            preconditionFailure("Unconfirmed connection data cannot reveal the original route's private position")
        }
    }

    static func verifyCurrentReport() throws {
        let company = ResearchCompany.initial.first { $0.symbol == "GOOG" }!
        let timestamp = "2026-11-18T20:30:00Z"
        let now = ISO8601DateFormatter().date(from: timestamp)!
        let url = "https://www.sec.gov/Archives/edgar/data/1652044/000165204426000002/primary.htm"
        var fact = ["schema_version": "sec-current-report-facts-v1", "kind": "debt_offering_closed", "source_url": url,
                    "source_sha256": String(repeating: "a", count: 64), "retrieved_at": timestamp, "currency": "CAD",
                    "amount": "2500000000.0", "activity_date": "2026-11-18"]
        var item: [String: Any] = ["symbol": company.symbol, "event_id": "sec:0001652044:0001652044-26-000002",
                                    "form": "8-K", "published_at": "2026-11-18", "source_url": url, "status": "filing_available"]
        func decode() throws -> OwnerFilingWatch {
            item["reported_current_event"] = fact
            let receipt: [String: Any] = ["schema_version": "owner-filing-watch-v1", "status": "active", "last_checked_at": timestamp,
                         "issuers": [["cik": company.cik, "symbols": [company.symbol], "state": "quiet"]], "items": [item]]
            return try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: receipt))
        }
        let receipt = try decode()
        let digest = try InvestorDigest.from(receipt: receipt, directory: [company], watched: [company], now: now,
                                             locale: Locale(identifier: "en_US"))
        precondition(digest.entries.count == 1 && digest.entries[0].title == "Canadian-dollar debt offering")
        precondition(digest.entries[0].detail?.contains("CAD 2.5B") == true && digest.entries[0].source?.absoluteString == url)
        let script = DigestBriefingScript.make(groups: digest.groups(on: "2026-11-18"), day: "2026-11-18", scope: "Portfolio",
                                              isSample: false, locale: Locale(identifier: "en_US"), now: now)
        precondition(script?.segments.contains { $0.text.contains("CAD 2.5B") && $0.source?.absoluteString == url } == true)
        precondition(receipt.lead(now: now)?.eventId == receipt.items[0].id)
        fact["source_url"] = url.replacingOccurrences(of: "primary", with: "different")
        let mismatched = try decode()
        precondition(mismatched.items[0].verifiedCurrentEvent(now: now) == nil)
        let fallback = try InvestorDigest.from(receipt: mismatched, directory: [company], watched: [company], now: now)
        precondition(fallback.entries[0].source?.absoluteString == url && fallback.entries[0].title == "Form 8-K")
    }

    private static func verifyEquityPlacement() throws {
        let company = ResearchCompany.initial.first { $0.symbol == "ANT" }!
        let date = "2026-11-25"
        let stamp = "2026-11-27T17:00:00Z"
        let now = ISO8601DateFormatter().date(from: stamp)!
        let url = "https://www.sec.gov/Archives/edgar/data/2130357/000162828026099999/ant-20261119.htm"
        var terms = ["private_shares": "200000000", "price_per_share": "75.00", "public_shares": "81000000",
                     "issuer_public_shares": "75000000", "seller_public_shares": "6000000", "combined_gross": "21100000000"]
        func decode() throws -> OwnerFilingWatch {
            let figures: [String: Any] = ["schema_version": "sec-current-report-facts-v1", "kind": "ipo_private_placement_closed",
                "currency": "USD", "source_url": url, "source_sha256": String(repeating: "a", count: 64),
                "retrieved_at": stamp, "activity_date": "2026-11-20", "amount": "15000000000", "equity_placement": terms]
            let event: [String: Any] = ["symbol": company.symbol, "event_id": "sec:0002130357:0001628280-26-099999",
                "form": "8-K", "published_at": date, "source_url": url, "status": "filing_available",
                "notice_kind": "material_agreement", "reported_current_event": figures]
            let receipt: [String: Any] = ["schema_version": "owner-filing-watch-v1", "status": "active", "last_checked_at": stamp,
                "issuers": [["cik": company.cik, "symbols": [company.symbol], "state": "quiet"]], "items": [event]]
            return try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: receipt))
        }
        let receipt = try decode()
        let locale = Locale(identifier: "en_US")
        let digest = try InvestorDigest.from(receipt: receipt, directory: [company], watched: [company], now: now, locale: locale)
        precondition(digest.entries.first?.title == "IPO and private placement" && digest.entries.first?.detail?.contains("USD 15B") == true)
        let audio = DigestBriefingScript.make(groups: digest.groups(on: date), day: date, scope: "Portfolio",
                                             isSample: false, locale: locale, now: now)
        precondition(audio?.segments.contains { $0.source?.absoluteString == url && $0.text.contains("200,000,000 Class N shares") } == true)
        terms["seller_public_shares"] = "7000000"
        let mismatched = try decode()
        precondition(mismatched.items[0].verifiedCurrentEvent(now: now) == nil)
    }

    private static func verifyLeadershipChange() throws {
        let company = ResearchCompany.initial.first { $0.symbol == "NVDA" }!
        let date = "2026-11-23"
        let stamp = "2026-11-27T17:00:00Z"
        let now = ISO8601DateFormatter().date(from: stamp)!
        let url = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026099999/nvda-20261122.htm"
        var event: [String: Any] = ["symbol": company.symbol, "event_id": "sec:0001045810:0001045810-26-099999",
            "form": "8-K", "published_at": date, "source_url": url, "status": "filing_available",
            "notice_kind": "director_or_officer_notice"]
        var figures: [String: Any] = ["schema_version": "sec-current-report-facts-v1", "kind": "ceo_reinstatement",
            "source_url": url, "source_sha256": String(repeating: "b", count: 64), "retrieved_at": stamp,
            "activity_date": "2026-11-22", "leadership": ["chief_executive": "Jen-Hsun Huang", "chief_financial_officer": "Colette M. Kress"]]
        func decode() throws -> OwnerFilingWatch {
            event["reported_current_event"] = figures
            let receipt: [String: Any] = ["schema_version": "owner-filing-watch-v1", "status": "active", "last_checked_at": stamp,
                "issuers": [["cik": company.cik, "symbols": [company.symbol], "state": "quiet"]], "items": [event]]
            return try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: receipt))
        }
        let receipt = try decode()
        let locale = Locale(identifier: "en_US")
        let digest = try InvestorDigest.from(receipt: receipt, directory: [company], watched: [company], now: now, locale: locale)
        precondition(digest.entries.first?.title == "CEO reinstatement" && digest.entries.first?.detail?.contains("Nov 22, 2026") == true)
        let audio = DigestBriefingScript.make(groups: digest.groups(on: date), day: date, scope: "Portfolio",
                                             isSample: false, locale: locale, now: now)
        precondition(audio?.segments.contains { $0.source?.absoluteString == url && $0.text.contains("Colette M. Kress") } == true)
        figures["currency"] = "USD"
        let mismatched = try decode()
        precondition(mismatched.items[0].verifiedCurrentEvent(now: now) == nil)
        precondition(mismatched.items[0].sourceUrl == url)
    }

    private static func verifyQuarterStatement() throws {
        let now = ISO8601DateFormatter().date(from: "2026-11-27T05:00:00Z")!
        let id = "0001327811:WDAY:Nasdaq"
        let root = URL(fileURLWithPath: "App/IncludedFinancials", isDirectory: true)
        let archive = IncludedListedFinancialHistory.decode(try Data(contentsOf: root.appendingPathComponent("Listed-histories.json")))[id]!
        let releases = IncludedListedEarnings.decode(try Data(contentsOf: root.appendingPathComponent("Listed-earnings.json")))[id]!
        let listing = archive.listing
        let company = ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik)
        let release = InvestorDigest.includedRelease(releases, company: company, periodFrom: nil, now: now)!
        let statement = InvestorDigest.quarterStatement(for: release, listing: listing, archive: archive, watched: nil, now: now)!
        precondition(statement.isIncluded && statement.filing.accession == "0001327811-26-000058")
        precondition(statement.report.periodEnd == "2026-10-31" && statement.report.previousEnd == "2025-10-31")
        precondition(statement.source != release.source && statement.source.absoluteString == statement.filing.documentUrl)
        let older = InvestorDigest.includedRelease(Array(releases.dropFirst()), company: company, periodFrom: nil, now: now)!
        precondition(InvestorDigest.quarterStatement(for: older, listing: listing, archive: archive, watched: nil, now: now)?
            .filing.accession == "0001327811-26-000044", "each release maps to its own reported quarter")
        let wrongVenue = SECListing(symbol: listing.symbol, name: listing.name, cik: listing.cik, exchange: "NYSE")
        precondition(InvestorDigest.quarterStatement(for: release, listing: wrongVenue, archive: archive, watched: nil, now: now) == nil)
        let unrelated = InvestorDigest.Entry(id: release.id, day: release.day, company: company, title: release.title,
            detail: nil, priority: 0, filing: nil, source: statement.source, earningsReceipt: release.earningsReceipt)
        precondition(InvestorDigest.quarterStatement(for: unrelated, listing: listing, archive: archive, watched: nil, now: now) == nil)
        var linked = release
        linked.quarterStatement = statement
        let group = InvestorDigest.Group(company: company, entries: [linked])
        let script = DigestBriefingScript.make(groups: [group], day: release.day, scope: "Workday", isSample: false,
                                               locale: Locale(identifier: "en_US"))!
        let segment = script.segments.first(where: { $0.id == release.id })!
        precondition(segment.source == release.source && segment.quarterStatementSource == statement.source)
        precondition(segment.text.contains("Form 10-Q") && segment.speech.contains("quarterly report was filed"))
    }

    private static func checkTransaction() throws {
        let clock = ISO8601DateFormatter()
        let now = clock.date(from: "2026-11-25T01:00:00Z")!
        let file = URL(filePath: "App/IncludedFinancials/corporate-transaction.json")
        let transaction = CorporateTransaction.decode(try Data(contentsOf: file), now: now)!
        let entries = [transaction.buyer, transaction.target].map { party in
            let company = ResearchCompany(symbol: party.symbol, name: party.company, cik: party.cik)
            return InvestorDigest.Entry(id: "sec:\(party.cik):\(party.accession)", day: transaction.announcedOn,
                                        company: company, title: "Current report", detail: nil, priority: 3, filing: nil,
                                        source: party.formUrl)
        }
        let base = InvestorDigest(entries: entries)
        let locale = Locale(identifier: "en_US_POSIX")
        let both = base.addingTransaction(transaction, issuers: [transaction.buyer.cik, transaction.target.cik], locale: locale)
        precondition(both.entries.count == 1 && both.entries.first?.id == transaction.id)
        let target = base.focused(on: transaction.target.cik)
            .addingTransaction(transaction, issuers: [transaction.target.cik], locale: locale)
        precondition(target.entries.count == 1 && target.entries.first?.company.symbol == "ZS")
        precondition(target.entries.first?.source == transaction.target.formUrl)
        precondition(base.addingTransaction(transaction, issuers: ["0000320193"]).entries.map(\.id) == entries.map(\.id))
        let script = DigestBriefingScript.make(groups: both.groups(on: transaction.announcedOn),
                                               day: transaction.announcedOn, scope: "Watchlist", isSample: false, locale: locale)!
        let segment = script.segments.first { $0.id == transaction.id }!
        precondition(segment.source == transaction.buyer.formUrl && segment.speech.contains("1.135"))
    }

    /// CLAUDE-75: current vs prior-year reported figures from each filing's own verified exhibit.
    static func reportedFigureChecks() throws {
        let locale = Locale(identifier: "en_US")
        let now = ISO8601DateFormatter().date(from: "2026-11-23T19:00:00Z")!
        let nvidia = ResearchCompany.initial.first { $0.symbol == "NVDA" }!
        let tsm = ResearchCompany.initial.first { $0.symbol == "TSM" }!
        let apple = ResearchCompany.initial.first { $0.symbol == "AAPL" }!
        let directory = [nvidia, tsm, apple]
        let sha = String(repeating: "b", count: 64)
        func release(_ accession: String, eps: (String, String, String)? = ("1.30", "0.78", "2026-10-26"), currency: String? = "USD") -> [String: Any] {
            let folder = "https://www.sec.gov/Archives/edgar/data/1045810/\(accession.replacingOccurrences(of: "-", with: ""))/"
            var row: [String: Any] = ["symbol": "NVDA", "event_id": "sec:\(nvidia.cik):\(accession)", "form": "8-K", "published_at": "2026-11-19T21:30:00Z",
                                      "source_url": folder + "nvda-8k.htm", "status": "filing_available", "notice_kind": "earnings_release"]
            var revenue: [String: Any] = ["schema_version": "sec-earnings-revenue-v1", "exhibit_url": folder + "q3fy27pr.htm", "source_sha256": sha,
                                          "retrieved_at": "2026-11-19T22:00:00Z",
                                          "current": ["period_end": "2026-10-26", "amount_millions": "57006"],
                                          "prior": ["period_end": "2025-10-26", "amount_millions": "35082"]]
            revenue["currency"] = currency
            row["reported_revenue"] = revenue
            if let eps {
                var wire: [String: Any] = ["schema_version": "sec-earnings-diluted-eps-v1", "exhibit_url": folder + "q3fy27pr.htm", "source_sha256": sha,
                                           "retrieved_at": "2026-11-19T22:00:00Z", "unit_label": "reported dollars per diluted share",
                                           "current": ["period_end": eps.2, "amount_per_share": eps.0],
                                           "prior": ["period_end": "2025-10-26", "amount_per_share": eps.1]]
                wire["currency"] = currency
                row["reported_eps"] = wire
            }
            return row
        }
        let salesURL = "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000042/tsm-revenue20261110.htm"
        let monthly: [String: Any] = ["symbol": "TSM", "event_id": "sec:\(tsm.cik):0001046179-26-000042", "form": "6-K",
                                      "published_at": "2026-11-10T15:00:00Z", "source_url": salesURL, "status": "filing_available",
                                      "reported_monthly_revenue": ["schema_version": "sec-tsm-monthly-revenue-v1", "currency": "TWD",
                                                                   "source_sha256": String(repeating: "a", count: 64), "retrieved_at": "2026-11-10T15:05:00Z",
                                                                   "current": ["period_end": "2026-10-31", "amount_thousands": "330980000"],
                                                                   "prior": ["period_end": "2025-10-31", "amount_thousands": "314240000"]]]
        let appleQuarter: [String: Any] = ["symbol": "AAPL", "event_id": "sec:\(apple.cik):0000320193-26-000010", "form": "10-Q", "published_at": "2026-11-19",
                                           "source_url": "https://www.sec.gov/Archives/edgar/data/320193/000032019326000010/aapl.htm", "status": "filing_available"]
        func digest(_ items: [[String: Any]], watched: [ResearchCompany] = directory, retained: [String: Any]? = nil) throws -> InvestorDigest {
            var raw: [String: Any] = ["schema_version": "owner-filing-watch-v1", "last_checked_at": "2026-11-21T00:00:00Z", "status": "active",
                                      "issuers": directory.map { ["cik": $0.cik, "symbols": [$0.symbol], "state": "quiet"] as [String: Any] }, "items": items]
            if let retained { raw["tsm_monthly_revenue"] = retained }
            let receipt = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: raw))
            return try InvestorDigest.from(receipt: receipt, directory: directory, watched: watched, now: now, locale: locale)
        }

        // Earnings release: revenue and diluted EPS, current vs prior year, native currency, exact exhibit.
        let paired = try digest([release("0001045810-26-000200"), appleQuarter, monthly], retained: monthly)
        let entry = paired.entries.first { $0.company.symbol == "NVDA" }!
        guard let figures = entry.figures else { preconditionFailure("release figures") }
        precondition(entry.title == "Quarterly earnings release" && entry.detail == "Quarter ended Oct 26, 2026 · compared with Oct 26, 2025")
        precondition(figures.lines.map { DigestReportedFigures.Line(label: $0.label, current: $0.current, prior: $0.prior, change: $0.change) } == [
            .init(label: "Revenue", current: "USD 57.01B", prior: "USD 35.08B", change: "+62.5% year over year"),
            .init(label: "Diluted EPS", current: "USD 1.30 per diluted share", prior: "USD 0.78 per diluted share", change: "+0.52 per share")])
        guard case .percent(let growth) = figures.lines[0].movement else { preconditionFailure("revenue change uses a percentage") }
        precondition(growth > 62 && growth < 63)
        precondition(figures.lines[1].movement == .perShare(change: Decimal(string: "0.52")!, prior: Decimal(string: "0.78")!))
        precondition(figures.lines[0].amountMove?.text == "+USD 21.92B")
        precondition(figures.lines[1].amountMove == .init(text: "+USD 0.52 per diluted share", value: Decimal(string: "0.52")!))
        precondition(DigestReportedFigures.signedAmount(-50, currency: "USD", locale: locale) == .init(text: "−USD 50", value: -50))
        precondition(DigestReportedFigures.signedAmount(50, currency: nil, locale: locale) == nil)
        let exhibit = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000200/q3fy27pr.htm"
        precondition(figures.source.absoluteString == exhibit && entry.source?.absoluteString == exhibit, "the original exhibit link is unchanged")

        // A periodic report without a verified exhibit shows no figures.
        precondition(paired.entries.first { $0.company.symbol == "AAPL" }?.figures == nil)

        // TSMC monthly revenue: its verified monthly pair and document.
        let month = paired.entries.first { $0.company.symbol == "TSM" }!
        precondition(month.title == "Monthly revenue" && month.detail == "Month ended Oct 31, 2026 · compared with Oct 31, 2025")
        guard let monthlyLine = month.figures?.lines.first,
              case .percent(let monthlyGrowth) = monthlyLine.movement else { preconditionFailure("monthly growth uses a percentage") }
        precondition(month.figures?.lines.count == 1 && monthlyLine.label == "Monthly revenue")
        precondition(monthlyLine.current == "TWD 330.98B" && monthlyLine.prior == "TWD 314.24B")
        precondition(monthlyLine.change == "+5.3% year over year" && monthlyGrowth > 5 && monthlyGrowth < 6)
        precondition(monthlyLine.amountMove?.text == "+TWD 16.74B")
        precondition(month.figures?.source.absoluteString == salesURL)

        // Revenue-only when EPS isn't verified for the same quarters; reported millions when no currency was proven.
        let shifted = try digest([release("0001045810-26-000201", eps: ("1.30", "0.78", "2026-07-26"))])
        precondition(shifted.entries[0].figures?.lines.map(\.label) == ["Revenue"], "EPS for other quarters is omitted")
        let noEPS = try digest([release("0001045810-26-000202", eps: nil)])
        precondition(noEPS.entries[0].figures?.lines.map(\.label) == ["Revenue"])
        let unproven = try digest([release("0001045810-26-000203", currency: nil)])
        precondition(unproven.entries[0].figures?.lines.first?.current == "57.01B reported")
        precondition(unproven.entries[0].figures?.lines.last?.current == "1.30 per diluted share (reported dollars)")
        precondition(unproven.entries[0].figures?.lines.allSatisfy { $0.amountMove == nil } == true)
        // Pairing rule directly: EPS from another exhibit is never shown beside the revenue.
        let receipt = try ResearchJSON.decoder.decode(OwnerFilingWatch.Item.self, from: JSONSerialization.data(withJSONObject: release("0001045810-26-000204")))
        let revenue = receipt.verifiedRevenue(now: now)!, eps = receipt.verifiedDilutedEPS(now: now)!
        let elsewhere = OwnerFilingWatch.VerifiedEPS(current: eps.current, prior: eps.prior, currency: eps.currency,
                                                     exhibit: URL(string: "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000204/other.htm")!)
        precondition(DigestReportedFigures.release(revenue, eps: elsewhere, locale: locale).lines.map(\.label) == ["Revenue"])

        // An unverified release (bad hash) keeps its notice, without figures.
        var tampered = release("0001045810-26-000205")
        var wire = tampered["reported_revenue"] as! [String: Any]; wire["source_sha256"] = "not-a-hash"; tampered["reported_revenue"] = wire
        let plain = try digest([tampered])
        precondition(plain.entries[0].figures == nil && plain.entries[0].title == "Earnings release")

        // Scope: figures appear only for watched issuers; samples never carry figures.
        let appleOnly = try digest([release("0001045810-26-000206"), monthly], watched: [apple])
        precondition(appleOnly.entries.isEmpty)

        // MARK: CLAUDE-77 spoken briefing script
        let groups = paired.groups(on: "2026-11-19")
        guard let script = DigestBriefingScript.make(groups: groups, day: "2026-11-19", scope: "your watchlist", isSample: false, locale: locale)
        else { preconditionFailure("script") }
        precondition(script == DigestBriefingScript.make(groups: groups, day: "2026-11-19", scope: "your watchlist", isSample: false, locale: locale), "deterministic")
        precondition(script.segments.map(\.id) == ["intro", "sec:\(nvidia.cik):0001045810-26-000200", "sec:\(apple.cik):0000320193-26-000010", "closing"],
                     "most material first: the earnings release, then the periodic report")
        precondition(script.segments[0].text == "Kea briefing for Nov 19, 2026, your watchlist. 2 updates, most material first.")
        let nvdaLine = script.segments[1]
        precondition(nvdaLine.text == "NVIDIA (NVDA): Quarterly earnings release. Quarter ended Oct 26, 2026 · compared with Oct 26, 2025. "
                     + "Revenue USD 57.01B, compared with USD 35.08B a year earlier, +62.5% year over year. "
                     + "Diluted EPS USD 1.30 per diluted share, compared with USD 0.78 per diluted share a year earlier, +0.52 per share.")
        precondition(nvdaLine.speech.contains("Revenue 57.01 billion US dollars, compared with 35.08 billion US dollars a year earlier, up 62.5 percent year over year.")
                     && nvdaLine.speech.contains("Diluted EPS 1.30 US dollars per diluted share") && nvdaLine.speech.contains("up 0.52 per share")
                     && nvdaLine.speech.contains("Quarter ended Oct 26, 2026, compared with the period ended Oct 26, 2025."))
        precondition(nvdaLine.source?.absoluteString == exhibit && script.segments[2].source?.lastPathComponent == "aapl.htm", "sources sit beside the transcript")
        precondition(script.segments[2].text == "Apple (AAPL): Quarterly report." && script.segments[2].speech == "Apple: Quarterly report.", "no figures it doesn't have")
        precondition(script.segments.last?.text == "Original sources are linked in the transcript. End of briefing." && script.omitted == 0 && script.itemCount == 2)
        precondition(script.estimatedMinutes == 1 && !script.transcript.contains("Fictional"))
        // No usable disclosures: nothing to say.
        precondition(DigestBriefingScript.make(groups: [], day: "2026-11-20", scope: "your watchlist", isSample: false) == nil)

        let trade = Data("""
            {"ticker":"AAPL","currency":"USD","range":"1D","status":"available","feed":"Authored IEX",
             "as_of":"2026-11-20T01:45:00Z","price":123,"change":3,"change_percent":2.5,"points":[]}
            """.utf8)
        let quote = try MarketSnapshotValidator.decode(trade, symbol: "AAPL", range: .day)
        let move = DigestBriefingScript.MarketMove(company: apple, quote: quote)!
        precondition(move.day == "2026-11-19" && move.traded == "2026-11-20T01:45:00Z")
        let pricesOnly = DigestBriefingScript.make(groups: [], day: "2026-11-19", scope: "your watchlist", isSample: false,
                                                    market: [move], locale: locale)!
        precondition(pricesOnly.itemCount == 1 && pricesOnly.segments[1].text.contains("AAPL up 2.5%"))
        precondition(pricesOnly.segments[1].text.contains("Authored IEX, last trade") && pricesOnly.segments[1].source == nil)
        precondition(DigestBriefingScript.make(groups: [], day: "2026-11-20", scope: "your watchlist", isSample: false,
                                               market: [move], locale: locale) == nil)
        precondition(DigestBriefingScript.make(groups: [], day: "2026-11-19", scope: "sample", isSample: true,
                                               market: [move], locale: locale) == nil)

        func screenResult(_ symbol: String, _ cik: String, rate: String = "50.000000") -> ReportedStockScreenReceipt.Result {
            let accession = cik + "-26-000020"
            let folder = "https://www.sec.gov/Archives/edgar/data/\(Int(cik)!)/\(accession.replacingOccurrences(of: "-", with: ""))/"
            return .init(listing: .init(symbol: symbol, name: "Authored \(symbol)", cik: cik, exchange: "Nasdaq"), basis: "US GAAP", unit: "USD",
                         percent: rate, revenue: "180", operatingIncome: nil, previousRevenue: "120", previousStart: "2025-07-01",
                         previousEnd: "2025-09-30", periodStart: "2026-07-01", periodEnd: "2026-09-30", form: "10-Q", accession: accession,
                         filedAt: "2026-11-04", sourceUrl: folder + accession + "-index.html", observedAt: "2026-11-20T20:00:00Z",
                         operatingCashFlow: nil, capitalExpenditure: nil, freeCashFlow: nil)
        }
        let screen = ReportedStockScreenReceipt(schemaVersion: "sec-reported-screen-v1", metric: .revenueGrowth, period: .quarterly,
                      catalogRetrievedAt: "2026-11-20T20:00:00Z", asOf: "2026-11-21T01:30:00Z", oldestPeriodEnd: "2026-05-20",
                      archivedIssuers: 5, consideredIssuers: 5, evaluatedListed: 5, matched: 5, results: [
                        screenResult("GOOGL", "0001652044"), screenResult("BRK-B", "0001067983"), screenResult("PLTR", "0001321655"),
                        screenResult("HOOD", "0001783879"), screenResult("RKLB", "0001819994", rate: "-1.000000"),
                      ])
        let ideas = DigestBriefingScript.StockIdea.from(screen: screen, excluding: ["BRK.B"], issuers: ["0001652044"])
        precondition(ideas.map(\.listing.symbol) == ["PLTR", "HOOD"])
        let screenNow = OwnerFilingCheckValidator.timestamp("2026-11-21T01:35:00Z")!
        let withIdeas = DigestBriefingScript.make(groups: groups, day: "2026-11-20", scope: "your watchlist", isSample: false,
                                                   market: [move], ideas: ideas, locale: locale, now: screenNow)!
        precondition(withIdeas.itemCount == 2 && withIdeas.segments[0].text.hasSuffix("Followed by 2 stock screen ideas."))
        precondition(withIdeas.segments.first?.text.contains("No updates for this date.") == true)
        let idea = withIdeas.segments.first { $0.id.hasPrefix("screen:") }!
        precondition(idea.text.contains("Revenue grew 50% year over year") && idea.text.contains("Screen checked Nov 20, 2026"))
        precondition(idea.speech.contains("Authored PLTR") && idea.source == ideas[0].source)
        let earlier = DigestBriefingScript.make(groups: groups, day: "2026-11-19", scope: "your watchlist", isSample: false,
                                                 market: [move], ideas: ideas, locale: locale, now: screenNow)!
        precondition(earlier.itemCount == 3 && earlier.segments.contains { $0.id == "market-moves" })
        precondition(!earlier.segments.contains { $0.id.hasPrefix("screen:") || $0.speech.contains("Authored PLTR") })
        precondition(earlier.segments.contains { $0.source?.absoluteString == exhibit })
        precondition(DigestBriefingScript.make(groups: [], day: "2026-11-20", scope: "sample", isSample: true,
                                               ideas: ideas, locale: locale, now: screenNow) == nil)
        let beforeScreen = OwnerFilingCheckValidator.timestamp("2026-11-20T01:45:00Z")!
        precondition(DigestBriefingScript.make(groups: [], day: "2026-11-19", scope: "your watchlist", isSample: false,
                                               ideas: ideas, locale: locale, now: beforeScreen) == nil)
        // A portfolio scope and the monthly figures.
        let monthScript = DigestBriefingScript.make(groups: paired.groups(on: "2026-11-10"), day: "2026-11-10", scope: "your portfolio Core", isSample: false, locale: locale)!
        precondition(monthScript.segments[0].text.hasPrefix("Kea briefing for Nov 10, 2026, your portfolio Core. 1 update"))
        precondition(monthScript.segments[1].speech.contains("Monthly revenue 330.98 billion New Taiwan dollars, compared with 314.24 billion New Taiwan dollars a year earlier, up 5.3 percent"))
        // Spoken forms.
        precondition(DigestBriefingScript.spoken("-3.1% year over year") == "down 3.1 percent year over year")
        precondition(DigestBriefingScript.spoken("57.01B reported") == "57.01 billion, as reported")
        precondition(DigestBriefingScript.spoken("Revenue 950M reported, up") == "Revenue 950 million, as reported, up")
        precondition(DigestBriefingScript.spoken("USD 950M") == "950 million US dollars" && DigestBriefingScript.spoken("USD 12") == "12 US dollars")

        // Fictional samples: labelled in speech and transcript, no sources or figures.
        let sampleDigest = InvestorDigest.sample(briefs: ResearchSamples.feed(symbols: ["NVDA"], companies: [nvidia]), watched: [nvidia])
        if let sampleDay = sampleDigest.days.first,
           let fictional = DigestBriefingScript.make(groups: sampleDigest.groups(on: sampleDay), day: sampleDay, scope: "the fictional sample watchlist", isSample: true, locale: locale) {
            precondition(fictional.isSample && fictional.segments.dropLast().allSatisfy { $0.text.hasPrefix("Fictional sample.") && $0.speech.hasPrefix("Fictional sample.") })
            precondition(fictional.segments.allSatisfy { $0.source == nil } && fictional.segments.last?.text == "End of the fictional sample briefing.")
        } else { preconditionFailure("sample digest has a day to brief") }

        // Short: at most eight updates are read; the rest are pointed to.
        let many = (1...10).map { index in
            InvestorDigest.Entry(id: "sec:\(apple.cik):0000320193-26-0000\(String(format: "%02d", index))", day: "2026-11-19", company: apple,
                                 title: "Form 8-K", detail: nil, priority: 3, filing: nil, source: nil)
        }
        let long = DigestBriefingScript.make(groups: [.init(company: apple, entries: many)], day: "2026-11-19", scope: "your watchlist", isSample: false, locale: locale)!
        precondition(long.itemCount == DigestBriefingScript.itemLimit && long.omitted == 2 && long.segments.last!.text.hasPrefix("2 more updates are in the written digest."))
        // Issuer headlines keep their publisher attribution.
        let headline = InvestorDigest.Entry(id: "news:https://example.com/a", day: "2026-11-19", company: apple, title: "Apple announces a product",
                                            detail: "Apple Newsroom · Published", priority: 4, filing: nil, source: URL(string: "https://example.com/a"))
        let withNews = DigestBriefingScript.make(groups: [.init(company: apple, entries: [headline])], day: "2026-11-19", scope: "your watchlist", isSample: false, locale: locale)!
        precondition(withNews.segments[1].text == "Apple (AAPL): Apple announces a product. Apple Newsroom · Published" && withNews.segments[1].source?.host == "example.com")
        let sample = InvestorDigest.sample(briefs: ResearchSamples.feed(symbols: ["NVDA"], companies: [nvidia]), watched: [nvidia])
        precondition(sample.entries.allSatisfy { $0.figures == nil })

        let publicArchive = URL(fileURLWithPath: "App/IncludedFinancials/Listed-earnings.json")
        let archive = IncludedListedEarnings.decode(try Data(contentsOf: publicArchive))
        let zscaler = ResearchCompany(symbol: "ZS", name: "Zscaler", cik: "0001713683")
        let latest = ISO8601DateFormatter().date(from: "2026-11-24T18:00:00Z")!
        let sourceRows = archive["0001713683:ZS:Nasdaq"]!
        let release = InvestorDigest.includedRelease(sourceRows, company: zscaler, periodFrom: "2026-07-31", now: latest,
                                                     dilutedEPSLabel: "GAAP diluted EPS")!
        precondition(release.day == "2026-11-23" && release.company == zscaler && release.filing == nil)
        precondition(release.source?.lastPathComponent == "d255961dex991.htm")
        precondition(release.figures?.lines.map(\.label) == ["Revenue", "GAAP diluted EPS"])
        precondition(InvestorDigest.includedRelease(sourceRows, company: apple, periodFrom: nil, now: latest) == nil)
        precondition(InvestorDigest.includedRelease(sourceRows, company: zscaler, periodFrom: "2027-01-31", now: latest) == nil)
        let exact = SECListing(symbol: "ZS", name: zscaler.name, cik: zscaler.cik, exchange: "Nasdaq")
        let accession = "0001193125-26-470942"
        let item = sourceRows[0]
        let parent = SECListingDetailReceipt.Filing(form: "8-K", accession: accession, filedAt: "2026-11-23", documentUrl: item.sourceUrl)
        var watchedFiling = parent
        watchedFiling.noticeKind = .earningsRelease
        watchedFiling.earningsExhibitUrl = .init(release.source!.absoluteString)
        let watched = SECListingWatchReceipt.Entry(listing: exact, followedAt: "2026-11-24T10:00:00Z",
            filingsRetrievedAt: "2026-11-24T14:00:00Z", status: .watching, filings: [watchedFiling], earningsRelease: .init(item))
        let listingWatch = SECListingWatchReceipt(schemaVersion: "sec-listing-watch-v1", results: [watched])
        let empty = InvestorDigest(entries: [])
        let explicit = InvestorDigest.explicitlyFollowedFilings(listingWatch)
        precondition(explicit.map(\.id) == ["ZS@Nasdaq"])
        let own = HeldSECFilingReceipt.Entry(requestedSymbol: "ZS", exchange: "Nasdaq", status: .available, listing: exact,
                                            filingsRetrievedAt: watched.filingsRetrievedAt, filings: [parent])
        let ownedRelease = empty.addingListedFilings([own], listingWatch: listingWatch, now: latest).entries.first
        precondition(ownedRelease?.figures == release.figures && ownedRelease?.source == release.source)
        let audio = DigestBriefingScript.make(groups: empty.addingListedFilings(explicit, listingWatch: listingWatch, now: latest)
            .groups(on: release.day), day: release.day, scope: "watchlist", isSample: false, locale: locale)
        precondition(audio?.segments.contains(where: { $0.source == release.source && $0.text.contains("GAAP diluted EPS") }) == true)
        precondition(empty.addingListedFilings([], listingWatch: listingWatch, now: latest).entries.isEmpty)

        let retained = ListedEarningsArchiveReceipt(schemaVersion: "sec-listed-earnings-v1", releases: [exact.id: .init([item])])
        try retained.validate()
        let listedMetadata = empty.addingListedFilings([own], now: latest)
        precondition(listedMetadata.entries.count == 1 && listedMetadata.entries[0].figures == nil)
        var archiveCopy = release
        archiveCopy.isIncludedReport = true
        let included = InvestorDigest(entries: [archiveCopy])
        let agreementAccession = "0001193125-26-470943"
        let newerURL = "https://www.sec.gov/Archives/edgar/data/1713683/000119312526470943/agreement.htm"
        var agreement = SECListingDetailReceipt.Filing(form: "8-K", accession: agreementAccession,
                                                        filedAt: "2026-11-24", documentUrl: newerURL)
        let unclassified = HeldSECFilingReceipt.Entry(requestedSymbol: exact.symbol, exchange: exact.exchange,
            status: .available, listing: exact, filingsRetrievedAt: watched.filingsRetrievedAt, filings: [agreement])
        precondition(InvestorDigest.holdingFilingPreview(included: included, followed: [unclassified], watch: listingWatch,
                                                         now: latest)?.id == release.id)
        agreement.noticeKind = .materialAgreement
        let newer = HeldSECFilingReceipt.Entry(requestedSymbol: exact.symbol, exchange: exact.exchange,
            status: .available, listing: exact, filingsRetrievedAt: watched.filingsRetrievedAt, filings: [agreement])
        let preview = InvestorDigest.holdingFilingPreview(included: included, followed: [newer], watch: listingWatch, now: latest)
        precondition(preview?.title == "Material agreement" && preview?.day == "2026-11-24" && preview?.source?.absoluteString == newerURL)
        precondition(preview?.isIncludedReport == false && preview?.figures == nil)
        let monitored = empty.addingListedFilings([newer], now: latest)
        let monitoredPreview = InvestorDigest.holdingFilingPreview(included: included, followed: [own], watch: listingWatch,
                                                                    monitored: monitored, now: latest)
        precondition(monitoredPreview?.id == preview?.id && monitoredPreview?.source == preview?.source)
        let checkedPreview = InvestorDigest.holdingFilingPreview(included: included, followed: [own], watch: listingWatch, now: latest)
        precondition(checkedPreview?.figures == release.figures && checkedPreview?.isIncludedReport == false)
        let notices = InvestorDigest(entries: [.init(id: release.id, day: release.day, company: zscaler,
                                                      title: "Earnings notice", detail: nil, priority: 1,
                                                      filing: item, source: URL(string: item.sourceUrl))])
        let supplemented = notices.addingIncludedTimeline(included).entries
        precondition(supplemented.count == 1 && supplemented[0].figures == release.figures)
        precondition(supplemented[0].source == release.source && supplemented[0].isIncludedReport)
        precondition(supplemented[0].filing?.id == item.id && supplemented[0].earningsReceipt?.id == item.id)
        precondition(empty.addingIncludedTimeline(included).entries.first?.isIncludedReport == true)
        let alreadyVerified = empty.addingListedFilings([own], listingWatch: listingWatch, now: latest)
            .addingIncludedTimeline(included).entries
        precondition(alreadyVerified.count == 1 && !alreadyVerified[0].isIncludedReport)
        for (day, url) in [("2026-11-22", URL(string: item.sourceUrl)), (release.day, zscaler.edgarURL)] {
            let mismatch = InvestorDigest(entries: [.init(id: release.id, day: day, company: zscaler, title: "Notice",
                                                           detail: nil, priority: 1, filing: nil, source: url)])
            let unmatched = mismatch.addingIncludedTimeline(included).entries
            precondition(unmatched.count == 1 && unmatched[0].figures == nil && unmatched[0].source == url)
        }
        let enriched = listedMetadata.addingListedEarnings(retained, for: [exact, exact], now: latest)
        precondition(enriched.entries.count == 1 && enriched.entries[0].figures == release.figures
                     && enriched.entries[0].source == release.source)
        let briefAndFigures = notices.addingListedEarnings(retained, for: [exact], now: latest).entries
        precondition(briefAndFigures.count == 1 && briefAndFigures[0].filing?.id == item.id
                     && briefAndFigures[0].earningsReceipt?.id == item.id && briefAndFigures[0].source == release.source)
        let unrelated = InvestorDigest.Entry(id: release.id, day: release.day, company: zscaler,
                                            title: "Another document", detail: nil, priority: 1, filing: nil, source: zscaler.edgarURL)
        let unchanged = InvestorDigest(entries: [unrelated]).addingListedEarnings(retained, for: [exact], now: latest).entries
        precondition(unchanged.count == 1 && unchanged[0].source == unrelated.source && unchanged[0].figures == nil)
        let spoken = DigestBriefingScript.make(groups: enriched.groups(on: release.day),
                                               day: release.day, scope: "portfolio", isSample: false, locale: locale)
        precondition(spoken?.segments.contains { $0.source == release.source && $0.text.contains("GAAP diluted EPS") } == true)
        func modifiedRelease(_ change: (inout [String: Any]) -> Void) throws -> OwnerFilingWatch.Item {
            let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: publicArchive)) as! [String: [[String: Any]]]
            var row = raw[exact.id]![0]
            change(&row)
            return try ResearchJSON.decoder.decode(OwnerFilingWatch.Item.self, from: JSONSerialization.data(withJSONObject: row))
        }
        let revenueOnly = try modifiedRelease { $0.removeValue(forKey: "reported_eps") }
        let incomplete = empty.addingEarnings([(zscaler, [revenueOnly])], after: nil, now: latest)
        precondition(incomplete.entries.first?.figures?.lines.count == 1)
        let complete = incomplete.addingIncludedTimeline(included, now: latest)
        precondition(complete.entries.first?.figures == release.figures && complete.entries.first?.isIncludedReport == true)

        let disagreement = try modifiedRelease { row in
            var revenue = row["reported_revenue"] as! [String: Any]
            var current = revenue["current"] as! [String: Any]
            current["amount_millions"] = "1000"
            revenue["current"] = current
            row["reported_revenue"] = revenue
        }
        let conflictingArchive = ListedEarningsArchiveReceipt(schemaVersion: "sec-listed-earnings-v1", releases: [exact.id: .init([disagreement])])
        try conflictingArchive.validate()
        precondition(conflictingArchive.releases(for: exact, now: latest).first?.verifiedRevenue(now: latest) != nil)
        let watchedDigest = empty.addingListedFilings([own], listingWatch: listingWatch, now: latest)
        let conflicts = [watchedDigest.addingListedEarnings(conflictingArchive, for: [exact], now: latest).addingIncludedTimeline(included, now: latest),
                         empty.addingListedEarnings(conflictingArchive, for: [exact], now: latest).addingIncludedTimeline(included, now: latest),
                         empty.addingEarnings([(zscaler, [disagreement, item]), (zscaler, [item])], after: nil, now: latest)]
        for conflict in conflicts {
            precondition(conflict.entries.count == 1)
            let withheld = conflict.entries[0]
            precondition(withheld.earningsWithheld && withheld.id == release.id && withheld.source?.absoluteString == item.sourceUrl)
            precondition(withheld.figures == nil && withheld.earningsReceipt == nil && withheld.filing == nil)
            let briefing = DigestBriefingScript.make(groups: conflict.groups(on: release.day), day: release.day,
                                                     scope: "portfolio", isSample: false, locale: locale)!
            let chapter = briefing.segments.first { $0.id == release.id }!
            precondition(chapter.text.contains(InvestorDigest.earningsDisagreement) && chapter.speech.contains(InvestorDigest.earningsDisagreement))
            precondition(!chapter.text.contains("GAAP diluted EPS") && !chapter.speech.contains("year over year") && chapter.source == withheld.source)
            precondition(!briefing.containsEarningsFigures(for: [release.id]))
        }
        precondition(spoken?.containsEarningsFigures(for: [release.id]) == true)
        precondition(spoken?.containsEarningsFigures(for: ["unrelated"]) == false)
        let otherPrimary = URL(string: item.sourceUrl)!.deletingLastPathComponent().appendingPathComponent("different-primary.htm")
        let alternateFiling = SECListingDetailReceipt.Filing(form: parent.form, accession: parent.accession,
            filedAt: parent.filedAt, documentUrl: otherPrimary.absoluteString, noticeKind: .earningsRelease)
        let assertedPrimary = HeldSECFilingReceipt.Entry(requestedSymbol: exact.symbol, exchange: exact.exchange,
            status: .available, listing: exact, filingsRetrievedAt: own.filingsRetrievedAt, filings: [alternateFiling])
        let fromDirect = watchedDigest.addingListedFilings([assertedPrimary], now: latest).entries.first!
        let fromArchive = empty.addingListedFilings([assertedPrimary], now: latest)
            .addingIncludedTimeline(included, now: latest).entries.first!
        precondition([fromDirect, fromArchive].allSatisfy { $0.earningsWithheld && $0.source == otherPrimary && $0.figures == nil })
        let otherVenue = SECListing(symbol: exact.symbol, name: exact.name, cik: exact.cik, exchange: "NYSE")
        precondition(empty.addingListedEarnings(retained, for: [otherVenue], now: latest).entries.isEmpty)
        precondition(empty.addingListedEarnings(retained, for: [], now: latest).entries.isEmpty)
        precondition(empty.addingListedEarnings(retained, for: [exact], now: latest.addingTimeInterval(31 * 86_400)).entries.isEmpty)
        let archiveReadAt = ISO8601DateFormatter().date(from: "2026-11-25T08:00:00Z")!
        let historical = empty.addingEarnings([(zscaler, sourceRows), (zscaler, sourceRows), (apple, sourceRows)], after: nil, now: archiveReadAt)
        precondition(historical.entries.count == sourceRows.count && historical.entries.allSatisfy { $0.company == zscaler })
        precondition(historical.days == sourceRows.map(\.publishedAt).sorted(by: >))
        precondition(historical.entries.allSatisfy { $0.earningsReceipt?.eventId == $0.id && $0.source == $0.figures?.source })
        let otherDates = (1...7).map { day in
            InvestorDigest.Entry(id: "day-\(day)", day: String(format: "2026-11-%02d", day), company: apple,
                                 title: "Authored", detail: nil, priority: 0, filing: nil, source: nil)
        }
        let dates = InvestorDigest(entries: otherDates)
        precondition(dates.visibleUpdateDays(selected: "2026-11-01") == ["2026-11-07", "2026-11-06", "2026-11-05", "2026-11-04", "2026-11-03", "2026-11-01"])
        precondition(dates.visibleUpdateDays(selected: "2026-11-12").count == 5, "No chip suggests a day with no retained update")

        let palantir = ResearchCompany(symbol: "PLTR", name: "Palantir", cik: "0001321655")
        let namesake = ResearchCompany(symbol: "PLTR", name: "Unrelated company", cik: apple.cik)
        let customerNews = empty.addingIncludedNews(for: [namesake, palantir, palantir], now: archiveReadAt)
        precondition(customerNews.days == ["2026-11-05"] && customerNews.entries.count == 2)
        precondition(customerNews.entries.allSatisfy { $0.company == palantir && $0.source != nil })
        precondition(customerNews.entries.first?.detail?.hasPrefix("AmeriLife Newsroom · ") == true)
        let customerBriefing = DigestBriefingScript.make(groups: customerNews.groups(on: "2026-11-05"),
            day: "2026-11-05", scope: "portfolio", isSample: false, locale: locale)
        precondition(customerBriefing?.segments.contains { $0.source?.host() == "amerilife.com" && $0.text.contains("Crump Life") } == true)
        precondition(customerNews.addingIncludedNews(for: [palantir], now: archiveReadAt).entries.count == 2)
        let beforeCustomerNews = ISO8601DateFormatter().date(from: "2026-11-04T23:59:59Z")!
        precondition(empty.addingIncludedNews(for: [palantir], now: beforeCustomerNews).entries.isEmpty)
        let crowdStrike = ResearchCompany(symbol: "CRWD", name: "CrowdStrike", cik: "0001535527")
        let crowdStrikeNews = empty.addingIncludedNews(for: [crowdStrike], now: archiveReadAt).entries
        precondition(crowdStrikeNews.count == 1 && crowdStrikeNews[0].transactionID == nil)
        let duplicateEarnings = InvestorDigest.Entry(id: "reported", day: crowdStrikeNews[0].day, company: crowdStrike,
            title: "Reported earnings", detail: nil, priority: 0, filing: nil, source: release.source, figures: release.figures)
        precondition(InvestorDigest(entries: [duplicateEarnings]).addingIncludedNews(for: [crowdStrike], now: archiveReadAt).entries.count == 1)

        let asml = SECListing(symbol: "ASML", name: "ASML", cik: "0000937966", exchange: "Nasdaq")
        let histories = try ResearchJSON.decoder.decode([String: SECListingDetailReceipt].self,
            from: Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/Listed-histories.json")))
        let asmlReport = histories[asml.id]!.latestFiledInterimComparison(now: latest)!
        let asmlSource = URL(string: asmlReport.filingUrl)!
        let asmlFigures = DigestReportedFigures.statement(asmlReport, source: asmlSource, locale: locale)!
        precondition(asmlFigures.period.contains("Sep 27, 2026") && asmlFigures.period.contains("Sep 28, 2025"))
        precondition(asmlFigures.lines[0].current == "EUR 11.66B" && asmlFigures.lines[0].prior == "EUR 7.52B")
        precondition(asmlFigures.lines.last?.current == "EUR 12.93 per diluted share")
        precondition(asmlFigures.source.lastPathComponent == "financial_statementsxusx.htm")

        let crwd = SECListing(symbol: "CRWD", name: "CrowdStrike", cik: "0001535527", exchange: "Nasdaq")
        let reportAccession = "0001535527-26-000038"
        let original = "https://www.sec.gov/Archives/edgar/data/1535527/000153552726000038/crwd-20261031.htm"
        let originalFiling = SECListingDetailReceipt.Filing(form: "10-Q", accession: reportAccession, filedAt: "2026-11-23", documentUrl: original)
        let statement = SECListingDetailReceipt.ReportedChanges.Report(periodStart: "2026-08-01", periodEnd: "2026-10-31",
            previousStart: "2025-08-01", previousEnd: "2025-10-31", filedAt: "2026-11-23", accession: reportAccession, form: "10-Q",
            filingUrl: original, metrics: [.init(id: "revenue", label: "Revenue", unit: "USD", accountingBasis: "US GAAP",
                current: "1583419000", previous: "1234244000", revenueConcept: .includingAssessedTax),
                .init(id: "operating_income", label: "Operating income", unit: "USD", accountingBasis: "US GAAP",
                      current: "-756000", previous: "-62222000"),
                .init(id: "diluted_eps", label: "Diluted EPS", unit: "USD/shares", accountingBasis: "US GAAP", current: "0.02", previous: "-0.03")])
        let operatingMargins = statement.operatingMargins!
        precondition(operatingMargins.current < 0 && operatingMargins.previous < operatingMargins.current
                     && (Decimal(49) / 10...Decimal(51) / 10).contains(operatingMargins.percentagePointChange))
        let compare = SECListingWatchReceipt.StatementPreview(financialsRetrievedAt: "2026-11-24T14:00:00Z", comparison: statement)
        let authoredExcerpt = "Revenue rose in the authored quarter because paid test subscriptions increased."
        let context: [String: Any] = ["schema_version": "sec-report-management-v1", "parser_version": "sec-mda-quoted-reasons/1",
            "cik": crwd.cik, "retrieved_at": "2026-11-24T14:00:00Z", "source_sha256": String(repeating: "b", count: 64),
            "filing": ["form": originalFiling.form, "accession": reportAccession, "filed_at": originalFiling.filedAt, "document_url": original],
            "notes": [["topic": "revenue", "text": authoredExcerpt, "leading_omitted": false, "truncated": false]]]
        let note = try ResearchJSON.decoder.decode(SECListingStatementReceipt.OptionalManagementContext.self,
            from: JSONSerialization.data(withJSONObject: context))
        let crwdEntry = SECListingWatchReceipt.Entry(listing: crwd, followedAt: "2026-11-24T10:00:00Z",
            filingsRetrievedAt: "2026-11-24T14:00:00Z", status: .watching, filings: [originalFiling], statementPreview: .init(compare),
            managementContext: note)
        let crwdWatch = SECListingWatchReceipt(schemaVersion: "sec-listing-watch-v1", results: [crwdEntry])
        try crwdWatch.validate(now: latest)
        let heldCompany = ResearchCompany(symbol: crwd.symbol, name: crwd.name, cik: crwd.cik)
        let wrongIssuer = ResearchCompany(symbol: crwd.symbol, name: "Other issuer", cik: "0000000001")
        let scoped = InvestorDigest.explicitlyFollowedFilings(crwdWatch, holdings: [wrongIssuer, heldCompany], now: latest)
        precondition(scoped.count == 1 && scoped.first?.listing == crwd)
        precondition(InvestorDigest.explicitlyFollowedFilings(crwdWatch, holdings: [], now: latest).isEmpty)
        precondition(InvestorDigest.explicitlyFollowedFilings(crwdWatch, holdings: [wrongIssuer], now: latest).isEmpty)
        let crwdDigest = empty.addingListedFilings(InvestorDigest.explicitlyFollowedFilings(crwdWatch), listingWatch: crwdWatch, now: latest)
        precondition(crwdDigest.entries.count == 1 && crwdDigest.entries[0].priority == 0
                     && crwdDigest.entries[0].figures?.source.absoluteString == original)
        precondition(crwdDigest.entries[0].figures?.lines.map(\.label) == ["Revenue", "Operating income", "US GAAP diluted EPS"])
        precondition(crwdDigest.entries[0].managementNote?.text == authoredExcerpt)
        let briefing = DigestBriefingScript.make(groups: crwdDigest.groups(on: "2026-11-23"), day: "2026-11-23",
                                                  scope: "watchlist", isSample: false, locale: locale)!
        precondition(briefing.segments[1].text.contains("0.02 per diluted share") && briefing.segments[1].source?.absoluteString == original)
        precondition(briefing.segments[1].speech.contains("Management said, “\(authoredExcerpt)”"))
        let ready = OwnerFilingWatch.Item(symbol: crwd.symbol, eventId: "sec:\(crwd.cik):\(reportAccession)", form: "10-Q",
                                          publishedAt: "2026-11-23", sourceUrl: original, status: .ready,
                                          versionId: String(repeating: "c", count: 64))
        let existing = InvestorDigest.Entry(id: ready.eventId, day: "2026-11-23", company: heldCompany, title: "Quarterly report",
                                             detail: nil, priority: 2, filing: ready, source: URL(string: original))
        let named = InvestorDigest(entries: [existing]).identifyingPeriodicFilings([crwd], now: latest).entries[0]
        precondition(named.periodicFiling?.matches(existing) == true && named.figures == nil)
        let checked = SECListingStatementReceipt(schemaVersion: "sec-listing-report-v1", listing: crwd, filing: originalFiling,
            financialsRetrievedAt: "2026-11-24T14:00:00Z", comparison: statement, status: .available, managementContext: note)
        let enrichedStatement = InvestorDigest.periodicEvidence(for: named, receipt: checked, now: latest, locale: locale)
        precondition(enrichedStatement.filing?.versionId == ready.versionId && enrichedStatement.source?.absoluteString == original)
        precondition(enrichedStatement.figures?.lines[2].change == "+0.05 per share" && enrichedStatement.managementNote?.text == authoredExcerpt)
        let statementScript = DigestBriefingScript.make(groups: InvestorDigest(entries: [enrichedStatement]).groups(on: "2026-11-23"),
            day: "2026-11-23", scope: "linked holdings", isSample: false, locale: locale)!
        precondition(statementScript.segments[1].speech.contains("up 0.05 per share") && statementScript.segments[1].source?.absoluteString == original)
        let wrongFiling = SECListingDetailReceipt.Filing(form: "10-Q", accession: reportAccession, filedAt: originalFiling.filedAt,
            documentUrl: original.replacingOccurrences(of: "crwd-20261031.htm", with: "other-report.htm"))
        let wrongReceipt = SECListingStatementReceipt(schemaVersion: "sec-listing-report-v1", listing: crwd, filing: wrongFiling,
            financialsRetrievedAt: "2026-11-24T14:00:00Z", comparison: statement, status: .available, managementContext: note)
        let withheld = InvestorDigest.periodicEvidence(for: named, receipt: wrongReceipt, now: latest, locale: locale)
        precondition(withheld.figures == nil && withheld.managementNote == nil && withheld.source == existing.source)
        let conflictingListing = SECListing(symbol: crwd.symbol, name: crwd.name, cik: crwd.cik, exchange: "NYSE")
        precondition(InvestorDigest(entries: [existing]).identifyingPeriodicFilings([crwd, conflictingListing], now: latest)
            .entries[0].periodicFiling == nil)
        let merged = InvestorDigest(entries: [existing]).addingListedFilings(scoped, listingWatch: crwdWatch, now: latest)
        precondition(merged.entries.count == 1 && merged.entries[0].filing?.versionId == ready.versionId)
        precondition(merged.entries[0].figures == crwdDigest.entries[0].figures && merged.entries[0].managementNote?.text == authoredExcerpt)
        let readout = DigestBriefingScript.make(groups: merged.groups(on: "2026-11-23"), day: "2026-11-23",
                                                 scope: "linked holdings", isSample: false, locale: locale)
        precondition(readout?.segments[1].speech.contains(authoredExcerpt) == true)
        let otherOriginal = original.replacingOccurrences(of: "crwd-20261031.htm", with: "other-report.htm")
        let conflicting = InvestorDigest.Entry(id: ready.eventId, day: "2026-11-23", company: heldCompany, title: "Other report",
                                                detail: nil, priority: 2, filing: nil, source: URL(string: otherOriginal))
        let unmatchedDocument = InvestorDigest(entries: [conflicting]).addingListedFilings(scoped, listingWatch: crwdWatch, now: latest).entries
        precondition(unmatchedDocument.count == 1 && unmatchedDocument[0].source == conflicting.source)
        precondition(unmatchedDocument[0].figures == nil && unmatchedDocument[0].managementNote == nil)
        var quoteOnly = crwdDigest.entries[0]
        quoteOnly.figures = nil
        var includedFigures = crwdDigest.entries[0]
        includedFigures.managementNote = nil
        includedFigures.isIncludedReport = true
        let joined = InvestorDigest(entries: [quoteOnly]).addingIncludedTimeline(.init(entries: [includedFigures]))
        precondition(joined.entries.count == 1 && joined.entries[0].figures != nil
                     && joined.entries[0].managementNote?.text == authoredExcerpt)
        let wrongFile = SECListingDetailReceipt.Filing(form: originalFiling.form, accession: originalFiling.accession,
            filedAt: originalFiling.filedAt, documentUrl: original.replacingOccurrences(of: "crwd-20261031.htm", with: "other-report.htm"))
        precondition(crwdEntry.verifiedStatementPreview(for: wrongFile, now: latest) == nil)
        precondition(crwdEntry.verifiedManagementNotes(for: wrongFile, now: latest).isEmpty)
        for (source, matches) in [(otherOriginal, false), (original.replacingOccurrences(of: "crwd-20261031.htm",
                                                                      with: reportAccession + "-index.html"), true)] {
            let candidate = SECListingDetailReceipt.ReportedChanges.Report(periodStart: statement.periodStart, periodEnd: statement.periodEnd,
                previousStart: statement.previousStart, previousEnd: statement.previousEnd, filedAt: statement.filedAt,
                accession: statement.accession, form: statement.form, filingUrl: source, metrics: statement.metrics)
            var observed = crwdEntry
            observed.statementPreview = .init(.init(financialsRetrievedAt: compare.financialsRetrievedAt, comparison: candidate))
            let received = observed.verifiedStatementPreview(for: originalFiling, now: latest)
            precondition((received?.filingUrl == source) == matches)
        }
    }
}
