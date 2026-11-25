import Foundation

// This runner uses authored Python owner fixtures and an in-memory URLProtocol.
// No source/model network, real token, operator file or app persistence is used.
private final class OwnerOfflineHTTP: URLProtocol {
    static var data = Data()
    static var status = 200
    static var rejectedIssuerSymbols = Set<String>()
    static var mime = "application/json"
    static var responseURL: URL?
    static var captured: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.captured.append(request)
        let issuerSymbols = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "symbols" })?.value?.split(separator: ",").map(String.init) ?? []
        let unsupportedPublisher = !Self.rejectedIssuerSymbols.isDisjoint(with: issuerSymbols)
        let response = HTTPURLResponse(url: Self.responseURL ?? request.url!, statusCode: unsupportedPublisher ? 400 : Self.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": Self.mime, "Set-Cookie": "discard=private; Path=/", "Cache-Control": "public, max-age=3600"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
        client?.urlProtocol(self, didLoad: Self.data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct OwnerAPICheck {
    static func main() async throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let original = try Data(contentsOf: directory.appendingPathComponent("draft.json"))
        let list = try Data(contentsOf: directory.appendingPathComponent("drafts.json"))
        let catalog = try Data(contentsOf: directory.appendingPathComponent("companies.json"))
        let clock = Date()
        var count = 0
        func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1 }
        func decode(_ data: Data) throws -> OwnerDraft { try ResearchJSON.decoder.decode(OwnerDraft.self, from: data) }
        func accepted(_ data: Data) -> Bool {
            guard let draft = try? decode(data) else { return false }
            return (try? OwnerResearchValidator.validate(draft, now: clock)) != nil
        }
        func changed(_ label: String, _ mutation: (inout [String: Any]) -> Void) throws {
            var json = try JSONSerialization.jsonObject(with: original) as! [String: Any]
            mutation(&json)
            check(!accepted(try JSONSerialization.data(withJSONObject: json)), label)
        }
        let pacific = TimeZone(identifier: "America/Los_Angeles")!, english = Locale(identifier: "en_US_POSIX")
        let autumn = ResearchDate.displayWithTimeZone("2026-10-29T00:29:06Z", timeZone: pacific, locale: english)
        check(autumn.contains("Oct 28, 2026") && autumn.contains("5:29") && autumn.hasSuffix("PDT"),
              "Source instant west of UTC shows the previous date with its daylight zone")
        let winter = ResearchDate.displayWithTimeZone("2026-11-20T02:45:00Z", timeZone: pacific, locale: english)
        check(winter.contains("Nov 19, 2026") && winter.contains("6:45") && winter.hasSuffix("PST"),
              "Retrieval instant shows its own standard zone after the DST change")
        check(ResearchDate.displayWithTimeZone("2026-10-29", timeZone: pacific, locale: english) == ResearchDate.display("2026-10-29"),
              "A filing calendar date never gains an invented time or zone")
        check(ResearchDate.displayWithTimeZone("not-a-time", timeZone: pacific, locale: english) == "not-a-time",
              "Unknown display clock remains the supplied string")
        let value = try decode(original)
        check(accepted(original), "Python saved/reopened owner fixture accepts")
        check(value.reviewStatus == "not_verified" && value.publicationStatus == "unpublished" && value.access == "private_owner", "Independent private statuses retained")
        check(value.provenance.policyVersion == "research-core-v4", "Current indexed-generation policy is explicitly supported")
        check(!value.sources[0].permissions.excerptDisplay && !value.sources[0].permissions.derivativeDisplay, "No public display grants invented")
        check(value.comparisons[0].result == "20.00" && value.comparisons[0].current.scale == "1000000", "Exact arithmetic and scale")
        check(value.draft.facts[0].citations[0].sourceVersion == value.sources[0].sourceVersion && !value.unknowns.isEmpty, "Citations/unknowns preserved")
        let local = try JSONEncoder().encode(value)
        let restored = try JSONDecoder().decode(OwnerDraft.self, from: local)
        try OwnerResearchValidator.validate(restored, expectedSymbol: value.company.symbol, expectedVersionID: value.versionId, now: clock)
        check(restored == value, "Independent owner Codable roundtrip retains status, null expiry, full source and comparisons")
        check(!String(decoding: local, as: UTF8.self).contains("sessionToken"), "No token field in saved DTO")
        check((try? OwnerResearchValidator.validate(value, expectedSymbol: "MSFT", now: clock)) == nil, "Wrong requested symbol refuses")
        check((try? OwnerResearchValidator.validate(value, expectedVersionID: "research:"+String(repeating:"0", count:64), now: clock)) == nil, "Wrong requested version refuses")
        try changed("Unknown top-level field rejects") { $0["reviewer"] = "invented" }
        try changed("Missing status rejects") { $0.removeValue(forKey: "review_status") }
        try changed("Published identity cannot enter private draft decoder") { $0["publication_status"] = "published" }
        try changed("Claimed review refuses") { $0["review_status"] = "approved" }
        try changed("Future server clock refuses") { $0["inspected_at"] = "2030-11-19T20:00:00Z" }
        try changed("Invalid clock calendar refuses") { $0["inspected_at"] = "2026-11-31T20:00:00Z" }
        try changed("Clock fraction cannot exceed timestamp bound") { $0["inspected_at"] = "2026-11-19T19:00:00." + String(repeating: "0", count:100) + "Z" }
        try changed("Packet/provenance hash mismatch refuses") { $0["packet_hash"] = String(repeating:"0", count:64) }
        for unsupported in ["research-core-v5", "research-core-v4 "] {
            try changed("Only exact approved owner policy versions accept") {
                var provenance = $0["provenance"] as! [String:Any]; provenance["policy_version"] = unsupported; $0["provenance"] = provenance
            }
        }
        for legacy in ["research-core-v1", "research-core-v2", "research-core-v3"] {
            var json = try JSONSerialization.jsonObject(with:original) as! [String:Any]
            var provenance = json["provenance"] as! [String:Any]; provenance["policy_version"] = legacy; json["provenance"] = provenance
            check(accepted(try JSONSerialization.data(withJSONObject:json)), "Historical owner policy remains supported")
        }
        try changed("Source expiry must remain explicit") {
            var sources = $0["sources"] as! [[String:Any]]; var permission = sources[0]["permissions"] as! [String:Any]
            permission.removeValue(forKey:"expires_at"); sources[0]["permissions"] = permission; $0["sources"] = sources
        }
        try changed("Expired source refuses cached fulltext") {
            var sources = $0["sources"] as! [[String:Any]]; var permission = sources[0]["permissions"] as! [String:Any]
            permission["expires_at"] = "2026-11-19T00:00:00Z"; sources[0]["permissions"] = permission; $0["sources"] = sources
        }
        try changed("Unknown nested permission rejects") {
            var sources = $0["sources"] as! [[String:Any]]; var permission = sources[0]["permissions"] as! [String:Any]
            permission["public_license"] = true; sources[0]["permissions"] = permission; $0["sources"] = sources
        }
        try changed("Foreign source issuer refuses") {
            var sources = $0["sources"] as! [[String:Any]]
            sources[0]["url"] = "https://www.sec.gov/Archives/edgar/data/789019/000104581026999999/fictional.htm"; $0["sources"] = sources
        }
        try changed("Unknown company fields reject") { var company = $0["company"] as! [String:Any]; company["price"] = 1; $0["company"] = company }
        try changed("Metadata cannot impersonate acquired source") { var sources = $0["sources"] as! [[String:Any]]; sources[0]["acquisition"] = "metadata_only"; $0["sources"] = sources }
        try changed("Missing citation source version refuses") {
            var draft = $0["draft"] as! [String:Any]; var facts = draft["facts"] as! [[String:Any]]; var citations = facts[0]["citations"] as! [[String:Any]]
            citations[0]["source_version"] = "other-version"; facts[0]["citations"] = citations; draft["facts"] = facts; $0["draft"] = draft
        }
        try changed("Absent exact quote refuses") {
            var draft = $0["draft"] as! [String:Any]; var facts = draft["facts"] as! [[String:Any]]; var citations = facts[0]["citations"] as! [[String:Any]]
            citations[0]["quote"] = "Not in the source"; facts[0]["citations"] = citations; draft["facts"] = facts; $0["draft"] = draft
        }
        try changed("Summary must be exact extractive fact") { var draft = $0["draft"] as! [String:Any]; draft["summary"] = "Invented summary"; $0["draft"] = draft }
        try changed("Qualifiers cannot disappear") {
            var draft = $0["draft"] as! [String:Any]; var interpretations = draft["interpretations"] as! [[String:Any]]
            interpretations[0]["qualifier"] = ""; draft["interpretations"] = interpretations; $0["draft"] = draft
        }
        for (key, invalid) in [("result", "19.99"), ("result", "20"), ("result", "-0.00"), ("formula", "invented"), ("rounding", "half_up")] {
            try changed("Comparison \(key) \(invalid) refuses") { var values = $0["comparisons"] as! [[String:Any]]; values[0][key] = invalid; $0["comparisons"] = values }
        }
        for invalid in ["1e3", "+120", "120.00000", "-0", "999999999999999"] {
            try changed("Figure invalid exact token refuses") {
                var values = $0["comparisons"] as! [[String:Any]]; var current = values[0]["current"] as! [String:Any]
                current["value"] = invalid; values[0]["current"] = current; $0["comparisons"] = values
            }
        }
        try changed("UTC source publication day controls fiscal period") {
            var sources = $0["sources"] as! [[String:Any]]; sources[0]["published_at"] = "2026-09-30T00:30:00+14:00"; $0["sources"] = sources
        }
        // Company CIK comes from the closed DTO; no eight-ticker whitelist.
        for symbol in ["GOOG", "TSM", "ANT"] {
            var json = try JSONSerialization.jsonObject(with: original) as! [String: Any]
            var company = json["company"] as! [String:Any]; company["symbol"] = symbol; json["company"] = company
            check(accepted(try JSONSerialization.data(withJSONObject: json)), "Dynamic registry symbol accepts with bound issuer data")
        }
        let listed = try ResearchJSON.decoder.decode(OwnerDraftListResponse.self, from: list)
        try OwnerResearchValidator.validate(listed, expectedSymbol: "NVDA", now: clock)
        check(listed.items[0].versionId == value.versionId, "List binds exact saved version")
        let companies = try ResearchJSON.decoder.decode(OwnerCompaniesResponse.self, from: catalog)
        try OwnerResearchValidator.validate(companies)
        check(companies.companies.contains { $0.symbol == "NVDA" }, "Catalog independently decodes")

        let session = OwnerResearchTransport.makeSession(protocolClasses: [OwnerOfflineHTTP.self])
        let configuration = session.configuration
        check(configuration.httpCookieStorage == nil && !configuration.httpShouldSetCookies && configuration.urlCredentialStorage == nil && configuration.urlCache == nil && configuration.requestCachePolicy == .reloadIgnoringLocalCacheData, "Shipping private transport has no cookie/credential/cache store")
        check(configuration.timeoutIntervalForRequest == 15 && configuration.timeoutIntervalForResource == 20, "Private request and total resource deadlines are bounded")
        let token = String(repeating: "b", count:64) // Authored fixture token only.
        let api = try OwnerResearchAPIClient(address: "http://127.0.0.1:8788", sessionToken: token, session: session)
        OwnerOfflineHTTP.data = original
        let received = try await api.draft(symbol: "NVDA", versionID: value.versionId)
        check(received == value, "Production owner API decodes and validates actual Python projection")
        OwnerOfflineHTTP.data = list
        _ = try await api.drafts(symbol: "NVDA")
        OwnerOfflineHTTP.data = catalog
        _ = try await api.companies()
        check(OwnerOfflineHTTP.captured.count == 3 && OwnerOfflineHTTP.captured.allSatisfy { $0.value(forHTTPHeaderField:"Authorization") == "Bearer "+token && $0.value(forHTTPHeaderField:"Cookie") == nil && $0.url?.absoluteString.contains(token) == false }, "Token is header-only on scoped requests; no cookies")

        let issuer = value.company.researchCompany
        let calendarIssuer = companies.companies.first { $0.symbol == "NVDA" }!.researchCompany
        OwnerOfflineHTTP.data = try JSONSerialization.data(withJSONObject: [
            "schema_version": "financial-history-v1", "symbol": calendarIssuer.symbol, "cik": calendarIssuer.cik,
            "status": "unavailable", "retrieved_at": NSNull(),
            "source_url": "https://data.sec.gov/api/xbrl/companyfacts/CIK\(calendarIssuer.cik).json",
            "metrics": OwnerFinancialHistory.Metric.ID.core.map { metric in
                ["id": metric.rawValue, "label": metric.label, "status": "unavailable", "accounting_basis": NSNull(),
                 "taxonomy": NSNull(), "concept": NSNull(), "unit": NSNull(), "annual": [], "quarterly": []] as [String: Any]
            },
        ])
        let oldFinancials = try await api.financialHistory(company: calendarIssuer, depth: .extended)
        let financialRequest = OwnerOfflineHTTP.captured.last!
        check(oldFinancials.earningsReleases == nil && financialRequest.value(forHTTPHeaderField: "Kea-Earnings-Archive") == "2"
              && financialRequest.value(forHTTPHeaderField: "Kea-Microsoft-Earnings") == "1"
              && financialRequest.value(forHTTPHeaderField: "Kea-Financial-History") == "2"
              && financialRequest.url?.query == "symbol=NVDA&history=extended", "Financials capabilities preserve the existing route and accept older responses")

        let clockFormatter = ISO8601DateFormatter()
        let when = clockFormatter.string(from: clock.addingTimeInterval(86_400))
        let checkedAt = clockFormatter.string(from: clock)
        let avgoSource: [String: Any] = ["symbol": "AVGO", "source_url": IssuerCalendarReceipt.sourcesBySymbol["AVGO"]!,
                                          "status": "checked", "checked_at": checkedAt]
        let amdSource: [String: Any] = ["symbol": "AMD", "source_url": IssuerCalendarReceipt.sourcesBySymbol["AMD"]!,
                                         "status": "checked", "checked_at": checkedAt]
        let avgoEvent: [String: Any] = ["id": "avgo-fy2026-q4-call", "symbol": "AVGO", "kind": "earnings_call",
                                         "starts_at": when, "period_end": NSNull(), "fiscal_period": "Fiscal 2026 · Q4",
                                         "source_url": "https://investors.broadcom.com/events/event-details/fictional-test-call"]
        func calendarFixture(_ sources: [[String: Any]], _ events: [[String: Any]]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["schema_version": "issuer-calendar-v1", "sources": sources, "events": events])
        }
        OwnerOfflineHTTP.data = try calendarFixture([amdSource, avgoSource], [avgoEvent])
        let confirmed = try await api.reportingCalendar(symbols: ["AVGO", "AMD"])
        check(confirmed?.sources.count == 2 && confirmed?.events.first?.id == "avgo-fy2026-q4-call"
              && OwnerOfflineHTTP.captured.last?.url?.path == "/owner/v1/reporting-calendar"
              && OwnerOfflineHTTP.captured.last?.url?.query == "symbols=AMD,AVGO", "Native calendar accepts a confirmed call and a checked empty issuer")
        for invalid in [
            try calendarFixture([amdSource], [avgoEvent]),
            try calendarFixture([amdSource, avgoSource.merging(["status": "unavailable"]) { _, new in new }], [avgoEvent]),
            try calendarFixture([amdSource, avgoSource], [avgoEvent.merging(["source_url": "https://example.org/event"]) { _, new in new }]),
            try calendarFixture([amdSource, avgoSource], [avgoEvent, avgoEvent]),
        ] {
            OwnerOfflineHTTP.data = invalid
            var rejected = false
            do { _ = try await api.reportingCalendar(symbols: ["AVGO", "AMD"]) }
            catch OwnerResearchError.invalidResponse { rejected = true }
            check(rejected, "Native calendar rejects a mismatched issuer, source, state or duplicate event")
        }
        OwnerOfflineHTTP.status = 404
        let oldCalendar = try await api.reportingCalendar(symbols: ["AMD"])
        check(oldCalendar == nil, "An older server leaves the confirmed calendar connector unavailable")
        OwnerOfflineHTTP.status = 200

        let event = "sec:\(issuer.cik):0001045810-26-999999"
        let item: [String: Any] = [
            "symbol": issuer.symbol, "event_id": event, "form": "10-Q",
            "published_at": value.sources[0].publishedAt, "source_url": value.sources[0].url,
            "status": "ready", "version_id": value.versionId,
        ]
        let watch: [String: Any] = [
            "schema_version": "owner-filing-watch-v1", "status": "active",
            "last_checked_at": value.inspectedAt, "next_check_at": NSNull(), "budget_status": "exhausted",
            "issuers": [["cik": issuer.cik, "symbols": [issuer.symbol], "state": "quiet", "checked_at": value.inspectedAt]],
            "items": [item],
        ]
        OwnerOfflineHTTP.data = try JSONSerialization.data(withJSONObject: watch)
        let automatic = try await api.filingWatch()
        try automatic?.validate(companies: [issuer], now: clock)
        let request = OwnerOfflineHTTP.captured.last
        check(request?.httpMethod == "GET" && request?.url?.path == "/owner/v1/filing-watch" &&
              request?.url?.query == nil && request?.httpBody == nil &&
              request?.value(forHTTPHeaderField: "Authorization") == "Bearer " + token,
              "Automatic filings read uses the private read-only transport")
        var matchingJSON = try JSONSerialization.jsonObject(with: original) as! [String: Any]
        matchingJSON["event_id"] = event
        let matchingDraft = try decode(JSONSerialization.data(withJSONObject: matchingJSON))
        check(automatic?.newestReady?.matches(matchingDraft, issuer: issuer) == true && automatic?.budgetStatus == "exhausted",
              "Ready filing and exact version are bound to the verified issuer")
        check(automatic?.newestReady?.matches(value, issuer: issuer) == false, "The same version for a different event cannot supply a filing summary")
        for (key, invalid) in [("source_url", "https://www.sec.gov/Archives/edgar/data/789019/000104581026999999/fictional.htm"),
                               ("event_id", "sec:0000789019:0001045810-26-999999"),
                               ("version_id", "latest"), ("status", "queued"), ("symbol", "MSFT")] {
            var invalidItem = item
            invalidItem[key] = invalid
            var invalidWatch = watch
            invalidWatch["items"] = [invalidItem]
            let data = try JSONSerialization.data(withJSONObject: invalidWatch)
            let candidate = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: data)
            check((try? candidate.validate(companies: [issuer], now: clock)) == nil, "Automatic filing rejects inconsistent \(key)")
        }
        OwnerOfflineHTTP.status = 404
        let unsupported = try await api.filingWatch()
        check(unsupported == nil, "Older owner server can omit automatic filing watch")

        OwnerOfflineHTTP.status = 200
        let time = ISO8601DateFormatter().string(from: clock)
        let nvidiaFeed: [String: Any] = [
            "symbol": "NVDA", "publisher": "NVIDIA Newsroom", "feed_url": "https://nvidianews.nvidia.com/cats/press_release.xml",
            "status": "available", "retrieved_at": time,
        ]
        let amdFeed: [String: Any] = [
            "symbol": "AMD", "publisher": "AMD Investor Relations", "feed_url": "https://ir.amd.com/news-events/press-releases/rss",
            "status": "available", "retrieved_at": time,
        ]
        var amdHeadline = [ "symbol": "AMD", "publisher": "AMD Investor Relations", "title": "Example issuer headline",
                            "url": "https://ir.amd.com/news-events/press-releases/detail/1/sample-release",
                            "timestamp": time, "timestamp_kind": "published" ]
        func headlineData(_ feeds: [[String: Any]], _ headlines: [[String: String]]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["schema_version": "issuer-news-v1", "sources": feeds, "items": headlines])
        }
        OwnerOfflineHTTP.data = try headlineData([amdFeed, nvidiaFeed], [amdHeadline])
        let expanded = try await api.issuerHeadlines(symbols: ["NVDA", "AMD"])
        check(expanded?.items.first?.url.host == "ir.amd.com" && OwnerOfflineHTTP.captured.last?.url?.query == "symbols=AMD,NVDA",
              "AMD shares the authenticated publisher endpoint with existing issuers")
        amdHeadline["timestamp_kind"] = "updated"
        OwnerOfflineHTTP.data = try headlineData([amdFeed], [amdHeadline])
        do { _ = try await api.issuerHeadlines(symbols: ["AMD"]); preconditionFailure("AMD update timestamp accepted") }
        catch OwnerResearchError.invalidResponse { count += 1 }
        OwnerOfflineHTTP.data = try headlineData([nvidiaFeed], [])
        OwnerOfflineHTTP.rejectedIssuerSymbols = ["AMD"]
        let olderNews = try await api.issuerHeadlines(symbols: ["NVDA", "AMD"])
        try olderNews?.validate(requested: ["NVDA", "AMD"], now: clock)
        check(olderNews?.sources.first(where: { $0.symbol == "AMD" })?.status == .unavailable
                && olderNews?.sources.first(where: { $0.symbol == "NVDA" })?.status == .available
                && OwnerOfflineHTTP.captured.suffix(2).compactMap({ $0.url?.query }) == ["symbols=AMD,NVDA", "symbols=NVDA"],
              "An older owner service still supplies the original publishers and reports AMD unavailable")
        let broadcomFeed: [String: Any] = [
            "symbol": "AVGO", "publisher": "Broadcom Investor Relations", "feed_url": "https://investors.broadcom.com/rss/news-releases.xml",
            "status": "available", "retrieved_at": time,
        ]
        let broadcomHeadline = ["symbol": "AVGO", "publisher": "Broadcom Investor Relations", "title": "Example issuer headline",
                                "url": "https://investors.broadcom.com/news-releases/news-release-details/sample-release",
                                "timestamp": time, "timestamp_kind": "published"]
        OwnerOfflineHTTP.rejectedIssuerSymbols = []
        OwnerOfflineHTTP.data = try headlineData([broadcomFeed], [broadcomHeadline])
        let broadcomNews = try await api.issuerHeadlines(symbols: ["AVGO"])
        check(broadcomNews?.items.first?.url.absoluteString == broadcomHeadline["url"], "Broadcom opens the verified publisher article")
        OwnerOfflineHTTP.rejectedIssuerSymbols = ["AVGO"]
        OwnerOfflineHTTP.data = try headlineData([amdFeed, nvidiaFeed], [])
        let previousNews = try await api.issuerHeadlines(symbols: ["AMD", "AVGO", "NVDA"])
        try previousNews?.validate(requested: ["AMD", "AVGO", "NVDA"], now: clock)
        check(previousNews?.sources.first(where: { $0.symbol == "AVGO" })?.status == .unavailable
                && previousNews?.sources.first(where: { $0.symbol == "AMD" })?.status == .available
                && OwnerOfflineHTTP.captured.suffix(2).compactMap({ $0.url?.query }) == ["symbols=AMD,AVGO,NVDA", "symbols=AMD,NVDA"],
              "A server without Broadcom still supplies AMD and NVIDIA")
        OwnerOfflineHTTP.rejectedIssuerSymbols = ["GOOG"]
        OwnerOfflineHTTP.data = try headlineData([amdFeed, broadcomFeed, nvidiaFeed], [broadcomHeadline])
        let olderGoogleNews = try await api.issuerHeadlines(symbols: ["AMD", "AVGO", "GOOG", "NVDA"])
        try olderGoogleNews?.validate(requested: ["AMD", "AVGO", "GOOG", "NVDA"], now: clock)
        check(olderGoogleNews?.items.first?.symbol == "AVGO"
                && olderGoogleNews?.sources.first(where: { $0.symbol == "GOOG" })?.status == .unavailable
                && OwnerOfflineHTTP.captured.suffix(2).compactMap({ $0.url?.query }) == ["symbols=AMD,AVGO,GOOG,NVDA", "symbols=AMD,AVGO,NVDA"],
              "A server without Google still supplies the earlier publisher set")
        let zscalerFeed: [String: Any] = [
            "symbol": "ZS", "publisher": "Zscaler Investor Relations", "feed_url": "https://ir.zscaler.com/rss/news-releases.xml",
            "status": "available", "retrieved_at": time,
        ]
        OwnerOfflineHTTP.rejectedIssuerSymbols = ["CRDO"]
        OwnerOfflineHTTP.data = try headlineData([zscalerFeed], [])
        let olderCredoNews = try await api.issuerHeadlines(symbols: ["CRDO", "ZS"])
        try olderCredoNews?.validate(requested: ["CRDO", "ZS"], now: clock)
        check(olderCredoNews?.sources.first(where: { $0.symbol == "CRDO" })?.status == .unavailable
                && olderCredoNews?.sources.first(where: { $0.symbol == "ZS" })?.status == .available
                && OwnerOfflineHTTP.captured.suffix(2).compactMap({ $0.url?.query }) == ["symbols=CRDO,ZS", "symbols=ZS"],
              "A server without Credo still returns the Zscaler publisher")
        let credoFeed: [String: Any] = [
            "symbol": "CRDO", "publisher": "Credo Investor Relations",
            "feed_url": "https://investors.credosemi.com/rss/pressrelease.aspx", "status": "available", "retrieved_at": time,
        ]
        OwnerOfflineHTTP.rejectedIssuerSymbols = ["ADSK", "WDAY"]
        OwnerOfflineHTTP.data = try headlineData([credoFeed, zscalerFeed], [])
        let softwareSymbols: Set<String> = ["ADSK", "CRDO", "WDAY", "ZS"]
        let olderSoftwareNews = try await api.issuerHeadlines(symbols: softwareSymbols)
        try olderSoftwareNews?.validate(requested: softwareSymbols, now: clock)
        check(Set(olderSoftwareNews?.sources.filter { $0.status == .available }.map(\.symbol) ?? []) == ["CRDO", "ZS"]
                && OwnerOfflineHTTP.captured.suffix(2).compactMap({ $0.url?.query }) == ["symbols=ADSK,CRDO,WDAY,ZS", "symbols=CRDO,ZS"],
              "A server without Autodesk and Workday still returns Credo and Zscaler")
        OwnerOfflineHTTP.rejectedIssuerSymbols = []

        for (status, expected) in [(401, OwnerResearchError.authenticationRequired), (404, .draftUnavailable), (302, .serverStatus(302)), (503, .serverStatus(503))] {
            OwnerOfflineHTTP.status = status; OwnerOfflineHTTP.data = Data("secret-provider-body-must-not-leak".utf8)
            do { _ = try await api.companies(); preconditionFailure("Status accepted") }
            catch let error as OwnerResearchError { check(error == expected && !error.localizedDescription.contains("secret-provider"), "Status mapping is sanitized") }
        }
        OwnerOfflineHTTP.status = 200; OwnerOfflineHTTP.mime = "text/html"
        do { _ = try await api.companies(); preconditionFailure("HTML accepted") } catch OwnerResearchError.invalidResponse { count += 1 }
        OwnerOfflineHTTP.mime = "application/json"; OwnerOfflineHTTP.data = Data(repeating:120, count:2_000_001)
        do { _ = try await api.companies(); preconditionFailure("Unbounded response accepted") } catch OwnerResearchError.invalidResponse { count += 1 }
        let emptyScreen: [String: Any] = ["schema_version": "sec-reported-screen-v2", "metric": "revenue_growth",
            "period": "quarterly", "catalog_retrieved_at": time, "as_of": time, "oldest_period_end": "2026-07-01",
            "archived_issuers": 0, "considered_issuers": 0, "evaluated_listed": 0, "matched": 0, "results": []]
        OwnerOfflineHTTP.data = try JSONSerialization.data(withJSONObject: emptyScreen)
        let screen = try await api.reportedStockScreen(metric: .revenueGrowth, period: .quarterly)
        check(screen?.results.isEmpty == true && OwnerOfflineHTTP.captured.last?.value(forHTTPHeaderField: "Kea-Revenue-Concepts") == "2"
                && OwnerOfflineHTTP.captured.last?.value(forHTTPHeaderField: "Kea-Stock-Screen") == "2",
              "The current stock screener requests explicit issuer revenue definitions without changing its screen schema")
        try await checkSECListings(api, clock: clock, token: token)
        try await checkBrokerage(api, clock: clock, token: token)
        try await checkBrokerageHistory(api, clock: clock, token: token)
        try await checkAnalysts(api, clock: clock, token: token)
        try await checkHeldListings(api, clock: clock, token: token)
        try await checkQuoteBatch(api, clock: clock, token: token)
        let delegate = OwnerResearchTransport()
        let target = URLRequest(url: URL(string:"https://attacker.invalid/private")!)
        let task = session.dataTask(with: target)
        var redirected = true
        delegate.urlSession(session, task:task, willPerformHTTPRedirection: HTTPURLResponse(url:target.url!, statusCode:302, httpVersion:nil, headerFields:nil)!, newRequest:target) { redirected = $0 != nil }
        check(!redirected && session.delegate is OwnerResearchTransport, "Shipping delegate refuses bearer-token redirects")
        task.cancel()
        for address in ["http://attacker.invalid", "https://reader.invalid", "http://localhost:8788/path", "http://user@localhost:8788", "http://localhost:8788?token=bad", "http://127.0.0.1:0", "http://localhost:8788\n"] {
            check((try? OwnerResearchAPIClient(address:address, sessionToken:token)) == nil, "Invalid/private remote connection refuses before request")
        }
        print("PASS: \(count) private-owner model/clock/evidence/Decimal/transport checks; no network or paid calls.")
    }
    private static func checkBrokerage(_ api: OwnerResearchAPIClient, clock: Date, token: String) async throws {
        let stamp = ISO8601DateFormatter().string(from: clock)
        let opaqueA = String(repeating: "a", count: 64), opaqueB = String(repeating: "b", count: 64)
        let stock: [String:Any] = ["id":"a6c799cf-6037-46e7-9d33-ee59ced0890b", "kind":"stock",
            "ticker":"GOOGL", "name":"Alphabet Class A", "exchange":"XNAS",
            "quantity":"-2.125", "average_cost":"113.123456789012", "currency":"USD"]
        let first: [String:Any] = ["id":opaqueA, "name":"First example", "positions_as_of":stamp, "cash_as_of":NSNull(),
            "positions":[stock], "cash":[["currency":"CAD", "amount":NSNull()], ["currency":"USD", "amount":"-9.25"]], "unsupported_positions":1]
        let second: [String:Any] = ["id":opaqueB, "name":"Second example", "positions_as_of":NSNull(), "cash_as_of":NSNull(),
            "positions":[stock.merging(["exchange":NSNull(),"quantity":"0.000000000001"]) { _, next in next }], "cash":NSNull(), "unsupported_positions":0]
        func give(_ accounts: [[String:Any]], status: String = "available") throws {
            OwnerOfflineHTTP.status = 200
            OwnerOfflineHTTP.data = try JSONSerialization.data(withJSONObject: ["schema_version":"brokerage-portfolio-v1",
                "status":status, "source":status == "not_configured" ? NSNull() : "SnapTrade", "retrieved_at":stamp, "accounts":accounts] as [String:Any])
        }
        try give([first, second])
        guard let snapshot = try await api.brokeragePortfolio(), let listed = snapshot.accounts[0].positions?.first,
              let missingVenue = snapshot.accounts[1].positions?.first, let request = OwnerOfflineHTTP.captured.last else { preconditionFailure() }
        precondition(request.httpMethod == "GET" && request.url?.path == "/owner/v1/brokerage" && request.url?.query == nil &&
                     request.httpBody == nil && request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
        precondition(listed.id == missingVenue.id && listed.quantity == "-2.125" && listed.averageCost == "113.123456789012")
        precondition(listed.researchCompany(in: ResearchCompany.initial)?.symbol == "GOOGL" && missingVenue.researchCompany(in: ResearchCompany.initial) == nil)
        precondition(listed.researchCompany(in: [.init(symbol:"GOOGL",name:"Wrong issuer",cik:"0000000001")]) == nil)
        precondition(listed.marketValue(at: 12) == Decimal(string: "-25.5"))
        precondition(missingVenue.quantity == "0.000000000001" && snapshot.accounts[1].cash == nil &&
                     snapshot.accounts[0].cash?.first?.amount == nil && snapshot.accounts[0].cash?.last?.amount == "-9.25")
        try give([first.merging(["positions":[], "cash":[]]) { _, next in next }, second.merging(["positions":NSNull()]) { _, next in next }])
        let incomplete = try await api.brokeragePortfolio()
        precondition(incomplete?.accounts[0].positions?.isEmpty == true && incomplete?.accounts[0].cash?.isEmpty == true &&
                     incomplete?.accounts[1].positions == nil)
        for status in ["available","not_configured","unavailable"] {
            try give([], status: status)
            let empty = try await api.brokeragePortfolio()
            precondition(empty?.status.rawValue == status && empty?.accounts.isEmpty == true)
        }
        try give([first, first])
        do { _ = try await api.brokeragePortfolio(); preconditionFailure("Duplicate account accepted") } catch OwnerResearchError.invalidResponse {}
        for code in [404, 405, 501] {
            OwnerOfflineHTTP.status = code
            let unsupported = try await api.brokeragePortfolio(); precondition(unsupported == nil)
        }
        OwnerOfflineHTTP.status = 200
    }

    private static func checkBrokerageHistory(_ api: OwnerResearchAPIClient, clock: Date, token: String) async throws {
        let account = String(repeating: "a", count: 64)
        let stamp = ISO8601DateFormatter().string(from: clock)
        let earlier = String(ISO8601DateFormatter().string(from: clock.addingTimeInterval(-3 * 86_400)).prefix(10))
        let later = String(stamp.prefix(10))
        let points = [["date": earlier, "value": "-9.25"], ["date": later, "value": "10.12345"]]
        let body: [String: Any] = ["schema_version": "brokerage-value-history-v1", "account_id": account,
                                  "status": "available", "source": "SnapTrade", "retrieved_at": stamp,
                                  "currency": "CAD", "points": points]
        OwnerOfflineHTTP.status = 200
        OwnerOfflineHTTP.data = try JSONSerialization.data(withJSONObject: body)
        guard let result = try await api.brokerageHistory(account: account), let request = OwnerOfflineHTTP.captured.last else { preconditionFailure() }
        precondition(result.points.first?.amount == Decimal(string: "-9.25") && result.currency == "CAD" && result.points.last?.date == later,
                     "History retains exact signed CAD values and provider dates")
        precondition(request.httpMethod == "GET" && request.url?.path == "/owner/v1/brokerage-history"
                     && request.url?.query == "account=" + account && request.httpBody == nil
                     && request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token, "History requests one opaque account only")
        for broken: [String: Any] in [["account_id": String(repeating: "b", count: 64)],
                                      ["points": Array(points.reversed())], ["currency": "cad"],
                                      ["points": [["date": later, "value": "NaN"]]]] {
            OwnerOfflineHTTP.data = try JSONSerialization.data(withJSONObject: body.merging(broken) { _, new in new })
            do { _ = try await api.brokerageHistory(account: account); preconditionFailure("Invalid history accepted") }
            catch OwnerResearchError.invalidResponse { }
        }
        OwnerOfflineHTTP.status = 404
        let unsupported = try await api.brokerageHistory(account: account)
        precondition(unsupported == nil, "Old owner service has no value-history capability")
        OwnerOfflineHTTP.status = 200
    }

    private static func checkQuoteBatch(_ api: OwnerResearchAPIClient, clock: Date, token: String) async throws {
        let iso = ISO8601DateFormatter()
        let prices: [[String:Any]] = [
            ["ticker":"AAPL", "currency":"USD", "range":"1D", "status":"available", "feed":"Authored IEX",
             "as_of":iso.string(from:clock), "price":"20.50", "change":"-1.50", "change_percent":"-6.81", "points":[]],
            ["ticker":"NVDA", "currency":"USD", "range":"1D", "status":"available", "feed":"Authored IEX",
             "as_of":iso.string(from:clock.addingTimeInterval(-2 * 86400)), "price":"32.17", "change":"3.50", "change_percent":"12.21", "points":[]],
            ["ticker":"GOOG", "currency":"USD", "range":"1D", "status":"unavailable", "feed":"Authored IEX",
             "as_of":NSNull(), "price":NSNull(), "change_percent":NSNull(), "points":[]]
        ]
        func set(_ quotes: [[String:Any]]) throws {
            OwnerOfflineHTTP.data = try JSONSerialization.data(withJSONObject: ["schema_version":"market-quote-batch-v1", "quotes":quotes])
        }
        try set(prices)
        let tickers = ["AAPL", "NVDA", "GOOG"]
        let received = try await api.marketQuotes(symbols: tickers)
        precondition(received?.first?.changePercent?.value == Decimal(string:"-6.81"))
        precondition(WatchlistMarketRanking.movers(received ?? []).map(\.ticker) == ["AAPL"])
        let req = OwnerOfflineHTTP.captured.last!
        precondition(req.url?.path == "/owner/v1/quotes" && req.value(forHTTPHeaderField:"Authorization") == "Bearer "+token)
        precondition(URLComponents(url:req.url!,resolvingAgainstBaseURL:false)?.queryItems == [.init(name:"symbols",value:"AAPL,NVDA,GOOG")])
        try set(Array(prices.reversed()))
        do { _ = try await api.marketQuotes(symbols: tickers); preconditionFailure("Reordered quotes accepted") }
        catch OwnerResearchError.invalidResponse { }
    }

    private static func checkHeldListings(_ api: OwnerResearchAPIClient, clock: Date, token: String) async throws {
        let stamp = ISO8601DateFormatter().string(from: clock)
        let held = [HeldSECListing(symbol:"BRK.B", exchange:"NYSE"), HeldSECListing(symbol:"PLTR", exchange:"Nasdaq")]
        let listing = ["symbol":"BRK-B", "name":"Example company", "cik":"0000001234", "exchange":"NYSE"]
        let filing = ["form":"10-K", "accession":"0000001234-25-000002", "filed_at":"2025-02-21",
                      "document_url":"https://www.sec.gov/Archives/edgar/data/1234/000000123425000002/annual.htm"]
        let known: [String:Any] = ["requested_symbol":"BRK.B", "exchange":"NYSE", "status":"available", "listing":listing,
                                   "filings_retrieved_at":stamp, "filings":[filing]]
        let unavailable: [String:Any] = ["requested_symbol":"PLTR", "exchange":"Nasdaq", "status":"unavailable", "listing":NSNull(),
                                         "filings_retrieved_at":NSNull(), "filings":[]]
        func set(_ results: [[String:Any]]) throws {
            OwnerOfflineHTTP.data = try JSONSerialization.data(withJSONObject: ["schema_version":"sec-holdings-filings-v1", "results":results])
        }
        try set([known, unavailable])
        let loaded = try await api.heldSECFilings(held)
        precondition(loaded?.results.first?.listing?.symbol == "BRK-B" && loaded?.results.last?.filings.isEmpty == true)
        let req = OwnerOfflineHTTP.captured.last!
        let query = URLComponents(url:req.url!,resolvingAgainstBaseURL:false)?.queryItems
        precondition(req.url?.path == "/owner/v1/holdings-filings" && query?.map(\.value) == ["BRK.B@NYSE", "PLTR@Nasdaq"])
        precondition(req.value(forHTTPHeaderField:"Authorization") == "Bearer "+token)
        precondition(req.value(forHTTPHeaderField:"Kea-Listing-Notice-Kinds") == "2")
        precondition(req.value(forHTTPHeaderField: "Kea-Revenue-Concepts") == "2")
        for rows in [[unavailable, known], [known.merging(["listing":listing.merging(["cik":"0000001235"]) { _, x in x }]) { _, x in x }, unavailable]] {
            try set(rows)
            do { _ = try await api.heldSECFilings(held); preconditionFailure("Mismatched held listing receipt accepted") }
            catch OwnerResearchError.invalidResponse { }
        }
    }

    private static func checkAnalysts(_ api: OwnerResearchAPIClient, clock: Date, token: String) async throws {
        let company = ResearchCompany.initial.first { $0.symbol == "AAPL" }!
        let stamp = ISO8601DateFormatter().string(from: clock)
        let provider = ["name":"Financial Modeling Prep",
                        "estimates_reference":"https://site.financialmodelingprep.com/developer/docs/stable/financial-estimates",
                        "ratings_reference":"https://site.financialmodelingprep.com/developer/docs/stable/grades"]
        let range: [String:Any] = ["low":"-1.25", "average":"-1", "high":"1", "contributors":4]
        let future = ISO8601DateFormatter().string(from: clock.addingTimeInterval(3600 * 24 * 365)).prefix(10)
        let estimates: [[String:Any]] = [["period_end":String(future), "eps":range, "revenue":NSNull()]]
        let body: [String:Any] = ["schema_version":"analyst-snapshot-v1", "symbol":company.symbol, "cik":company.cik,
                                  "status":"available", "provider":provider, "estimates_retrieved_at":stamp, "ratings_retrieved_at":NSNull(),
                                  "annual_estimates":estimates, "rating_actions":[]]
        func set(_ fixture: [String:Any]) throws { OwnerOfflineHTTP.data = try JSONSerialization.data(withJSONObject: fixture) }
        try set(body)
        let result = try await api.analystSnapshot(for: company)
        precondition(result?.annualEstimates.first?.eps?.average == "-1" && result?.ratingsRetrievedAt == nil)
        let request = OwnerOfflineHTTP.captured.last!
        precondition(request.httpMethod == "GET" && request.url?.path == "/owner/v1/analyst" && request.url?.query == "symbol=AAPL")
        precondition(request.value(forHTTPHeaderField:"Authorization") == "Bearer "+token)
        for change in [["cik":"0000789019"], ["annual_estimates":estimates + estimates],
                       ["estimates_retrieved_at":NSNull()], ["provider":provider.merging(["ratings_reference":"https://unverified.invalid"]) { _, x in x }]] as [[String:Any]] {
            try set(body.merging(change) { _, x in x })
            do { _ = try await api.analystSnapshot(for: company); preconditionFailure("Malformatted analyst receipt accepted") }
            catch OwnerResearchError.invalidResponse { }
        }
        OwnerOfflineHTTP.status = 404
        let missing = try await api.analystSnapshot(for: company)
        precondition(missing == nil)
        OwnerOfflineHTTP.status = 200
    }

    private static func checkSECListings(_ api: OwnerResearchAPIClient, clock: Date, token: String) async throws {
        let stamp = ISO8601DateFormatter().string(from: clock)
        let identity = ["symbol":"TEST-B", "name":"Example SEC Issuer", "cik":"0000001234", "exchange":"NYSE"]
        let expected = SECListing(symbol:"TEST-B", name:"Example SEC Issuer", cik:"0000001234", exchange:"NYSE")
        let accession = "0000004444-25-000002"
        let base = "https://www.sec.gov/Archives/edgar/data/1234/000000444425000002/"
        let point = ["period_start":"2024-01-01","period_end":"2024-12-31","value":"90.125","form":"10-K",
                     "filed_at":"2025-02-21","accession":accession,"filing_url":base+accession+"-index.html"]
        let filing = ["form":"10-K","accession":accession,"filed_at":"2025-02-21","document_url":base+"annual.htm"]
        let metric: [String:Any] = ["id":"revenue","label":"Revenue","unit":"USD","accounting_basis":"US GAAP","points":[point]]
        let detail: [String:Any] = ["listing":identity,"schema_version":"sec-listing-detail-v1","filings_retrieved_at":stamp,
                                    "financials_retrieved_at":stamp,"annual_metrics":[metric],"filings":[filing]]
        func set(_ body: [String:Any]) throws { OwnerOfflineHTTP.data = try JSONSerialization.data(withJSONObject: body) }
        OwnerOfflineHTTP.status=200
        OwnerOfflineHTTP.mime="application/json"
        OwnerOfflineHTTP.responseURL=nil
        try set(["schema_version":"sec-listing-search-v1","status":"available","retrieved_at":stamp,"listings":[identity]])
        let matches = try await api.searchSECListings(query:"TEST.B")
        precondition(matches?.listings == [expected])
        let request = OwnerOfflineHTTP.captured.last!
        precondition(request.httpMethod == "GET" && request.url?.path == "/owner/v1/listings" && request.url?.query == "q=TEST.B")
        precondition(request.value(forHTTPHeaderField:"Authorization") == "Bearer "+token)
        try set(detail)
        let loaded = try await api.secListingDetail(expected)
        precondition(loaded?.filings[0].documentUrl == base+"annual.htm" && loaded?.annualMetrics[0].points[0].value == "90.125")
        precondition(OwnerOfflineHTTP.captured.last?.value(forHTTPHeaderField:"Kea-Listing-History") == "2" && loaded?.quarterlyLimit == 12)
        precondition(OwnerOfflineHTTP.captured.last?.value(forHTTPHeaderField:"Kea-Listing-Notice-Kinds") == "2")
        try set(detail.merging(["financials_depth":"extended"]) { _,new in new })
        let extended = try await api.secListingDetail(expected)
        precondition(extended?.annualLimit == 10 && extended?.quarterlyLimit == 40)
        let params = URLComponents(url:OwnerOfflineHTTP.captured.last!.url!,resolvingAgainstBaseURL:false)!.queryItems!
        precondition(params == [.init(name:"symbol",value:"TEST-B"),.init(name:"cik",value:"0000001234"),.init(name:"exchange",value:"NYSE")])
        for spec in [detail.merging(["listing":identity.merging(["exchange":"Nasdaq"]) { _,x in x }]) { _,x in x },
                     detail.merging(["filings_retrieved_at":NSNull()]) { _,x in x },
                     detail.merging(["annual_metrics":[metric.merging(["unit":"USD/shares"]) { _,x in x }]]) { _,x in x },
                     detail.merging(["filings":[filing.merging(["document_url":base+"../annual.htm"]) { _,x in x }]]) { _,x in x },
                     detail.merging(["annual_metrics":[metric.merging(["points":[point.merging(["filing_url":base.replacingOccurrences(of:"/1234/",with:"/1235/")+"annual.htm"]) { _,x in x }]]) { _,x in x }]]) { _,x in x }] {
            try set(spec)
            do { _ = try await api.secListingDetail(expected); preconditionFailure("Inconsistent SEC detail accepted") }
            catch OwnerResearchError.invalidResponse {}
        }
        try set(detail.merging(["annual_metrics":[],"filings":[],"financials_retrieved_at":NSNull()]) { _,x in x })
        let partial = try await api.secListingDetail(expected)
        precondition(partial?.financialsRetrievedAt == nil && partial?.filingsRetrievedAt != nil)
        OwnerOfflineHTTP.status=404
        let oldSearch = try await api.searchSECListings(query:"Test"); let oldDetail = try await api.secListingDetail(expected)
        precondition(oldSearch == nil && oldDetail == nil)
        OwnerOfflineHTTP.status=200
    }

}
