import Foundation

/// Fixture tests for attributed analyst data on wider SEC listings (CLAUDE-84): exact listing and snapshot
/// identity, the existing snapshot rules, old-route fallback, disabled provider and session scope.
/// Authored receipts, a stub transport and fake loaders only; no provider or network.
final class ListingAnalystStubProtocol: URLProtocol {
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

@main enum SECListingAnalystCheck {
    static let pltr = SECListing(symbol: "PLTR", name: "Palantir Technologies Inc.", cik: "0001321655", exchange: "Nasdaq")
    static let brk = SECListing(symbol: "BRK-B", name: "BERKSHIRE HATHAWAY INC", cik: "0001067983", exchange: "NYSE")
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T21:30:00Z")!
    static let provider: [String: Any] = [
        "name": "Financial Modeling Prep",
        "estimates_reference": "https://site.financialmodelingprep.com/developer/docs/stable/financial-estimates",
        "ratings_reference": "https://site.financialmodelingprep.com/developer/docs/stable/grades",
    ]

    static func range(_ low: String, _ average: String, _ high: String, _ contributors: Int) -> [String: Any] {
        ["low": low, "average": average, "high": high, "contributors": contributors]
    }

    static let estimates: [[String: Any]] = [
        ["period_end": "2027-12-31", "revenue": range("5200000000", "5450000000", "5700000000", 18), "eps": range("0.71", "0.80", "0.92", 16)],
        ["period_end": "2026-12-31", "revenue": range("4300000000", "4410000000", "4500000000", 21), "eps": NSNull()],
    ]
    static let ratings: [[String: Any]] = [
        ["date": "2026-11-04", "firm": "Example Securities", "new_grade": "Overweight", "previous_grade": "Neutral", "action": "upgrade"],
        ["date": "2026-10-28", "firm": "Sample Capital", "new_grade": "Buy", "previous_grade": NSNull(), "action": "initiate"],
    ]

    static func analyst(symbol: String = "PLTR", cik: String = "0001321655", status: String = "available", provider: Any = provider,
                        estimatesAt: Any = "2026-11-23T20:00:00Z", ratingsAt: Any = "2026-11-23T20:05:00Z",
                        estimates: [[String: Any]] = estimates, ratings: [[String: Any]] = ratings,
                        schema: String = "analyst-snapshot-v1") -> [String: Any] {
        ["schema_version": schema, "symbol": symbol, "cik": cik, "status": status, "provider": provider,
         "estimates_retrieved_at": estimatesAt, "ratings_retrieved_at": ratingsAt,
         "annual_estimates": estimates, "rating_actions": ratings]
    }

    static func json(_ listing: SECListing) -> [String: Any] {
        ["symbol": listing.symbol, "name": listing.name, "cik": listing.cik, "exchange": listing.exchange]
    }

    static func body(listing: [String: Any] = json(pltr), analyst: [String: Any] = analyst(), schema: String = "sec-listing-analyst-v1") -> [String: Any] {
        ["schema_version": schema, "listing": listing, "analyst": analyst]
    }

    static func receipt(_ body: [String: Any]) throws -> SECListingAnalystReceipt {
        try ResearchJSON.decoder.decode(SECListingAnalystReceipt.self, from: JSONSerialization.data(withJSONObject: body))
    }

    /// Decoding or validation failure both count as rejected.
    static func accepted(_ body: [String: Any], expected: SECListing = pltr) -> Bool {
        guard let receipt = try? receipt(body) else { return false }
        return (try? receipt.snapshot(expected: expected, now: now)) != nil
    }

    @MainActor static func main() async throws {
        // MARK: One good attributed response.
        let good = try receipt(body()).snapshot(expected: pltr, now: now)
        precondition(good.status == .available && good.provider?.name == "Financial Modeling Prep")
        precondition(good.estimatesRetrievedAt == "2026-11-23T20:00:00Z" && good.ratingsRetrievedAt == "2026-11-23T20:05:00Z",
                     "each section keeps its own retrieval time")
        let periods = AnalystAttributionText.periods(good)
        precondition(periods.map(\.periodEnd) == ["2026-12-31", "2027-12-31"], "only returned periods, earliest first")
        precondition(periods[0].eps == nil && periods[0].revenue?.contributors == 21, "an absent EPS estimate stays absent")
        precondition(AnalystAttributionText.range(periods[1].eps!, amount: { $0 }) == "Low 0.71 · High 0.92 · 16 estimates")
        precondition(AnalystAttributionText.range(.init(low: "1", average: "1", high: "1", contributors: 1), amount: { $0 }) == "Low 1 · High 1 · 1 estimate")
        precondition(AnalystAttributionText.change(good.ratingActions[0]) == "Neutral → Overweight"
                     && AnalystAttributionText.change(good.ratingActions[1]) == "Buy", "the provider's exact wording, no invented prior grade")
        precondition(accepted(body(listing: json(brk), analyst: analyst(symbol: "BRK-B", cik: "0001067983")), expected: brk))

        // MARK: Wrong ticker, CIK or exchange, including a similar share-class ticker.
        func listing(_ change: (inout [String: Any]) -> Void) -> [String: Any] { var value = json(pltr); change(&value); return value }
        let identity: [(String, [String: Any], SECListing)] = [
            ("listing ticker", body(listing: listing { $0["symbol"] = "PLTX" }), pltr),
            ("listing CIK", body(listing: listing { $0["cik"] = "0000320193" }), pltr),
            ("listing exchange", body(listing: listing { $0["exchange"] = "NYSE" }), pltr),
            ("listing name", body(listing: listing { $0["name"] = "Palantir" }), pltr),
            ("snapshot ticker", body(analyst: analyst(symbol: "PLTX")), pltr),
            ("snapshot CIK", body(analyst: analyst(cik: "0000320193")), pltr),
            ("snapshot ticker case", body(analyst: analyst(symbol: "pltr")), pltr),
            ("similar class ticker in listing", body(listing: ["symbol": "BRK.B", "name": brk.name, "cik": brk.cik, "exchange": "NYSE"],
                                                     analyst: analyst(symbol: "BRK.B", cik: brk.cik)), brk),
            ("similar class ticker in snapshot", body(listing: json(brk), analyst: analyst(symbol: "BRK.B", cik: brk.cik)), brk),
        ]
        for (name, value, expected) in identity {
            precondition(!accepted(value, expected: expected), "accepted a receipt for another listing: \(name)")
        }

        // MARK: Duplicate rows and the existing snapshot rules.
        let rules: [(String, [String: Any])] = [
            ("duplicate estimate period", body(analyst: analyst(estimates: [estimates[0], estimates[0]]))),
            ("duplicate rating action", body(analyst: analyst(ratings: [ratings[0], ratings[0]]))),
            ("schema", body(schema: "sec-listing-analyst-v2")),
            ("snapshot schema", body(analyst: analyst(schema: "analyst-snapshot-v2"))),
            ("estimates without a check", body(analyst: analyst(estimatesAt: NSNull()))),
            ("ratings without a check", body(analyst: analyst(ratingsAt: NSNull()))),
            ("future check", body(analyst: analyst(estimatesAt: "2026-11-24T21:30:00Z"))),
            ("past period", body(analyst: analyst(estimates: [["period_end": "2026-06-30", "revenue": range("1", "2", "3", 4), "eps": NSNull()]]))),
            ("unordered range", body(analyst: analyst(estimates: [["period_end": "2027-12-31", "revenue": range("3", "2", "1", 4), "eps": NSNull()]]))),
            ("no contributors", body(analyst: analyst(estimates: [["period_end": "2027-12-31", "revenue": range("1", "2", "3", 0), "eps": NSNull()]]))),
            ("empty estimate", body(analyst: analyst(estimates: [["period_end": "2027-12-31", "revenue": NSNull(), "eps": NSNull()]]))),
            ("six periods", body(analyst: analyst(estimates: (0..<6).map { ["period_end": "\(2027 + $0)-12-31", "revenue": range("1", "2", "3", 4), "eps": NSNull()] }))),
            ("rating after check", body(analyst: analyst(ratings: [["date": "2026-11-24", "firm": "Example", "new_grade": "Buy", "previous_grade": NSNull(), "action": "upgrade"]]))),
            ("blank firm", body(analyst: analyst(ratings: [["date": "2026-11-04", "firm": " ", "new_grade": "Buy", "previous_grade": NSNull(), "action": "upgrade"]]))),
            ("other provider", body(analyst: analyst(provider: ["name": "Another vendor", "estimates_reference": "https://example.com/e", "ratings_reference": "https://example.com/r"]))),
        ]
        for (name, value) in rules {
            precondition(!accepted(value), "accepted an invalid analyst snapshot: \(name)")
        }

        // MARK: Disabled provider and other statuses. No fabricated fallback.
        let disabled = try receipt(body(analyst: analyst(status: "not_configured", provider: NSNull(), estimatesAt: NSNull(), ratingsAt: NSNull(),
                                                     estimates: [], ratings: []))).snapshot(expected: pltr, now: now)
        precondition(disabled.status == .notConfigured && disabled.provider == nil && disabled.annualEstimates.isEmpty && disabled.ratingActions.isEmpty)
        precondition(AnalystAttributionText.unavailable(disabled) == "No analyst data source is connected to this private desk.")
        let failedRead = try receipt(body(analyst: analyst(status: "unavailable", estimatesAt: NSNull(), ratingsAt: NSNull(), estimates: [], ratings: [])))
            .snapshot(expected: pltr, now: now)
        precondition(AnalystAttributionText.unavailable(failedRead) == "The analyst source couldn’t be read at the latest check.")
        precondition(AnalystAttributionText.unavailable(nil) == "Analyst data isn’t available from this private desk.")
        let partial = try receipt(body(analyst: analyst(ratingsAt: NSNull(), ratings: []))).snapshot(expected: pltr, now: now)
        precondition(partial.status == .available && partial.ratingsRetrievedAt == nil && !partial.annualEstimates.isEmpty, "sections are independent")
        let statuses: [(String, [String: Any])] = [
            ("unsupported on a resolved listing", analyst(status: "unsupported", provider: NSNull(), estimatesAt: NSNull(), ratingsAt: NSNull(), estimates: [], ratings: [])),
            ("disabled provider with figures", analyst(status: "not_configured", provider: NSNull())),
            ("disabled provider named", analyst(status: "not_configured", estimatesAt: NSNull(), ratingsAt: NSNull(), estimates: [], ratings: [])),
            ("available without a read", analyst(estimatesAt: NSNull(), ratingsAt: NSNull(), estimates: [], ratings: [])),
            ("unavailable with a read", analyst(status: "unavailable")),
            ("available without provider", analyst(provider: NSNull())),
        ]
        for (name, value) in statuses {
            precondition(!accepted(body(analyst: value)), "accepted status: \(name)")
        }

        // MARK: Curated companies keep the existing rule.
        let aapl = ResearchCompany(symbol: "AAPL", name: "Apple Inc.", cik: "0000320193")
        let curated = try ResearchJSON.decoder.decode(AnalystWireSnapshot.self, from: JSONSerialization.data(withJSONObject: analyst(symbol: "AAPL", cik: "0000320193")))
        try curated.validate(expected: aapl, now: now)
        let unsupportedCurated = try ResearchJSON.decoder.decode(AnalystWireSnapshot.self, from: JSONSerialization.data(withJSONObject:
            analyst(symbol: "AAPL", cik: "0000320193", status: "unsupported", provider: NSNull(), estimatesAt: NSNull(), ratingsAt: NSNull(), estimates: [], ratings: [])))
        try unsupportedCurated.validate(expected: aapl, now: now)
        do { try curated.validate(expected: ResearchCompany(symbol: "AAPL", name: "Apple Inc.", cik: "0000000001"), now: now); preconditionFailure("curated CIK") } catch {}

        // MARK: Client: exact query, old route and source failure.
        let client = try OwnerResearchAPIClient(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "f", count: 64),
                                                session: OwnerResearchTransport.makeSession(protocolClasses: [ListingAnalystStubProtocol.self]))
        ListingAnalystStubProtocol.body = try JSONSerialization.data(withJSONObject: body())
        let fetched = try await client.listingAnalyst(pltr)
        precondition(fetched?.listing == pltr)
        let url = URLComponents(url: ListingAnalystStubProtocol.requests.last!.url!, resolvingAgainstBaseURL: false)!
        precondition(url.path == "/owner/v1/listing-analyst" && url.queryItems?.map { "\($0.name)=\($0.value ?? "")" }
                     == ["symbol=PLTR", "cik=0001321655", "exchange=Nasdaq"])
        ListingAnalystStubProtocol.body = try JSONSerialization.data(withJSONObject: body(analyst: analyst(cik: "0000320193")))
        do { _ = try await client.listingAnalyst(pltr); preconditionFailure("another issuer") } catch {}
        ListingAnalystStubProtocol.body = Data(#"{"error":"Not found"}"#.utf8)
        ListingAnalystStubProtocol.status = 404
        let oldRoute = try await client.listingAnalyst(pltr)
        precondition(oldRoute == nil, "an older server's 404 is optional unavailability")
        ListingAnalystStubProtocol.status = 503
        do { _ = try await client.listingAnalyst(pltr); preconditionFailure("503 is a failure, not a missing route") } catch {}
        ListingAnalystStubProtocol.status = 200

        // MARK: Store: optional loader, session scope and cancellation.
        var answer: SECListingAnalystReceipt? = try receipt(body())
        var delay: Duration = .zero
        var calls = 0
        let files = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: files) }
        let store = OwnerResearchStore(files: ResearchFileStore(directory: files), now: { now }, factory: { _, _ in
            OwnerResearchLoaders(companies: { ResearchCompany.initial },
                                 drafts: { _ in throw OwnerResearchError.offline },
                                 draft: { _, _ in throw OwnerResearchError.offline },
                                 listingAnalyst: { _ in
                                     calls += 1
                                     let value = answer
                                     try await Task.sleep(for: delay)
                                     return value
                                 })
        })
        func connect() async throws {
            try store.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "e", count: 64))
            for _ in 0..<200 where !store.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        }
        let beforeConnect = try await store.readListingAnalyst(pltr)
        precondition(beforeConnect == nil && calls == 0, "nothing is read while disconnected")
        try await connect()
        let read = try await store.readListingAnalyst(pltr)
        precondition(read?.status == .available && read?.symbol == "PLTR")
        do { _ = try await store.readListingAnalyst(brk); preconditionFailure("receipt for another listing") } catch {}
        answer = nil
        let absent = try await store.readListingAnalyst(pltr)
        precondition(absent == nil, "old route")
        answer = try receipt(body())
        // A reply that arrives after the session ends never reaches a screen.
        delay = .milliseconds(150)
        let crossing = Task { try await store.readListingAnalyst(pltr) }
        try await Task.sleep(for: .milliseconds(30))
        store.disconnect()
        do { _ = try await crossing.value; preconditionFailure("crossed a disconnect") } catch is CancellationError {}
        let session = store.sessionID
        try await connect()
        precondition(store.sessionID != session, "a new session")
        let again = Task { try await store.readListingAnalyst(pltr) }
        try await Task.sleep(for: .milliseconds(30))
        store.disconnect()
        try await connect()
        do { _ = try await again.value; preconditionFailure("crossed a session change") } catch is CancellationError {}
        delay = .zero
        let current = try await store.readListingAnalyst(pltr)
        precondition(current?.symbol == "PLTR")
        // A cancelled screen task returns nothing.
        let cancelled = Task { try await store.readListingAnalyst(pltr) }
        cancelled.cancel()
        do { _ = try await cancelled.value; preconditionFailure("cancelled read returned") } catch is CancellationError {}

        // Fixture initializers without the new loader keep working and read nothing.
        let plainFiles = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: plainFiles) }
        let plain = OwnerResearchStore(files: ResearchFileStore(directory: plainFiles), now: { now }, factory: { _, _ in
            OwnerResearchLoaders(companies: { ResearchCompany.initial }, drafts: { _ in throw OwnerResearchError.offline },
                                 draft: { _, _ in throw OwnerResearchError.offline })
        })
        try plain.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "e", count: 64))
        for _ in 0..<200 where !plain.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        let plainRead = try await plain.readListingAnalyst(pltr)
        precondition(plainRead == nil)

        print("SEC listing analyst: good attributed response with separate retrieval times, 9 identity rejections (ticker, CIK, exchange, class alias), 15 rule rejections (duplicate rows, ranges, periods, attribution), disabled provider and 6 status rejections, curated rule unchanged, client query/404/503, store session scope, cancellation and old fixtures passed.")
    }
}
