import Foundation

/// Offline checks for Portfolio → Connect a brokerage (CLAUDE-88): the SnapTrade portal URL rules, every
/// `brokerage-connect-v1` state, explicit initiation in the transport, older servers, and stale completions.
/// Authored receipts, a stub transport and fake loaders only; no provider request is made.
final class ConnectStubProtocol: URLProtocol {
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var requests: [(request: URLRequest, body: Data?)] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var sent = request.httpBody
        if sent == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
            sent = data
        }
        Self.requests.append((request, sent))
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main enum BrokerageConnectCheck {
    // The backend test's authored portal link, with a literal "+" in the token.
    static let portal = "https://app.snaptrade.com/snapTrade/redeemToken?token=Fictional+Value%3D&sessionId=217c8734-8470-4a3e-a18f-57c3f2ee6601"

    static func receipt(_ status: String, url: Any? = nil, schema: String = "brokerage-connect-v1") throws -> BrokerageConnectReceipt {
        try ResearchJSON.decoder.decode(BrokerageConnectReceipt.self, from: JSONSerialization.data(withJSONObject:
            ["schema_version": schema, "status": status, "portal_url": url ?? NSNull()]))
    }

    static func body(_ status: String, url: Any? = nil) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["schema_version": "brokerage-connect-v1", "status": status, "portal_url": url ?? NSNull()])
    }

    @MainActor static func main() async throws {
        // MARK: Portal URL: positive cases.
        let token = String(repeating: "A", count: 2047) + "="
        let accepted = [
            portal,
            "https://app.snaptrade.com/snapTrade/redeemToken?token=abc-_DEF0123",
            "https://app.snaptrade.com/snapTrade/redeemToken?clientId=KEA-PERSONAL&token=a/b%2Bc==&broker=ALPACA&connectionPortalVersion=v4&sessionId=s-1",
            portal + "&clientId=KEA-COMMERCIAL&broker=ROBINHOOD&connectionPortalVersion=v4&connectionType=read",
            "https://app.snaptrade.com/snapTrade/redeemToken?token=" + token,
        ]
        for text in accepted { precondition(BrokerageConnectReceipt.portalURL(text) != nil, "rejected a valid portal: \(text.prefix(80))") }
        precondition(BrokerageConnectReceipt.portalURL(portal)?.absoluteString == portal, "the original link is opened unchanged")

        // MARK: Portal URL: negative cases.
        let base = "https://app.snaptrade.com/snapTrade/redeemToken?token=abc"
        let rejected: [(String, String)] = [
            ("trade access", base + "&connectionType=trade"),
            ("duplicate access", base + "&connectionType=read&connectionType=trade"),
            ("not HTTPS", portal.replacingOccurrences(of: "https://", with: "http://")),
            ("uppercase scheme", portal.replacingOccurrences(of: "https://", with: "HTTPS://")),
            ("other host", portal.replacingOccurrences(of: ".com/", with: ".com.example/")),
            ("trailing-dot host", portal.replacingOccurrences(of: ".com/", with: ".com./")),
            ("credentials", portal.replacingOccurrences(of: "https://", with: "https://user:pass@")),
            ("authority swap", portal.replacingOccurrences(of: ".com/", with: ".com@other.net/")),
            ("port", portal.replacingOccurrences(of: ".com/", with: ".com:443/")),
            ("other path", portal.replacingOccurrences(of: "redeemToken", with: "forward")),
            ("path case", portal.replacingOccurrences(of: "redeemToken", with: "RedeemToken")),
            ("extra path", portal.replacingOccurrences(of: "redeemToken?", with: "redeemToken/x?")),
            ("fragment", portal + "#"),
            ("fragment text", portal + "#done"),
            ("duplicate token", portal + "&token=duplicate"),
            ("unknown key", portal + "&customRedirect=https://other.net"),
            ("encoded key", "https://app.snaptrade.com/snapTrade/redeemToken?tok%65n=abc"),
            ("duplicate optional key", base + "&broker=A&broker=B"),
            ("control in token", portal.replacingOccurrences(of: "Value", with: "%0A")),
            ("space for plus", portal.replacingOccurrences(of: "+", with: "%20")),
            ("non-base64 token", base + "!"),
            ("long token", "https://app.snaptrade.com/snapTrade/redeemToken?token=" + token + "A"),
            ("empty token", "https://app.snaptrade.com/snapTrade/redeemToken?token="),
            ("no token", "https://app.snaptrade.com/snapTrade/redeemToken?sessionId=abc"),
            ("no query", "https://app.snaptrade.com/snapTrade/redeemToken"),
            ("field without value", base + "&broker"),
            ("empty optional value", base + "&broker="),
            ("trailing separator", base + "&"),
            ("invalid escape", base + "&broker=%ZZ"),
            ("non-ASCII", base + "&broker=é"),
            ("whitespace", base + " "),
            ("six fields", base + "&clientId=a&broker=b&connectionPortalVersion=c&sessionId=d&extra=e"),
        ]
        for (name, text) in rejected { precondition(BrokerageConnectReceipt.portalURL(text) == nil, "accepted an unsafe portal: \(name)") }

        // MARK: Receipt states.
        let availablePortal = try receipt("available", url: portal).portal()
        precondition(availablePortal?.absoluteString == portal)
        for status in ["not_configured", "try_again", "unavailable"] {
            let none = try receipt(status).portal()
            precondition(none == nil, status)
            do { _ = try receipt(status, url: portal).portal(); preconditionFailure("only available may carry a URL: \(status)") } catch {}
        }
        for bad in [{ try receipt("available").portal() }, { try receipt("available", url: base.replacingOccurrences(of: "https", with: "http")).portal() },
                    { try receipt("available", url: portal, schema: "brokerage-connect-v2").portal() }] as [() throws -> URL?] {
            do { _ = try bad(); preconditionFailure("unsafe receipt accepted") } catch {}
        }
        precondition((try? receipt("connected")) == nil, "an unknown status doesn't decode")
        precondition((try? receipt("available", url: 7)) == nil, "a non-string URL doesn't decode")

        // MARK: Transport: one explicit POST {} with the private bearer; older servers.
        let client = try OwnerResearchAPIClient(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "f", count: 64),
                                                session: OwnerResearchTransport.makeSession(protocolClasses: [ConnectStubProtocol.self]))
        ConnectStubProtocol.body = try body("available", url: portal)
        let opened = try await client.brokerageConnect()
        let openedPortal = try opened?.portal()
        precondition(openedPortal?.absoluteString == portal)
        let sent = ConnectStubProtocol.requests.last!
        precondition(sent.request.httpMethod == "POST" && sent.request.url?.path == "/owner/v1/brokerage-connect" && sent.request.url?.query == nil
                     && sent.body == Data("{}".utf8) && sent.request.value(forHTTPHeaderField: "Content-Type") == "application/json"
                     && sent.request.value(forHTTPHeaderField: "Authorization") == "Bearer " + String(repeating: "f", count: 64),
                     "an exact explicit POST to the private server")
        precondition(ConnectStubProtocol.requests.count == 1)
        let account = String(repeating: "a", count: 64)
        let repaired = try await client.brokerageConnect(reconnectingAccount: account)
        let sentRepair = ConnectStubProtocol.requests.last!
        precondition(repaired?.status == .available)
        let repairBody = try JSONSerialization.jsonObject(with: sentRepair.body ?? Data()) as? [String: String]
        precondition(repairBody == ["account": account] && sentRepair.request.url?.query == nil)
        do {
            _ = try await client.brokerageConnect(broker: .robinhood, reconnectingAccount: account)
            preconditionFailure("repair and broker selections are mutually exclusive")
        } catch {}
        precondition(ConnectStubProtocol.requests.count == 2)
        for code in [404, 405, 501] {
            ConnectStubProtocol.status = code
            ConnectStubProtocol.body = Data(#"{"error":"Not found"}"#.utf8)
            let old = try await client.brokerageConnect()
            precondition(old == nil, "older server \(code)")
        }
        ConnectStubProtocol.status = 503
        do { _ = try await client.brokerageConnect(); preconditionFailure("503 is a failure") } catch {}
        ConnectStubProtocol.status = 200
        ConnectStubProtocol.body = try body("available", url: portal + "#x")
        do { _ = try await client.brokerageConnect(); preconditionFailure("an unsafe portal from the server") } catch {}
        // Reading Portfolio never reaches the connect route.
        ConnectStubProtocol.requests = []
        ConnectStubProtocol.body = Data(#"{"schema_version":"brokerage-portfolio-v1","status":"not_configured","source":null,"retrieved_at":null,"accounts":[]}"#.utf8)
        _ = try await client.brokeragePortfolio()
        precondition(ConnectStubProtocol.requests.allSatisfy { $0.request.url?.path != "/owner/v1/brokerage-connect" && $0.request.httpMethod == "GET" })

        // MARK: Store: explicit initiation, states, reentry and stale completions.
        var answer: BrokerageConnectReceipt? = try receipt("available", url: portal)
        var connects = 0
        var delay: Duration = .zero
        let files = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: files) }
        let store = OwnerResearchStore(files: ResearchFileStore(directory: files), factory: { _, _ in
            OwnerResearchLoaders(companies: { ResearchCompany.initial }, drafts: { _ in throw OwnerResearchError.offline },
                                 draft: { _, _ in throw OwnerResearchError.offline },
                                 brokeragePortfolio: {
                                     try ResearchJSON.decoder.decode(BrokeragePortfolioReceipt.self, from: Data(#"{"schema_version":"brokerage-portfolio-v1","status":"not_configured","source":null,"retrieved_at":null,"accounts":[]}"#.utf8))
                                 },
                                 brokerageConnect: {
                                     connects += 1
                                     let value = answer
                                     try await Task.sleep(for: delay)
                                     return value
                                 })
        })
        func connect() async throws {
            try store.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "e", count: 64))
            for _ in 0..<200 where !store.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        }
        do { _ = try await store.openBrokerageConnection(); preconditionFailure("disconnected") } catch is CancellationError {}
        try await connect()
        _ = try await store.readBrokeragePortfolio()
        _ = try await store.readBrokeragePortfolio()
        precondition(connects == 0, "opening or refreshing Portfolio never creates a link")
        let outcome = try await store.openBrokerageConnection()
        precondition(outcome == .portal(URL(string: portal)!) && connects == 1)
        let states: [(String, BrokerageConnectOutcome)] = [("not_configured", .notConfigured), ("try_again", .tryAgain), ("unavailable", .unavailable)]
        for (status, expected) in states {
            answer = try receipt(status)
            let value = try await store.openBrokerageConnection()
            precondition(value == expected, status)
        }
        answer = nil
        let older = try await store.openBrokerageConnection()
        precondition(older == .unsupported, "older server")
        answer = try receipt("available", url: portal)

        // Reentry: a second tap while opening doesn't start a second portal.
        delay = .milliseconds(150)
        let first = Task { try await store.openBrokerageConnection() }
        try await Task.sleep(for: .milliseconds(30))
        let second = try await store.openBrokerageConnection()
        precondition(second == .inProgress)
        let firstValue = try await first.value
        precondition(firstValue == .portal(URL(string: portal)!))
        let after = connects
        let retry = try await store.openBrokerageConnection()
        precondition(retry == .portal(URL(string: portal)!) && connects == after + 1, "retry after completion")

        // A completion that crosses a disconnect or a session switch is discarded.
        let crossing = Task { try await store.openBrokerageConnection() }
        try await Task.sleep(for: .milliseconds(30))
        store.disconnect()
        do { _ = try await crossing.value; preconditionFailure("crossed a disconnect") } catch is CancellationError {}
        try await connect()
        let switching = Task { try await store.openBrokerageConnection() }
        try await Task.sleep(for: .milliseconds(30))
        store.disconnect()
        try await connect()
        do { _ = try await switching.value; preconditionFailure("crossed a session switch") } catch is CancellationError {}
        let cancelled = Task { try await store.openBrokerageConnection() }
        try await Task.sleep(for: .milliseconds(30))
        cancelled.cancel()
        do { _ = try await cancelled.value; preconditionFailure("cancelled") } catch is CancellationError {}
        delay = .zero
        let fresh = try await store.openBrokerageConnection()
        precondition(fresh == .portal(URL(string: portal)!), "a new session isn't blocked by an abandoned request")
        // A malformed receipt from a fake loader is still refused by the store.
        answer = try receipt("available", url: portal.replacingOccurrences(of: "https", with: "http"))
        do { _ = try await store.openBrokerageConnection(); preconditionFailure("unsafe portal through the store") } catch {}

        // A store without the loader keeps existing behavior.
        let plainFiles = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: plainFiles) }
        let plain = OwnerResearchStore(files: ResearchFileStore(directory: plainFiles), factory: { _, _ in
            OwnerResearchLoaders(companies: { ResearchCompany.initial }, drafts: { _ in throw OwnerResearchError.offline },
                                 draft: { _, _ in throw OwnerResearchError.offline })
        })
        try plain.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "e", count: 64))
        for _ in 0..<200 where !plain.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        let none = try await plain.openBrokerageConnection()
        precondition(none == .unsupported)

        try await verifyActivity()
        print("Brokerage connect: 4 valid and 30 unsafe portal URLs, every receipt state, exact explicit POST {} with the private bearer, older 404/405/501 and 503, Portfolio reads never connect, reentry, disconnect, session switch, cancellation and malformed receipts passed.")
    }

    @MainActor private static func verifyActivity() async throws {
        let account = String(repeating: "a", count: 64)
        let trade: [String: Any] = ["id": String(repeating: "b", count: 64), "date": "2026-11-23", "kind": "buy",
                                    "ticker": "AAPL", "is_option": false, "currency": "USD", "amount": "-76.125", "units": "0.25"]
        let fields: [String: Any] = ["schema_version": "brokerage-activity-v1", "account_id": account, "status": "available",
            "source": "SnapTrade", "retrieved_at": "2026-11-23T19:00:00Z", "start_date": "2026-08-26", "end_date": "2026-11-23",
            "has_more": false, "transactions": [trade],
            "synchronization": ["synced_through": "2026-11-22", "initial_sync_completed": false]]
        let now = ISO8601DateFormatter().date(from: "2026-11-24T00:00:00Z")!
        let token = String(repeating: "c", count: 64)
        let client = try OwnerResearchAPIClient(address: "http://127.0.0.1:8788", sessionToken: token,
            session: OwnerResearchTransport.makeSession(protocolClasses: [ConnectStubProtocol.self]))
        ConnectStubProtocol.status = 200
        ConnectStubProtocol.body = try JSONSerialization.data(withJSONObject: fields)
        let receipt = try await client.brokerageActivity(account: account)
        precondition(receipt?.transactions.first?.amountValue == Decimal(string: "-76.125"))
        precondition(receipt?.synchronization?.syncedThrough == "2026-11-22" && receipt?.synchronization?.initialSyncCompleted == false)
        precondition(receipt?.syncPendingForWindow == true)
        var synced = receipt!
        synced.synchronization = .init(syncedThrough: "2026-11-23", initialSyncCompleted: true)
        precondition(!synced.syncPendingForWindow)
        synced.synchronization = .init(syncedThrough: "2026-11-22", initialSyncCompleted: true)
        precondition(synced.syncPendingForWindow)
        synced.synchronization = nil
        precondition(!synced.syncPendingForWindow)
        typealias Transaction = BrokerageActivity.Transaction
        func row(_ id: String, _ kind: Transaction.Kind, _ amount: String?, _ currency: String?,
                 date: String? = "2026-11-23", isOption: Bool = false) -> Transaction {
            .init(id: id, date: date, kind: kind, ticker: nil, isOption: isOption,
                  currency: currency, amount: amount, units: nil)
        }
        let cash = BrokerageActivity.CashBreakdown(rows: [
            row("1", .dividend, "1.25", "USD"),
            row("2", .dividend, "-0.25", "USD"),
            row("3", .dividend, "2.15", "CAD"),
            row("4", .substituteDividend, "3", "USD"),
            row("5", .dividend, "8", "USD", date: nil),
            row("6", .dividend, nil, nil),
            row("7", .stockDividend, "50", "USD"),
            row("8", .reinvestment, "-4", "USD"),
            row("9", .fee, "-1.005", "USD", isOption: true),
        ], kinds: [.dividend, .substituteDividend, .fee])
        precondition(cash.omitted == 2)
        precondition(cash.amounts == [
            .init(kind: .dividend, currency: "USD"): Decimal(1),
            .init(kind: .dividend, currency: "CAD"): Decimal(string: "2.15")!,
            .init(kind: .substituteDividend, currency: "USD"): Decimal(3),
            .init(kind: .fee, currency: "USD"): Decimal(string: "-1.005")!,
        ])
        let fundingInterval = BrokerageActivity.BalanceInterval(after: "2026-11-21", through: "2026-11-23")!
        let funding = fundingInterval.reportedFunding(in: [
            row("10", .deposit, "450", "USD", date: "2026-11-21"),
            row("11", .deposit, "160", "USD", date: "2026-11-22"),
            row("12", .withdrawal, "-32.50", "USD"),
            row("13", .deposit, "50", "CAD"),
            row("14", .withdrawal, "-50", "CAD"),
            row("15", .deposit, "650", "USD", date: "2026-11-24"),
            row("16", .deposit, "80", "USD", date: nil),
            row("17", .withdrawal, nil, nil),
            row("18", .transfer, "2500", "USD"),
            row("19", .dividend, "30", "USD"),
        ])
        precondition(funding.netByCurrency == ["USD": Decimal(string: "127.50")!, "CAD": 0])
        precondition(funding.omitted == 2)
        precondition(fundingInterval.reportedFunding(in: []).netByCurrency.isEmpty)
        let sent = ConnectStubProtocol.requests.last!.request
        precondition(sent.httpMethod == "GET" && sent.url?.path == "/owner/v1/brokerage-activity" && sent.url?.query == "account=\(account)")
        precondition(sent.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
        for tampered in [fields.merging(["account_id": String(repeating: "d", count: 64)]) { _, new in new },
                         fields.merging(["transactions": [trade, trade]]) { _, new in new },
                         fields.merging(["has_more": true]) { _, new in new },
                         fields.merging(["synchronization": ["synced_through": "2026-11-24"]]) { _, new in new },
                         fields.merging(["synchronization": [String: Any]()]) { _, new in new }] {
            let invalid = try ResearchJSON.decoder.decode(BrokerageActivity.self, from: JSONSerialization.data(withJSONObject: tampered))
            do { try invalid.validate(account: account, now: now); preconditionFailure("unsafe activity receipt") }
            catch OwnerResearchError.invalidResponse {}
        }
        let historical = fields.merging([
            "start_date": "2026-05-28", "end_date": "2026-08-25",
            "transactions": [trade.merging(["date": "2026-08-21"]) { _, new in new }],
            "pagination": ["offset": 100, "previous_window_end": "2026-05-27"]
        ]) { _, new in new }
        let older = BrokerageActivity.Window(through: "2026-08-25", offset: 100)!
        let interval = BrokerageActivity.BalanceInterval(after: "2026-06-30", through: "2026-11-25")!
        precondition(interval.firstIncludedDay == "2026-07-01" &&
                     interval.window == BrokerageActivity.Window(through: "2026-11-25"))
        precondition(!interval.contains("2026-06-30") && interval.contains("2026-07-01") &&
                     interval.contains("2026-11-25") && !interval.contains("2026-11-26") && !interval.contains(nil))
        precondition(interval.earlierWindow(ending: "2026-08-27") == BrokerageActivity.Window(through: "2026-08-27"))
        precondition(interval.earlierWindow(ending: "2026-06-30") == nil && interval.earlierWindow(ending: nil) == nil)
        precondition(interval.laterWindow(from: "2026-08-27") == interval.window &&
                     interval.laterWindow(from: "2026-11-20") == interval.window &&
                     interval.laterWindow(from: "2026-11-25") == nil)
        precondition(BrokerageActivity.BalanceInterval(after: "2026-11-25", through: "2026-11-25") == nil &&
                     BrokerageActivity.BalanceInterval(after: "2026-02-30", through: "2026-11-25") == nil)
        ConnectStubProtocol.body = try JSONSerialization.data(withJSONObject: historical)
        let olderReceipt = try await client.brokerageActivity(account: account, window: older)
        precondition(olderReceipt?.transactions.first?.date == "2026-08-21" && olderReceipt?.pagination?.offset == 100)
        precondition(ConnectStubProtocol.requests.last?.request.url?.query == "account=\(account)&through=2026-08-25&offset=100")
        for invalidWindow in [BrokerageActivity.Window.latest, .init(through: "2026-08-25")!, .init(through: "2026-08-24", offset: 100)!] {
            do { try olderReceipt?.validate(account: account, now: now, window: invalidWindow); preconditionFailure("crossed activity window") }
            catch OwnerResearchError.invalidResponse {}
        }
        let invalidFields = historical.merging(["pagination": ["offset": 100, "previous_window_end": "2026-05-26"]]) { _, new in new }
        let invalidPage = try ResearchJSON.decoder.decode(BrokerageActivity.self, from: JSONSerialization.data(withJSONObject: invalidFields))
        do { try invalidPage.validate(account: account, now: now, window: older); preconditionFailure("nonconsecutive activity window") }
        catch OwnerResearchError.invalidResponse {}
        ConnectStubProtocol.status = 404
        let missing = try await client.brokerageActivity(account: account)
        precondition(missing == nil)
        print("Brokerage activity: exact authenticated GET, signed amounts, older service fallback and account isolation passed.")
    }
}
