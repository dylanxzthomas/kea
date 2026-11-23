import Foundation

/// Authored-byte checks for SEC insider transactions (CLAUDE-89): exact listing identity, official archives,
/// bounded ordered rows, bulk and direct Form 4 identities, bound original links, plain labels, coverage
/// wording, the transport, older servers, stale reads and exact curated-company resolution. No SEC request.
final class InsiderStubProtocol: URLProtocol {
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var requests: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main enum SECInsiderHistoryCheck {
    typealias Row = [String: Any]
    static let pltr = SECListing(symbol: "PLTR", name: "Palantir Technologies Inc.", cik: "0001321655", exchange: "Nasdaq")
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T12:00:00Z")!
    static let folder = "https://www.sec.gov/Archives/edgar/data/1321655/"
    static let hashA = String(repeating: "a", count: 64), hashB = String(repeating: "b", count: 64)

    static func filing(_ accession: String, filed: String, form: String = "4", original: Any = NSNull(), plan: Any = NSNull()) -> Row {
        ["accession": accession, "filed_at": filed, "form": form, "original_filing_date": original, "scheduled_plan": plan,
         "source_url": folder + accession.replacingOccurrences(of: "-", with: "") + "/" + accession + "-index.htm"]
    }

    static let directFiling = filing("0001321655-26-000090", filed: "2026-11-20", plan: true)
    static let directDocument: Row = ["source_url": folder + "000132165526000090/form4.xml", "sha256": hashA, "retrieved_at": "2026-11-21T00:00:00Z"]
    static let owner: Row = ["name": "Example Officer", "roles": ["Officer"], "title": "Chief Financial Officer"]

    static func trade(_ id: String, day: String, code: String = "S", shares: String = "1000", filing: Row = directFiling,
                      document: Any = directDocument, extra: Row = [:]) -> Row {
        var row: Row = ["id": id, "transaction_date": day, "code": code, "security_title": "Class A Common Stock", "shares": shares,
                        "price_per_share": "175.25", "shares_after": "50000", "ownership": "D", "has_footnotes": true,
                        "reporting_owners": [owner], "filing": filing]
        if !(document is NSNull) { row["document"] = document }
        return row.merging(extra) { _, new in new }
    }

    static let rows: [Row] = [
        trade("0001321655-26-000090:xml-1", day: "2026-11-18"),
        trade("0001321655-26-000090:xml-2", day: "2026-11-17", code: "P", shares: "200"),
        trade("0001321655-26-000050:123456", day: "2026-09-12", code: "P", shares: "12.5",
              filing: filing("0001321655-26-000050", filed: "2026-09-15", form: "4/A", original: "2026-09-01"), document: NSNull(),
              extra: ["price_per_share": NSNull(), "shares_after": NSNull(), "ownership": "I", "has_footnotes": false,
                      "reporting_owners": [["name": "Example Holder LLC", "roles": ["TenPercentOwner", "Director"], "title": NSNull()]]]),
    ]
    static let archives: [Row] = [
        ["quarter": "2026q3", "source_url": "https://www.sec.gov/files/structureddata/data/insider-transactions-data-sets/2026q3_form345.zip",
         "sha256": hashB, "retrieved_at": "2026-10-15T12:00:00Z"],
        ["quarter": "2026q2", "source_url": "https://www.sec.gov/files/datastandardsinnovation/data/insider-transactions-data-sets/2026q2_form345.zip",
         "sha256": String(repeating: "c", count: 64), "retrieved_at": "2026-07-10T12:00:00Z"],
    ]
    static let recent: Row = ["checked_at": "2026-11-23T10:00:00Z", "since": "2026-10-01", "examined_filings": 3, "has_unread_reports": false]

    static func body(listing: SECListing = pltr, status: String = "available", archives: [Row] = archives, transactions: [Row] = rows,
                     hasMore: Bool = true, recentCheck: Any? = recent, schema: String = "sec-insider-history-v1") -> Row {
        var value: Row = ["schema_version": schema, "status": status, "archives": archives, "transactions": transactions, "has_more": hasMore,
                          "listing": ["symbol": listing.symbol, "name": listing.name, "cik": listing.cik, "exchange": listing.exchange]]
        if let recentCheck { value["recent_check"] = recentCheck }
        return value
    }

    static func decode(_ value: Row) throws -> SECInsiderHistory {
        try ResearchJSON.decoder.decode(SECInsiderHistory.self, from: JSONSerialization.data(withJSONObject: value))
    }

    static func accepted(_ value: Row, expected: SECListing = pltr) -> Bool {
        guard let history = try? decode(value) else { return false }
        return (try? history.validate(expected: expected, now: now)) != nil
    }

    static func with(_ row: Row, _ change: Row) -> Row { row.merging(change) { _, new in new } }
    static func replacing(_ index: Int, _ change: Row) -> [Row] {
        var copy = rows
        copy[index] = with(copy[index], change)
        return copy
    }

    @MainActor static func main() async throws {
        // MARK: One good page with direct and archived rows.
        let good = try decode(body())
        try good.validate(expected: pltr, now: now)
        precondition(good.transactions.map(\.isDirect) == [true, true, false])
        precondition(SECInsiderText.Filter.allCases.map { option in good.transactions.filter(option.includes).count } == [3, 2, 1])
        let sale = good.transactions[0], amended = good.transactions[2]
        precondition(SECInsiderText.kind(sale) == "Sale" && SECInsiderText.kind(amended) == "Purchase")
        precondition(SECInsiderText.reporters(sale) == "Example Officer" && SECInsiderText.role(sale.reportingOwners[0]) == "Officer · Chief Financial Officer")
        precondition(SECInsiderText.role(amended.reportingOwners[0]) == "10% owner, Director")
        precondition(SECInsiderText.price(sale) == "175.25 per share as reported" && SECInsiderText.price(amended) == nil, "no guessed currency")
        precondition(SECInsiderText.ownership(sale) == "Direct ownership" && SECInsiderText.ownership(amended) == "Indirect ownership")
        precondition(SECInsiderText.flags(sale) == ["Rule 10b5-1 plan box checked"])
        precondition(SECInsiderText.flags(amended) == ["Amended (Form 4/A) · original filed 2026-09-01"])
        precondition(SECInsiderText.source(sale) == "Read from the original Form 4" && SECInsiderText.source(amended) == "SEC quarterly data set")
        precondition(sale.securityTitle == "Class A Common Stock", "the as-filed title, not the listed class")
        precondition(pltr.originalURL(sale.filing.sourceUrl, accession: sale.filing.accession)?.lastPathComponent == "0001321655-26-000090-index.htm")

        // MARK: Coverage wording.
        precondition(SECInsiderText.coverage(good, clock: { $0 }) == [
            "SEC quarterly data sets Q2 2026 to Q3 2026, latest retrieved 2026-10-15T12:00:00Z.",
            "Original Form 4 filings since 2026-10-01 checked 2026-11-23T10:00:00Z.",
            "Showing the latest 40 qualifying transactions. Older ones in these data sets aren’t shown.",
        ])
        let unread = try decode(body(hasMore: false, recentCheck: with(recent, ["has_unread_reports": true])))
        try unread.validate(expected: pltr, now: now)
        precondition(SECInsiderText.coverage(unread, clock: { $0 }).last == "Some newer filings haven’t been read yet, so recent coverage is incomplete.")
        let archiveOnly = try decode(body(archives: [archives[0]], transactions: [rows[2]], hasMore: false, recentCheck: nil))
        try archiveOnly.validate(expected: pltr, now: now)
        precondition(SECInsiderText.coverage(archiveOnly, clock: { $0 }) == [
            "SEC quarterly data set for Q3 2026, retrieved 2026-10-15T12:00:00Z.",
            "Filings since 2026-10-01 haven’t been checked yet, so the newest reports may be missing.",
        ])
        let empty = try decode(body(transactions: [], hasMore: false))
        try empty.validate(expected: pltr, now: now)
        precondition(empty.transactions.isEmpty && empty.status == .available)
        let unavailable = try decode(body(status: "unavailable", archives: [], transactions: [], hasMore: false, recentCheck: nil))
        try unavailable.validate(expected: pltr, now: now)

        // MARK: Rejections.
        func listing(_ symbol: String = "PLTR", name: String = pltr.name, cik: String = "0001321655", exchange: String = "Nasdaq") -> SECListing {
            .init(symbol: symbol, name: name, cik: cik, exchange: exchange)
        }
        // Valid apart from their count: same-length IDs in descending order, and 13 distinct consecutive quarters.
        func page(_ count: Int) -> [Row] { (0..<count).map { trade("0001321655-26-000090:xml-\(1040 - $0)", day: "2026-11-18") } }
        func quarters(_ count: Int) -> [Row] {
            (0..<count).map { index -> Row in
                let ordinal = 2026 * 4 + 2 - index
                let quarter = "\(ordinal / 4)q\(ordinal % 4 + 1)"
                return ["quarter": quarter, "sha256": hashB, "retrieved_at": "2026-10-15T12:00:00Z",
                        "source_url": "https://www.sec.gov/files/structureddata/data/insider-transactions-data-sets/\(quarter)_form345.zip"]
            }
        }
        precondition(accepted(body(transactions: page(40))), "a full page of 40 is valid")
        precondition(accepted(body(archives: quarters(12))), "12 archives are valid")
        let duplicateHash = [rows[0], rows[1], with(rows[2], ["id": "0001321655-26-000050:xml-1",
                                                          "document": with(directDocument, ["source_url": folder + "000132165526000050/form4.xml"])])]
        let invalid: [(String, Row)] = [
            ("another ticker", body(listing: listing("PLTX"))),
            ("another CIK", body(listing: listing(cik: "0000320193"))),
            ("another venue", body(listing: listing(exchange: "NYSE"))),
            ("another name", body(listing: listing(name: "Palantir"))),
            ("schema", body(schema: "sec-insider-history-v2")),
            ("unavailable with rows", body(status: "unavailable")),
            ("available without archives", body(archives: [], transactions: [], recentCheck: nil)),
            ("13 archives", body(archives: quarters(13))),
            ("duplicate archive", body(archives: [archives[0], archives[0]])),
            ("unordered archives", body(archives: [archives[1], archives[0]], recentCheck: nil)),
            ("unofficial archive", body(archives: [with(archives[0], ["source_url": "https://example.com/2026q3_form345.zip"]), archives[1]])),
            ("archive for another quarter", body(archives: [with(archives[0], ["source_url": (archives[1]["source_url"] as! String)]), archives[1]])),
            ("archive hash", body(archives: [with(archives[0], ["sha256": "ABC"]), archives[1]])),
            ("archive read before quarter end", body(archives: [with(archives[0], ["retrieved_at": "2026-09-30T23:00:00Z"]), archives[1]])),
            ("archive read in the future", body(archives: [with(archives[0], ["retrieved_at": "2026-11-24T12:00:00Z"]), archives[1]])),
            ("41 transactions", body(transactions: page(41))),
            ("duplicate row", body(transactions: [rows[0], rows[0], rows[2]])),
            ("unordered rows", body(transactions: [rows[2], rows[0], rows[1]])),
            ("row from another accession", body(transactions: replacing(2, ["id": "0001321655-26-000051:123456"]))),
            ("bad row id", body(transactions: replacing(2, ["id": "0001321655-26-000050:abc"]))),
            ("xml row zero", body(transactions: replacing(1, ["id": "0001321655-26-000090:xml-0"]))),
            ("grant code", body(transactions: replacing(0, ["code": "A"]))),
            ("form 5", body(transactions: replacing(2, ["filing": filing("0001321655-26-000050", filed: "2026-09-15", form: "5")]))),
            ("traded after filing", body(transactions: replacing(2, ["transaction_date": "2026-09-16"]))),
            ("future filing", body(transactions: [trade("0001321655-26-000099:xml-1", day: "2026-11-23",
                                                        filing: filing("0001321655-26-000099", filed: "2026-11-25"),
                                                        document: with(directDocument, ["source_url": folder + "000132165526000099/form4.xml", "sha256": hashB,
                                                                                        "retrieved_at": "2026-11-23T11:00:00Z"]))])),
            ("another issuer's filing link", body(transactions: replacing(2, ["filing": with(filing("0001321655-26-000050", filed: "2026-09-15", form: "4/A", original: "2026-09-01"),
                                                                                             ["source_url": "https://www.sec.gov/Archives/edgar/data/320193/000132165526000050/0001321655-26-000050-index.htm"])]))),
            ("primary document instead of index", body(transactions: replacing(2, ["filing": with(filing("0001321655-26-000050", filed: "2026-09-15", form: "4/A", original: "2026-09-01"),
                                                                                                  ["source_url": folder + "000132165526000050/form4.xml"])]))),
            ("zero shares", body(transactions: replacing(2, ["shares": "0"]))),
            ("negative shares", body(transactions: replacing(2, ["shares": "-1"]))),
            ("exponent shares", body(transactions: replacing(2, ["shares": "1e3"]))),
            ("bad price", body(transactions: replacing(0, ["price_per_share": "$175"]))),
            ("unknown ownership", body(transactions: replacing(0, ["ownership": "X"]))),
            ("no owners", body(transactions: replacing(2, ["reporting_owners": []]))),
            ("21 owners", body(transactions: replacing(2, ["reporting_owners": Array(repeating: owner, count: 21)]))),
            ("unknown role", body(transactions: replacing(2, ["reporting_owners": [with(owner, ["roles": ["Trader"]])]]))),
            ("blank owner", body(transactions: replacing(2, ["reporting_owners": [with(owner, ["name": " "])]]))),
            ("blank security title", body(transactions: replacing(2, ["security_title": ""]))),
            ("original date on a Form 4", body(transactions: replacing(2, ["filing": filing("0001321655-26-000050", filed: "2026-09-15", original: "2026-09-01")]))),
            ("original date after filing", body(transactions: replacing(2, ["filing": filing("0001321655-26-000050", filed: "2026-09-15", form: "4/A", original: "2026-09-20")]))),
            ("direct row without document", body(transactions: [rows[0].filter { $0.key != "document" }, rows[1].filter { $0.key != "document" }, rows[2]])),
            ("archived row with document", body(transactions: replacing(2, ["document": with(directDocument, ["source_url": folder + "000132165526000050/form4.xml", "sha256": hashB])]))),
            ("document in another accession folder", body(transactions: [with(rows[0], ["document": with(directDocument, ["source_url": folder + "000132165526000091/form4.xml"])]),
                                                                        with(rows[1], ["document": with(directDocument, ["source_url": folder + "000132165526000091/form4.xml"])]), rows[2]])),
            ("document not XML", body(transactions: [with(rows[0], ["document": with(directDocument, ["source_url": folder + "000132165526000090/form4.htm"])]),
                                                    with(rows[1], ["document": with(directDocument, ["source_url": folder + "000132165526000090/form4.htm"])]), rows[2]])),
            ("document hash", body(transactions: [with(rows[0], ["document": with(directDocument, ["sha256": "x"])]), with(rows[1], ["document": with(directDocument, ["sha256": "x"])]), rows[2]])),
            ("document read before filing", body(transactions: [with(rows[0], ["document": with(directDocument, ["retrieved_at": "2026-11-19T00:00:00Z"])]),
                                                               with(rows[1], ["document": with(directDocument, ["retrieved_at": "2026-11-19T00:00:00Z"])]), rows[2]])),
            ("two filings with one hash", body(transactions: duplicateHash)),
            ("one accession with two documents", body(transactions: [rows[0], with(rows[1], ["document": with(directDocument, ["sha256": hashB])]), rows[2]])),
            ("one accession with two filings", body(transactions: [rows[0], with(rows[1], ["filing": with(directFiling, ["scheduled_plan": false])]), rows[2]])),
            ("check since another quarter", body(recentCheck: with(recent, ["since": "2026-07-01"]))),
            ("check before its window", body(recentCheck: with(recent, ["checked_at": "2026-09-30T00:00:00Z"]))),
            ("negative examined", body(recentCheck: with(recent, ["examined_filings": -1]))),
        ]
        for (name, value) in invalid { precondition(!accepted(value), "accepted invalid insider history: \(name)") }

        // MARK: Transport: exact query, older server, failure.
        let client = try OwnerResearchAPIClient(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "f", count: 64),
                                                session: OwnerResearchTransport.makeSession(protocolClasses: [InsiderStubProtocol.self]))
        InsiderStubProtocol.body = try JSONSerialization.data(withJSONObject: body())
        let read = try await client.listingInsider(pltr)
        precondition(read?.transactions.count == 3)
        let url = URLComponents(url: InsiderStubProtocol.requests.last!.url!, resolvingAgainstBaseURL: false)!
        precondition(InsiderStubProtocol.requests.last?.httpMethod == "GET" && url.path == "/owner/v1/listing-insider"
                     && url.queryItems?.map { "\($0.name)=\($0.value ?? "")" } == ["symbol=PLTR", "cik=0001321655", "exchange=Nasdaq"])
        InsiderStubProtocol.body = try JSONSerialization.data(withJSONObject: body(listing: listing(exchange: "NYSE")))
        do { _ = try await client.listingInsider(pltr); preconditionFailure("another venue") } catch {}
        InsiderStubProtocol.status = 404
        InsiderStubProtocol.body = Data(#"{"error":"SEC ownership history is not configured."}"#.utf8)
        let missing = try await client.listingInsider(pltr)
        precondition(missing == nil, "no source or older server")
        InsiderStubProtocol.status = 503
        do { _ = try await client.listingInsider(pltr); preconditionFailure("503 is a failure") } catch {}
        InsiderStubProtocol.status = 200

        // MARK: Store: session scope, stale reads and exact curated resolution.
        var answer: SECInsiderHistory? = good
        var delay: Duration = .zero
        var searchResult: [SECListing] = []
        var reads = 0
        let files = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: files) }
        let store = OwnerResearchStore(files: ResearchFileStore(directory: files), now: { now }, factory: { _, _ in
            OwnerResearchLoaders(companies: { ResearchCompany.initial }, drafts: { _ in throw OwnerResearchError.offline },
                                 draft: { _, _ in throw OwnerResearchError.offline },
                                 secListingSearch: { _ in
                                     try ResearchJSON.decoder.decode(SECListingSearchReceipt.self, from: JSONSerialization.data(withJSONObject: [
                                         "schema_version": "sec-listing-search-v1", "status": "available", "retrieved_at": "2026-11-23T11:00:00Z",
                                         "listings": searchResult.map { ["symbol": $0.symbol, "name": $0.name, "cik": $0.cik, "exchange": $0.exchange] },
                                     ]))
                                 },
                                 listingInsider: { _ in
                                     reads += 1
                                     let value = answer
                                     try await Task.sleep(for: delay)
                                     return value
                                 })
        })
        let before = try await store.readListingInsider(pltr)
        precondition(before == nil && reads == 0, "nothing is read while disconnected")
        try store.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "e", count: 64))
        for _ in 0..<200 where !store.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        let fromStore = try await store.readListingInsider(pltr)
        precondition(fromStore?.transactions.count == 3 && reads == 1)
        do { _ = try await store.readListingInsider(listing(exchange: "NYSE")); preconditionFailure("response for another listing") } catch {}
        answer = nil
        let none = try await store.readListingInsider(pltr)
        precondition(none == nil)
        answer = good
        delay = .milliseconds(150)
        let stale = Task { try await store.readListingInsider(pltr) }
        try await Task.sleep(for: .milliseconds(30))
        store.disconnect()
        do { _ = try await stale.value; preconditionFailure("stale read crossed a disconnect") } catch is CancellationError {}
        try store.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "e", count: 64))
        for _ in 0..<200 where !store.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        let switching = Task { try await store.readListingInsider(pltr) }
        try await Task.sleep(for: .milliseconds(30))
        store.disconnect()
        try store.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "e", count: 64))
        for _ in 0..<200 where !store.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        do { _ = try await switching.value; preconditionFailure("stale read crossed a session switch") } catch is CancellationError {}
        delay = .zero

        let goog = ResearchCompany.initial.first { $0.symbol == "GOOG" }!
        let googListing = SECListing(symbol: "GOOG", name: "Alphabet Inc.", cik: goog.cik, exchange: "Nasdaq")
        let googlListing = SECListing(symbol: "GOOGL", name: "Alphabet Inc.", cik: goog.cik, exchange: "Nasdaq")
        searchResult = [googlListing, googListing]
        let resolved = try await store.exactListing(for: goog)
        precondition(resolved == googListing, "the exact class and CIK, never the sibling share class")
        searchResult = [googlListing]
        let otherClass = try await store.exactListing(for: goog)
        precondition(otherClass == nil)
        searchResult = [SECListing(symbol: "GOOG", name: "Another issuer", cik: "0000000001", exchange: "Nasdaq")]
        let otherIssuer = try await store.exactListing(for: goog)
        precondition(otherIssuer == nil)
        searchResult = [googListing, SECListing(symbol: "GOOG", name: "Alphabet Inc.", cik: goog.cik, exchange: "NYSE")]
        let ambiguous = try await store.exactListing(for: goog)
        precondition(ambiguous == nil, "two venues for one ticker aren't guessed")

        print("SEC insider history: good page (direct XML and archived rows), filters, plain labels without a guessed currency, coverage wording, \(invalid.count) rejections, exact GET query, 404 and 503, session-scoped and stale reads, and exact curated listing resolution passed.")
    }
}
