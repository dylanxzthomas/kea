import Foundation

/// Fixture tests for market prices on wider SEC listings and linked-account holdings (CLAUDE-83):
/// exact listing, ticker, venue and range binding; old-server fallback; partial source failure; and
/// unpriced holdings kept out of sums. Authored receipts, a stub transport and fake loaders; no network.
final class ListingMarketStubProtocol: URLProtocol {
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var requests: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main enum SECListingMarketCheck {
    static let pltr = SECListing(symbol: "PLTR", name: "Palantir Technologies Inc.", cik: "0001321655", exchange: "Nasdaq")
    static let brk = SECListing(symbol: "BRK-B", name: "BERKSHIRE HATHAWAY INC", cik: "0001067983", exchange: "NYSE")
    static let aapl = SECListing(symbol: "AAPL", name: "Apple Inc.", cik: "0000320193", exchange: "Nasdaq")
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T21:30:00Z")!

    static func json(_ listing: SECListing) -> [String: Any] {
        ["symbol": listing.symbol, "name": listing.name, "cik": listing.cik, "exchange": listing.exchange]
    }

    static func wire(_ ticker: String, range: String = "1D", status: String = "available", price: Any = 25.5,
                     asOf: Any = "2026-11-23T20:59:00Z", currency: String = "USD", feed: Any = "Alpaca IEX",
                     points: [[String: Any]] = []) -> [String: Any] {
        let priced = status == "available"
        return ["ticker": ticker, "currency": currency, "range": range, "status": status, "feed": priced ? feed : NSNull(),
                "as_of": priced ? asOf : NSNull(), "session": NSNull(), "price": priced ? price : NSNull(),
                "change": priced ? 0.5 : NSNull(), "change_percent": priced ? 1.96 : NSNull(), "points": points]
    }

    static let monthPoints: [[String: Any]] = [["time": "2026-11-20T05:00:00Z", "price": 24.75], ["time": "2026-11-21T05:00:00Z", "price": 25.1]]

    static func marketReceipt(listing: [String: Any] = json(pltr), market: [String: Any] = wire("PLTR", range: "1M", points: monthPoints),
                              schema: String = "sec-listing-market-v1") throws -> SECListingMarketReceipt {
        try ResearchJSON.decoder.decode(SECListingMarketReceipt.self, from: JSONSerialization.data(withJSONObject:
            ["schema_version": schema, "listing": listing, "market": market]))
    }

    /// Decoding or validation failure both count as rejected.
    static func marketValid(_ receipt: SECListingMarketReceipt?, expected: SECListing = pltr, range: MarketRange = .month) -> Bool {
        guard let receipt else { return false }
        return (try? receipt.snapshot(expected: expected, range: range, now: now)) != nil
    }

    static func row(_ symbol: String, _ exchange: String, status: String = "confirmed", listing: SECListing? = nil,
                    market: [String: Any]? = nil) -> [String: Any] {
        ["requested_symbol": symbol, "exchange": exchange, "status": status,
         "listing": listing.map(json) ?? NSNull(), "market": market ?? NSNull()]
    }

    static func quoteReceipt(_ rows: [[String: Any]], schema: String = "sec-listing-quotes-v1") throws -> SECListingQuoteReceipt {
        try ResearchJSON.decoder.decode(SECListingQuoteReceipt.self, from: JSONSerialization.data(withJSONObject:
            ["schema_version": schema, "results": rows]))
    }

    static let held = [HeldSECListing(symbol: "PLTR", exchange: "Nasdaq"), HeldSECListing(symbol: "BRK.B", exchange: "NYSE"),
                       HeldSECListing(symbol: "ZZZZ", exchange: "NYSE"), HeldSECListing(symbol: "QQQQ", exchange: "Nasdaq")]
    static let goodRows: [[String: Any]] = [
        row("PLTR", "Nasdaq", listing: pltr, market: wire("PLTR")),
        row("BRK.B", "NYSE", listing: brk, market: wire("BRK-B", price: 500)),
        row("ZZZZ", "NYSE", status: "unconfirmed"),
        row("QQQQ", "Nasdaq", status: "unavailable"),
    ]

    static func quotesValid(_ rows: [[String: Any]], expected: [HeldSECListing] = held, schema: String = "sec-listing-quotes-v1") -> Bool {
        guard let receipt = try? quoteReceipt(rows, schema: schema) else { return false }
        return (try? receipt.quotes(expected: expected, now: now)) != nil
    }

    static func replacing(_ index: Int, with replacement: [String: Any]) -> [[String: Any]] {
        var rows = goodRows
        rows[index] = replacement
        return rows
    }

    static func position(_ ticker: String, kind: String = "stock", mic: String? = "XNAS", quantity: String = "10",
                         cost: String? = "20", currency: String? = "USD") -> [String: Any] {
        ["id": UUID().uuidString.lowercased(), "kind": kind, "ticker": ticker, "name": ticker + " holding", "exchange": mic ?? NSNull(),
         "quantity": quantity, "average_cost": cost ?? NSNull(), "currency": currency ?? NSNull()]
    }

    static func accounts(_ positions: [[[String: Any]]]) throws -> [BrokeragePortfolioReceipt.Account] {
        let rows = positions.enumerated().map { index, positions -> [String: Any] in
            ["id": String(repeating: String(index), count: 64), "name": "Account \(index)", "positions_as_of": "2026-11-23T20:00:00Z",
             "cash_as_of": NSNull(), "positions": positions, "cash": NSNull(), "unsupported_positions": 0]
        }
        let receipt = try ResearchJSON.decoder.decode(BrokeragePortfolioReceipt.self, from: JSONSerialization.data(withJSONObject:
            ["schema_version": "brokerage-portfolio-v1", "status": "available", "source": "SnapTrade",
             "retrieved_at": "2026-11-23T20:00:00Z", "accounts": rows]))
        try receipt.validate(now: now)
        return receipt.accounts
    }

    @MainActor static func main() async throws {
        // MARK: Listing market receipt: exact issuer, venue, ticker and range.
        let good = try marketReceipt()
        let snapshot = try good.snapshot(expected: pltr, range: .month, now: now)
        precondition(snapshot.ticker == "PLTR" && snapshot.range == .month && snapshot.points.count == 2
                     && snapshot.price?.value == Decimal(string: "25.5") && snapshot.feed == "Alpaca IEX" && snapshot.hasDisplayablePrice)
        let unconfigured = try marketReceipt(market: wire("PLTR", range: "1M", status: "not_configured"))
        let unconfiguredSnapshot = try unconfigured.snapshot(expected: pltr, range: .month, now: now)
        precondition(unconfiguredSnapshot.availability == .notConfigured)
        precondition(marketValid(try? marketReceipt(listing: json(brk), market: wire("BRK-B", range: "1M", points: monthPoints)), expected: brk),
                     "a class-share listing keeps the SEC's exact ticker")
        var other = json(pltr); other["cik"] = "0000320193"
        precondition(!marketValid(try? marketReceipt(listing: other)), "wrong issuer")
        var venue = json(pltr); venue["exchange"] = "NYSE"
        precondition(!marketValid(try? marketReceipt(listing: venue)), "venue mismatch")
        var renamed = json(pltr); renamed["name"] = "Palantir"
        precondition(!marketValid(try? marketReceipt(listing: renamed)), "full listing identity")
        precondition(!marketValid(try? marketReceipt(market: wire("AAPL", range: "1M", points: monthPoints))), "another ticker's prices")
        precondition(!marketValid(try? marketReceipt(market: wire("pltr", range: "1M", points: monthPoints))), "ticker is exact, not case-folded")
        precondition(!marketValid(try? marketReceipt(market: wire("PLTR", range: "1D"))), "range mismatch")
        precondition(!marketValid(try? marketReceipt(schema: "sec-listing-market-v2")), "schema")
        precondition(!marketValid(try? marketReceipt(market: wire("PLTR", range: "1M", asOf: "2026-11-24T21:30:00Z"))), "future trade")
        precondition(!marketValid(try? marketReceipt(market: wire("PLTR", range: "1M", feed: NSNull(), points: monthPoints))), "price without feed")
        precondition(!marketValid(try? marketReceipt(market: wire("PLTR", range: "1M", points: monthPoints.reversed()))), "unordered chart")

        // MARK: Listing quotes receipt: ordered rows, confirmed identities, all or nothing.
        let quotes = try quoteReceipt(goodRows).quotes(expected: held, now: now)
        precondition(Set(quotes.keys) == ["PLTR@Nasdaq", "BRK-B@NYSE"], "only confirmed rows, by normalized held identity")
        precondition(quotes["BRK-B@NYSE"]?.listing == brk && quotes["BRK-B@NYSE"]?.held.symbol == "BRK.B"
                     && quotes["BRK-B@NYSE"]?.snapshot.price?.value == 500, "BRK.B held, BRK-B listed")
        precondition(quotes["PLTR@Nasdaq"]?.snapshot.range == .day && quotes["PLTR@Nasdaq"]?.snapshot.points.isEmpty == true)
        let unpricedConfirmed = try quoteReceipt(replacing(0, with: row("PLTR", "Nasdaq", listing: pltr, market: wire("PLTR", status: "unavailable"))))
            .quotes(expected: held, now: now)
        precondition(unpricedConfirmed["PLTR@Nasdaq"]?.snapshot.availability == .unavailable(reason: nil))

        let invalid: [(String, [[String: Any]], [HeldSECListing])] = [
            ("order", [goodRows[1], goodRows[0], goodRows[2], goodRows[3]], held),
            ("requested symbol rewritten", replacing(1, with: row("BRK-B", "NYSE", listing: brk, market: wire("BRK-B"))), held),
            ("venue mismatch", replacing(0, with: row("PLTR", "Nasdaq", listing: SECListing(symbol: "PLTR", name: pltr.name, cik: pltr.cik, exchange: "NYSE"), market: wire("PLTR"))), held),
            ("crossed issuer", replacing(0, with: row("PLTR", "Nasdaq", listing: aapl, market: wire("AAPL"))), held),
            ("market for another ticker", replacing(0, with: row("PLTR", "Nasdaq", listing: pltr, market: wire("AAPL"))), held),
            ("case-sensitive ticker", replacing(0, with: row("PLTR", "Nasdaq", listing: pltr, market: wire("Pltr"))), held),
            ("alias market not canonical", replacing(1, with: row("BRK.B", "NYSE", listing: brk, market: wire("BRK.B"))), held),
            ("range", replacing(0, with: row("PLTR", "Nasdaq", listing: pltr, market: wire("PLTR", range: "1M"))), held),
            ("chart points", replacing(0, with: row("PLTR", "Nasdaq", listing: pltr, market: wire("PLTR", points: monthPoints))), held),
            ("currency", replacing(0, with: row("PLTR", "Nasdaq", listing: pltr, market: wire("PLTR", currency: "EUR"))), held),
            ("confirmed without market", replacing(0, with: row("PLTR", "Nasdaq", listing: pltr)), held),
            ("confirmed without listing", replacing(0, with: row("PLTR", "Nasdaq", market: wire("PLTR"))), held),
            ("unconfirmed with listing", replacing(2, with: row("ZZZZ", "NYSE", status: "unconfirmed", listing: pltr)), held),
            ("unavailable with market", replacing(3, with: row("QQQQ", "Nasdaq", status: "unavailable", market: wire("QQQQ"))), held),
            ("available without trade time", replacing(0, with: row("PLTR", "Nasdaq", listing: pltr, market: wire("PLTR", asOf: NSNull()))), held),
            ("future trade", replacing(0, with: row("PLTR", "Nasdaq", listing: pltr, market: wire("PLTR", asOf: "2026-11-24T21:30:00Z"))), held),
            ("missing row", Array(goodRows.prefix(3)), held),
            ("duplicate requested identity", [row("BRK.B", "NYSE", status: "unconfirmed"), row("BRK-B", "NYSE", status: "unconfirmed")],
             [HeldSECListing(symbol: "BRK.B", exchange: "NYSE"), HeldSECListing(symbol: "BRK-B", exchange: "NYSE")]),
            ("eleven rows", (0..<11).map { row("T\($0)", "NYSE", status: "unconfirmed") }, (0..<11).map { HeldSECListing(symbol: "T\($0)", exchange: "NYSE") }),
        ]
        for (name, rows, expected) in invalid {
            precondition(!quotesValid(rows, expected: expected), "accepted invalid listing quotes: \(name)")
        }
        precondition(!quotesValid(goodRows, schema: "sec-holdings-filings-v1"), "schema")

        // MARK: Linked accounts: eligibility, dedupe, batching and sums.
        let directory = ResearchCompany.initial
        let linked = try accounts([
            [position("NVDA", quantity: "2", cost: "100"), position("PLTR"), position("BRK.B", mic: "XNYS", quantity: "1", cost: nil),
             position("VOO", kind: "etf", mic: "XNYS"), position("SAP", mic: "XETR"), position("ZZZZ", mic: "XNYS"),
             position("ADRX", kind: "adr", mic: "XNYS", currency: "EUR")],
            [position("PLTR", mic: "XNGS", quantity: "5", cost: "20")],
        ])
        let eligible = LinkedAccountPricing.listings(in: linked, directory: directory)
        precondition(eligible.map(\.id) == ["BRK-B@NYSE", "PLTR@Nasdaq", "ZZZZ@NYSE"],
                     "directory companies, ETFs, foreign venues and non-USD holdings aren't requested; PLTR in two accounts is read once")
        precondition(eligible.allSatisfy { Mirror(reflecting: $0).children.map(\.label) == ["symbol", "exchange"] },
                     "a listing request carries only the held ticker and venue")
        let many = (0..<23).map { HeldSECListing(symbol: "T\($0)", exchange: "NYSE") }
        precondition(LinkedAccountPricing.batches(many).map(\.count) == [10, 10, 3] && LinkedAccountPricing.batches([]).isEmpty)

        let nvdaQuote = try MarketSnapshotValidator.validate(try ResearchJSON.decoder.decode(MarketWire.self, from: JSONSerialization.data(
            withJSONObject: wire("NVDA", price: 150))), symbol: "NVDA", range: .day)
        let known = ["NVDA": nvdaQuote]
        let positions = linked.flatMap { $0.positions ?? [] }
        func mark(known: [String: MarketSnapshot], listed: [String: SECListingQuoteReceipt.Quote]) -> (BrokeragePortfolioReceipt.Position) -> LinkedPositionMark? {
            { LinkedPositionMark(position: $0, quote: LinkedAccountPricing.quote(for: $0, directory: directory, known: known, listed: listed)) }
        }
        let full = LinkedAccountPricing.summary(positions: positions, unsupported: 1, mark: mark(known: known, listed: quotes))
        // 2 × 150 + 10 × 25.5 + 1 × 500 + 5 × 25.5; ZZZZ, VOO, SAP and the EUR ADR are unpriced and excluded.
        precondition(full?.total == Decimal(string: "1182.5") && full?.priced == 4 && full?.reported == 9, "\(String(describing: full))")
        precondition(full?.gain == nil && full?.gainCostBasis == nil, "BRK.B has no cost basis, so no unrealized change is summed")
        let pltrOnly = LinkedAccountPricing.summary(positions: [positions[1], positions[7]], unsupported: 0, mark: mark(known: [:], listed: quotes))
        precondition(pltrOnly?.total == Decimal(string: "382.5") && pltrOnly?.gain == Decimal(string: "82.5"))
        precondition(pltrOnly?.gainCostBasis == 300)
        // Old server: listed holdings stay unpriced; the directory path is unchanged.
        let oldServer = LinkedAccountPricing.summary(positions: positions, unsupported: 0, mark: mark(known: known, listed: [:]))
        precondition(oldServer?.total == 300 && oldServer?.priced == 1)
        precondition(LinkedAccountPricing.summary(positions: positions, unsupported: 0, mark: mark(known: [:], listed: [:])) == nil)
        // A listing quote never prices a directory company, and an unpriced confirmed row isn't a mark.
        var crossed = quotes
        crossed["NVDA@Nasdaq"] = .init(held: HeldSECListing(symbol: "NVDA", exchange: "Nasdaq"), listing: pltr, snapshot: quotes["PLTR@Nasdaq"]!.snapshot)
        precondition(mark(known: [:], listed: crossed)(positions[0]) == nil)
        precondition(mark(known: [:], listed: unpricedConfirmed)(positions[1]) == nil)

        func brokeragePosition(shares: String, cost: String?, value: String?) throws -> BrokeragePortfolioReceipt.Position {
            var row = position("NVDA", quantity: shares, cost: cost)
            row["reported_market_value"] = value
            let account = try accounts([[row]])[0]
            return account.positions![0]
        }
        let long = try brokeragePosition(shares: "10", cost: "20", value: "250")
        precondition(long.brokerageCostChange?.amount == 50 && long.brokerageCostChange?.fraction == Decimal(string: "0.25"))
        let winningShort = try brokeragePosition(shares: "-10", cost: "20", value: "-150")
        precondition(winningShort.brokerageCostChange?.amount == 50 && winningShort.brokerageCostChange?.fraction == Decimal(string: "0.25"))
        let losingShort = try brokeragePosition(shares: "-10", cost: "20", value: "-250")
        precondition(losingShort.brokerageCostChange?.amount == -50 && losingShort.brokerageCostChange?.fraction == Decimal(string: "-0.25"))
        let noBasis = try brokeragePosition(shares: "10", cost: nil, value: "250")
        let zeroBasis = try brokeragePosition(shares: "10", cost: "0", value: "250")
        let noValue = try brokeragePosition(shares: "10", cost: "20", value: nil)
        precondition(noBasis.brokerageCostChange == nil && zeroBasis.brokerageCostChange == nil && noValue.brokerageCostChange == nil)

        // MARK: Client: exact query, old-server fallback and source failure.
        let token = String(repeating: "f", count: 64)
        let client = try OwnerResearchAPIClient(address: "http://127.0.0.1:8788", sessionToken: token,
                                                session: OwnerResearchTransport.makeSession(protocolClasses: [ListingMarketStubProtocol.self]))
        ListingMarketStubProtocol.body = try JSONSerialization.data(withJSONObject: ["schema_version": "sec-listing-market-v1", "listing": json(pltr),
                                                                                    "market": wire("PLTR", range: "1M", points: monthPoints)])
        let clientMarket = try await client.listingMarket(pltr, range: .month)
        precondition(clientMarket?.listing == pltr)
        let marketURL = URLComponents(url: ListingMarketStubProtocol.requests.last!.url!, resolvingAgainstBaseURL: false)!
        precondition(marketURL.path == "/owner/v1/listing-market" && marketURL.queryItems?.map { "\($0.name)=\($0.value ?? "")" }
                     == ["symbol=PLTR", "cik=0001321655", "exchange=Nasdaq", "range=1M"])
        ListingMarketStubProtocol.body = try JSONSerialization.data(withJSONObject: ["schema_version": "sec-listing-quotes-v1", "results": goodRows])
        let clientQuotes = try await client.listingQuotes(held)
        precondition(clientQuotes != nil)
        let quotesURL = URLComponents(url: ListingMarketStubProtocol.requests.last!.url!, resolvingAgainstBaseURL: false)!
        precondition(quotesURL.path == "/owner/v1/listing-quotes" && quotesURL.queryItems?.map { "\($0.name)=\($0.value ?? "")" }
                     == ["listing=PLTR@Nasdaq", "listing=BRK.B@NYSE", "listing=ZZZZ@NYSE", "listing=QQQQ@Nasdaq"],
                     "only the held ticker and venue, in order")
        precondition(ListingMarketStubProtocol.requests.last?.httpBody == nil)
        ListingMarketStubProtocol.body = Data(#"{"error":"Not found"}"#.utf8)
        ListingMarketStubProtocol.status = 404
        let oldMarket = try await client.listingMarket(pltr, range: .month)
        let oldQuotes = try await client.listingQuotes(held)
        precondition(oldMarket == nil && oldQuotes == nil, "old server")
        ListingMarketStubProtocol.status = 503
        do { _ = try await client.listingMarket(pltr, range: .month); preconditionFailure("503 is a failure, not a missing route") } catch {}
        ListingMarketStubProtocol.status = 200
        ListingMarketStubProtocol.body = try JSONSerialization.data(withJSONObject: ["schema_version": "sec-listing-quotes-v1",
                                                                                    "results": replacing(0, with: row("PLTR", "Nasdaq", listing: aapl, market: wire("AAPL")))])
        do { _ = try await client.listingQuotes(held); preconditionFailure("crossed issuer accepted") } catch {}

        // MARK: Store: optional capability, session binding and partial failure.
        var marketAnswer: SECListingMarketReceipt? = good
        var quoteAnswers: [String: SECListingQuoteReceipt?] = [:]
        var quoteFailures: Set<String> = []
        var quoteCalls = 0
        var delay: Duration = .zero
        let files = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: files) }
        let store = OwnerResearchStore(files: ResearchFileStore(directory: files), now: { now }, factory: { _, _ in
            OwnerResearchLoaders(companies: { ResearchCompany.initial },
                                 drafts: { _ in throw OwnerResearchError.offline },
                                 draft: { _, _ in throw OwnerResearchError.offline },
                                 listingMarket: { _, _ in
                                     let answer = marketAnswer
                                     try await Task.sleep(for: delay)
                                     return answer
                                 },
                                 listingQuotes: { listings in
                                     quoteCalls += 1
                                     let key = listings.map(\.id).joined(separator: ",")
                                     if quoteFailures.contains(key) { throw OwnerResearchError.serverStatus(503) }
                                     return quoteAnswers[key] ?? nil
                                 })
        })
        func connect() async throws {
            try store.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "e", count: 64))
            for _ in 0..<200 where !store.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        }
        try await connect()
        precondition(store.canReadListingMarket)
        let session = store.sessionID
        let storeChart = try await store.readListingMarket(pltr, range: .month, session: session)
        precondition(storeChart.points.count == 2)
        do { _ = try await store.readListingMarket(brk, range: .month, session: session); preconditionFailure("another listing's receipt") } catch {}
        do { _ = try await store.readListingMarket(pltr, range: .day, session: session); preconditionFailure("another range's receipt") } catch {}
        marketAnswer = nil
        do { _ = try await store.readListingMarket(pltr, range: .month, session: session); preconditionFailure("old server") }
        catch is MarketPathUnavailable {}
        marketAnswer = good
        // A reply that arrives after the session ends is never returned.
        delay = .milliseconds(150)
        let crossing = Task { try await store.readListingMarket(pltr, range: .month, session: session) }
        try await Task.sleep(for: .milliseconds(30))
        store.disconnect()
        do { _ = try await crossing.value; preconditionFailure("crossed a disconnect") } catch is CancellationError {}
        delay = .zero
        try await connect()
        do { _ = try await store.readListingMarket(pltr, range: .month, session: session); preconditionFailure("stale session") }
        catch is CancellationError {}

        // Partial source failure: one batch fails, the other still prices; a malformed batch prices nothing from it.
        let first = Array(held.prefix(2)), second = Array(held.suffix(2))
        quoteAnswers[first.map(\.id).joined(separator: ",")] = try quoteReceipt(Array(goodRows.prefix(2)))
        quoteFailures = [second.map(\.id).joined(separator: ",")]
        let firstBatch = try await store.readListingQuotes(first)
        precondition(firstBatch?.count == 2)
        do { _ = try await store.readListingQuotes(second); preconditionFailure("source failure") } catch {}
        quoteAnswers[first.map(\.id).joined(separator: ",")] = try quoteReceipt([goodRows[0], row("BRK.B", "NYSE", listing: aapl, market: wire("AAPL"))])
        do { _ = try await store.readListingQuotes(first); preconditionFailure("crossed issuer applied") } catch {}
        do { _ = try await store.readListingQuotes(Array(repeating: held[0], count: 2)); preconditionFailure("duplicate request") } catch {}
        // Old server: nil, and the session stops asking; a new session asks again.
        quoteFailures = []
        quoteAnswers[first.map(\.id).joined(separator: ",")] = .some(nil)
        let before = quoteCalls
        let absent = try await store.readListingQuotes(first)
        precondition(absent == nil)
        let absentAgain = try await store.readListingQuotes(first)
        precondition(absentAgain == nil && quoteCalls == before + 1, "an absent route is asked once per session")
        store.disconnect()
        let disconnected = try await store.readListingQuotes(first)
        precondition(disconnected == nil && quoteCalls == before + 1, "nothing is read while disconnected")
        quoteAnswers[first.map(\.id).joined(separator: ",")] = try quoteReceipt(Array(goodRows.prefix(2)))
        try await connect()
        let renewed = try await store.readListingQuotes(first)
        precondition(renewed?.count == 2 && quoteCalls == before + 2)

        // Without the new loaders, the store keeps its existing behavior.
        let plainFiles = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: plainFiles) }
        let plain = OwnerResearchStore(files: ResearchFileStore(directory: plainFiles), now: { now }, factory: { _, _ in
            OwnerResearchLoaders(companies: { ResearchCompany.initial }, drafts: { _ in throw OwnerResearchError.offline },
                                 draft: { _, _ in throw OwnerResearchError.offline })
        })
        try plain.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "e", count: 64))
        for _ in 0..<200 where !plain.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        let plainQuotes = try await plain.readListingQuotes(first)
        precondition(!plain.canReadListingMarket && plainQuotes == nil)
        do { _ = try await plain.readListingMarket(pltr, range: .month, session: plain.sessionID); preconditionFailure("no route") }
        catch is MarketPathUnavailable {}

        print("SEC listing market: exact issuer/venue/ticker/range chart receipts (10 rejections), ordered confirmed quotes with BRK.B alias (20 rejections), eligibility, dedupe and batching, unpriced rows out of sums, client query and old-server 404, store session binding, partial failure and absent route passed.")
    }
}
