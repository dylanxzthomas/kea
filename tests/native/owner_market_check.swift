import Foundation

// Private market read: client path, store session isolation and the two authored examples from
// tasks/CLAUDE-37-MARKET-WIRING.md. Fixture numbers only; no provider, network or credential.

final class MarketStubProtocol: URLProtocol {
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var lastRequest: URLRequest?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastRequest = request
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct OwnerMarketCheck {
    static let available = #"{"ticker":"NVDA","currency":"USD","range":"1M","status":"available","feed":"Alpaca IEX","as_of":"2026-11-20T20:59:11Z","session":null,"price":125.5,"change":1.25,"change_percent":1.006,"points":[{"time":"2026-11-19T05:00:00Z","price":124.25},{"time":"2026-11-20T05:00:00Z","price":125.37}]}"#
    static let notConfigured = #"{"ticker":"AAPL","currency":"USD","range":"1M","status":"not_configured","feed":null,"as_of":null,"session":null,"price":null,"change":null,"change_percent":null,"points":[]}"#
    static let token = String(repeating: "f", count: 64)

    @MainActor static func main() async throws {
        let us = Locale(identifier: "en_US")
        var passed = 0
        func check(_ condition: Bool, _ name: String) {
            precondition(condition, "FAIL: \(name)")
            passed += 1
        }

        // The two exact examples.
        let nvda = try MarketSnapshotValidator.decode(Data(available.utf8), symbol: "NVDA", range: .month)
        check(nvda.availability == .available && nvda.feed == "Alpaca IEX" && nvda.session == nil, "example 1 state")
        check(nvda.price?.value == Decimal(string: "125.5") && nvda.change?.value == Decimal(string: "1.25"), "example 1 quote exact")
        check(MarketFormat.percent(nvda.changePercent!, locale: us) == "+1.01%", "1.006 percent shown as +1.01%")
        check(MarketFormat.money(nvda.price!, currency: "USD", locale: us) == "$125.50", "price shown")
        check(nvda.points.map(\.price.value) == [Decimal(string: "124.25")!, Decimal(string: "125.37")!], "example 1 points exact")
        // Daily bars start at 05:00Z (midnight New York): the label is that trading day, never the evening before.
        let chicago = TimeZone(identifier: "America/Chicago")!
        check(MarketFormat.point(nvda.points[0].time, range: .month, timeZone: chicago, locale: us) == "Close, Nov 19, 2026", "daily bar keeps its trading day")
        check(MarketFormat.point(nvda.points[1].time, range: .day, timeZone: chicago, locale: us).hasSuffix("CST"), "intraday bar keeps time and zone")
        check(MarketFormat.instant(nvda.asOf!, range: .day, timeZone: chicago, locale: us).contains("2:59"), "last-trade time kept separately")
        let nvidia = ResearchCompany.initial.first { $0.symbol == "NVDA" }!
        let now = ISO8601DateFormatter().date(from: "2026-11-21T22:00:00Z")!
        let earnings = try filing(suffix: "000021", published: "2026-11-20T01:00:00Z", form: "8-K", kind: "earnings_release")
        let quarter = try filing(suffix: "000022", published: "2026-11-20", form: "10-Q")
        let weekend = try filing(suffix: "000023", published: "2026-11-21", form: "10-K")
        let wrongIssuer = try filing(suffix: "000024", published: "2026-11-20", form: "10-Q", issuer: "0000320193")
        let wrongArchive = try filing(suffix: "000025", published: "2026-11-20", form: "10-Q", source: "https://www.sec.gov/Archives/edgar/data/320193/not-the-accession/test.htm")
        let future = try filing(suffix: "000026", published: "2026-11-20T22:00:00Z", form: "10-Q")
        let metadataOnly = try filing(suffix: "000027", published: "2026-11-20", form: "8-K")
        let notes = MarketFilingMarker.visible(in: nvda, company: nvidia,
            items: [earnings, quarter, weekend, wrongIssuer, wrongArchive, earnings, metadataOnly], now: now)
        check(notes.map(\.id) == [quarter.eventId, earnings.eventId], "only unique original-issuer filings on plotted trading days")
        check(notes.map(\.chartTime) == [nvda.points[1].time, nvda.points[0].time], "date-only uses its filing date and after-midnight UTC uses New York date")
        check(notes.map(\.source.absoluteString) == [quarter.sourceUrl, earnings.sourceUrl], "original addresses retained exactly")
        check(MarketFilingMarker.visible(in: nvda, company: nvidia, items: [future], now: nvda.asOf!).isEmpty, "future filing excluded")
        let intraday = try MarketSnapshotValidator.decode(Data(available.replacingOccurrences(of: "1M", with: "1W").utf8), symbol: "NVDA", range: .week)
        let intradayNotes = MarketFilingMarker.visible(in: intraday, company: nvidia, items: [quarter, earnings], now: now)
        check(intradayNotes.count == 1 && intradayNotes.first?.chartTime == OwnerFilingCheckValidator.timestamp(earnings.publishedAt), "intraday marker keeps its exact timestamp and excludes a date without a time")
        let aapl = try MarketSnapshotValidator.decode(Data(notConfigured.utf8), symbol: "AAPL", range: .month)
        check(aapl.availability == .notConfigured && !aapl.hasDisplayablePrice && aapl.feed == nil, "example 2 not configured")

        // Client: same bearer session and origin, exact path and range, snake_case decoding.
        MarketStubProtocol.body = Data(available.utf8)
        let client = try OwnerResearchAPIClient(address: "http://127.0.0.1:8788", sessionToken: token,
                                                session: OwnerResearchTransport.makeSession(protocolClasses: [MarketStubProtocol.self]))
        let read = try await client.market(symbol: "NVDA", range: .month)
        check(read == nvda, "client decodes the same snapshot")
        let url = MarketStubProtocol.lastRequest?.url
        check(url?.path == "/owner/v1/market/NVDA" && url?.query == "range=1M", "client path and range")
        check(MarketStubProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)", "bearer session sent")
        do { _ = try await client.market(symbol: "AAPL", range: .month); check(false, "wrong ticker accepted") }
        catch OwnerResearchError.invalidResponse { check(true, "client rejects a reply for another ticker") }
        do { _ = try await client.market(symbol: "NVDA", range: .year); check(false, "wrong range accepted") }
        catch OwnerResearchError.invalidResponse { check(true, "client rejects a reply for another range") }

        // Compare only shared bar timestamps and measure both moves from the same start.
        let benchmarkBody = #"{"ticker":"SPY","currency":"USD","range":"1M","status":"available","feed":"Alpaca IEX","points":[{"time":"2026-11-18T05:00:00Z","price":690},{"time":"2026-11-19T05:00:00Z","price":700},{"time":"2026-11-20T05:00:00Z","price":707}]}"#
        MarketStubProtocol.body = Data(benchmarkBody.utf8)
        let benchmark = try await client.marketBenchmark(range: .month)
        check(MarketStubProtocol.lastRequest?.url?.path == "/owner/v1/market-benchmark" &&
              MarketStubProtocol.lastRequest?.url?.query == "range=1M", "fixed fund request")
        let comparison = benchmark.flatMap { MarketBenchmark(stock: nvda, fund: $0) }
        check(comparison?.points.map(\.time) == nvda.points.map(\.time), "first non-shared point discarded")
        check(comparison?.points.first?.stockChange == 0 && comparison?.points.first?.benchmarkChange == 0,
              "both moves use the first shared close")
        check(comparison?.points.last?.benchmarkChange == 1, "700 to 707 is 1 percent")
        check(comparison?.points.last.map { MarketFormat.percent($0.stockChange, locale: us) } == "+0.90%",
              "124.25 to 125.37 is approximately 0.90 percent")
        func alternativeFund(_ json: String) throws -> MarketSnapshot {
            try MarketSnapshotValidator.decode(Data(json.utf8), symbol: "SPY", range: .month)
        }
        let shifted = try alternativeFund(benchmarkBody.replacingOccurrences(of: "20T05:00:00", with: "21T05:00:00"))
        check(MarketBenchmark(stock: nvda, fund: shifted) == nil, "one shared point cannot define a comparison")
        let otherFeed = try alternativeFund(benchmarkBody.replacingOccurrences(of: "Alpaca IEX", with: "Other"))
        check(MarketBenchmark(stock: nvda, fund: otherFeed) == nil, "different providers never mix")
        let demoStock = SampleMarketSeries.snapshot(symbol: "NVDA", range: .month)
        let demoFund = SampleMarketSeries.snapshot(symbol: "SPY", range: .month)
        check(MarketBenchmark(stock: demoStock, fund: demoFund)?.points.count == demoStock.points.count &&
              MarketBenchmark(stock: demoStock, fund: otherFeed) == nil, "sample pair is offline and isolated")
        MarketStubProtocol.body = Data(benchmarkBody.replacingOccurrences(of: "SPY", with: "QQQ").utf8)
        let nasdaq = try await client.marketBenchmark(range: .month, fund: .qqq)
        check(MarketStubProtocol.lastRequest?.url?.query == "range=1M&symbol=QQQ" &&
              nasdaq?.ticker == "QQQ", "the selected second fund is requested and checked")
        check(nasdaq.flatMap { MarketBenchmark(stock: nvda, fund: $0, benchmark: .qqq) }?.benchmark == .qqq,
              "the chart keeps the exact fund identity with the same-time change calculation")
        do { _ = try await client.marketBenchmark(range: .month); check(false, "QQQ accepted when SPY was requested") }
        catch OwnerResearchError.invalidResponse { check(true, "one benchmark cannot stand in for another") }
        MarketStubProtocol.body = Data(available.utf8)
        do { _ = try await client.marketBenchmark(range: .month); check(false, "wrong benchmark fund accepted") }
        catch OwnerResearchError.invalidResponse { check(true, "exact fund identity validated") }

        // Store: catalog tickers only, the asking session only, nothing retained across sessions.
        var delay: Duration = .zero
        var calls: [String] = []
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let owner = OwnerResearchStore(files: ResearchFileStore(directory: directory), factory: { _, _ in
            OwnerResearchLoaders(companies: { ResearchCompany.initial },
                                 drafts: { _ in throw OwnerResearchError.offline },
                                 draft: { _, _ in throw OwnerResearchError.offline },
                                 market: { symbol, range in
                                     calls.append("\(symbol)|\(range.rawValue)")
                                     try await Task.sleep(for: delay)
                                     if range == .quarter { throw OwnerResearchError.offline }
                                     let body = (symbol == "AAPL" ? notConfigured : available)
                                         .replacingOccurrences(of: #""range":"1M""#, with: #""range":"\#(range.rawValue)""#)
                                     return try MarketSnapshotValidator.decode(Data(body.utf8), symbol: symbol == "OTHER" ? "NVDA" : symbol, range: range)
                                 })
        })
        func connect() async throws {
            try owner.connect(address: "http://127.0.0.1:8788", sessionToken: token)
            for _ in 0..<200 where !owner.isConnected { try await Task.sleep(for: .milliseconds(5)) }
            precondition(owner.isConnected, "fixture transport did not connect")
        }
        check(!owner.canReadMarket, "no market read before connecting")
        try await connect()
        check(owner.canReadMarket, "market read available once connected")
        let first = try await owner.readMarket(symbol: "NVDA", range: .month, session: owner.sessionID)
        check(first.price != nil && calls == ["NVDA|1M"], "connected read")
        let unconfigured = try await owner.readMarket(symbol: "AAPL", range: .month, session: owner.sessionID)
        check(unconfigured.availability == .notConfigured, "not configured passes through")
        do { _ = try await owner.readMarket(symbol: "ZZZZ", range: .month, session: owner.sessionID); check(false, "non-catalog ticker read") }
        catch OwnerFilingCheckError.unavailable { check(calls.count == 2, "non-catalog ticker never requested") }
        do { _ = try await owner.readMarket(symbol: "NVDA", range: .month, session: UUID()); check(false, "foreign session read") }
        catch OwnerFilingCheckError.unavailable { check(calls.count == 2, "another session's request refused") }

        // A reply that lands after a new session started is dropped.
        delay = .milliseconds(150)
        let oldSession = owner.sessionID
        let inFlight = Task { try await owner.readMarket(symbol: "NVDA", range: .day, session: oldSession) }
        try await Task.sleep(for: .milliseconds(20))
        try await connect()
        check(owner.sessionID != oldSession, "reconnect starts a new session")
        do { _ = try await inFlight.value; check(false, "late reply shown in a new session") }
        catch is CancellationError { check(true, "late reply after reconnect dropped") }

        // And one that lands after disconnecting.
        let current = owner.sessionID
        let beforeDisconnect = Task { try await owner.readMarket(symbol: "NVDA", range: .week, session: current) }
        try await Task.sleep(for: .milliseconds(20))
        owner.disconnect()
        do { _ = try await beforeDisconnect.value; check(false, "reply shown after disconnect") }
        catch is CancellationError { check(!owner.canReadMarket, "reply after disconnect dropped; read path gone") }

        // An error from an ended session is dropped too.
        try await connect()
        let failing = owner.sessionID
        let lateError = Task { try await owner.readMarket(symbol: "NVDA", range: .quarter, session: failing) }
        try await Task.sleep(for: .milliseconds(20))
        try await connect()
        do { _ = try await lateError.value; check(false, "late reply shown") }
        catch is CancellationError { check(true, "late error from an ended session dropped") }
        catch { check(false, "late error from an ended session surfaced: \(error)") }
        do { _ = try await owner.readMarket(symbol: "NVDA", range: .quarter, session: owner.sessionID); check(false, "error swallowed") }
        catch OwnerResearchError.offline { check(true, "same-session error still reported") }

        print("Owner market checks: \(passed) passed. Authored fixtures only, no provider or network.")
    }

    private static func filing(suffix: String, published: String, form: String, kind: String? = nil,
                               issuer: String = "0001045810", source: String? = nil) throws -> OwnerFilingWatch.Item {
        let accession = "\(issuer)-26-\(suffix)"
        let account = String(UInt64(issuer)!)
        let archive = "https://www.sec.gov/Archives/edgar/data/\(account)/\(accession.replacingOccurrences(of: "-", with: ""))/filing.htm"
        var fields = ["symbol": "NVDA", "event_id": "sec:\(issuer):\(accession)", "form": form, "published_at": published,
                      "source_url": source ?? archive, "status": "filing_available"]
        if let kind { fields["notice_kind"] = kind }
        return try ResearchJSON.decoder.decode(OwnerFilingWatch.Item.self, from: JSONSerialization.data(withJSONObject: fields))
    }
}
