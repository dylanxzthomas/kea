//
//  ResearchAPI.swift
//  Kea
//
//  Client for the public research feed API (`v1/companies`, `v1/feed`; see docs/API-CONTRACT.md).
//  `ResearchAPI` validates the server address (HTTPS, or HTTP only on localhost), batches feed requests
//  in groups of up to 8 symbols (keeping share classes together), and caps responses at 5 MB.
//  `ResearchCompanyValidator` and `ResearchFeedValidator` check what comes back. Used by ResearchStore.
//  Design: docs/design/ios-app.md
//

import Foundation

/// User-facing errors for the public feed; each says that nothing was replaced or refreshed.
enum ResearchAPIError: LocalizedError, Equatable {
    case invalidServer, insecureServer, serverStatus(Int), invalidResponse, mismatchedMode, offline, timedOut

    var errorDescription: String? {
        switch self {
        case .invalidServer: "Enter a server address such as https://research.example.com."
        case .insecureServer: "Use an HTTPS server. Plain HTTP is supported only on localhost or 127.0.0.1 for local development."
        case .serverStatus(let status): "The research server returned an error (\(status)). Try again after checking your connection."
        case .invalidResponse: "The server returned research that could not be verified against the app's data format. No replacement content was loaded."
        case .mismatchedMode: "The server returned sample content for a connected-feed request. It has not been displayed as live research."
        case .offline: "You appear to be offline. Nothing was refreshed."
        case .timedOut: "The research server took too long to respond. Nothing was refreshed."
        }
    }
}

/// The account-free research API has no cookie or shared-credential purpose.
/// Keep HTTP response caching separate from the explicitly controlled JSON feed cache.
enum ResearchTransport {
    static let session = makeSession()

    static func makeSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return URLSession(configuration: configuration)
    }
}

/// One configured feed server. No credentials are sent; requests time out after 25 seconds.
struct ResearchAPI {
    let baseURL: URL
    private let session: URLSession

    init(address: String, session: URLSession = ResearchTransport.session) throws {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              let url = URL(string: trimmed),
              let host = url.host?.lowercased(), !host.isEmpty,
              !host.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              url.port.map({ (1...65535).contains($0) }) ?? true,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            throw ResearchAPIError.invalidServer
        }
        let isLoopback = ["localhost", "127.0.0.1"].contains(host)
        guard url.scheme?.lowercased() == "https" || (url.scheme?.lowercased() == "http" && isLoopback) else {
            throw ResearchAPIError.insecureServer
        }
        baseURL = url
        self.session = session
    }

    func companies() async throws -> [ResearchCompany] {
        let response: ResearchCompaniesResponse = try await get(path: "v1/companies")
        try ResearchCompanyValidator.validate(response.companies)
        return response.companies
    }

    func feed(symbols: [String], mode: FeedMode) async throws -> ResearchFeedResponse {
        let requested = Set(symbols)
        guard requested.count <= 100 else { throw ResearchAPIError.invalidResponse }
        if requested.count <= 8 { return try await feedBatch(symbols: requested.sorted(), mode: mode) }

        // Keep share classes in one request so the server can return one filing per issuer.
        let issuers = Dictionary(uniqueKeysWithValues: ResearchCompany.initial.map { ($0.symbol, $0.cik) })
        let groups = Dictionary(grouping: requested.sorted()) { issuers[$0] ?? $0 }
        var batches: [[String]] = [[]]
        for group in groups.values.sorted(by: { $0[0] < $1[0] }) {
            if batches[batches.count - 1].count + group.count > 8 { batches.append([]) }
            batches[batches.count - 1].append(contentsOf: group)
        }

        var items: [ResearchBrief] = []
        var warnings: [String] = []
        var seenWarnings = Set<String>()
        var newest: (text: String, date: Date)?
        for batch in batches {
            try Task.checkCancellation()
            let page = try await feedBatch(symbols: batch.sorted(), mode: mode)
            guard let generated = ResearchDate.parse(page.generatedAt) else { throw ResearchAPIError.invalidResponse }
            if newest.map({ generated > $0.date }) ?? true { newest = (page.generatedAt, generated) }
            items.append(contentsOf: page.items)
            warnings.append(contentsOf: page.warnings.filter { seenWarnings.insert($0).inserted })
        }
        guard let newest else { throw ResearchAPIError.invalidResponse }
        if mode == .live {
            items.sort { ($0.publishedAt, $0.id) > ($1.publishedAt, $1.id) }
        }
        let response = ResearchFeedResponse(mode: mode, generatedAt: newest.text, items: items, warnings: warnings)
        try ResearchFeedValidator.validate(response, requestedMode: mode, requestedSymbols: requested)
        return response
    }

    private func feedBatch(symbols: [String], mode: FeedMode) async throws -> ResearchFeedResponse {
        let response: ResearchFeedResponse = try await get(path: "v1/feed", query: [
            URLQueryItem(name: "symbols", value: symbols.joined(separator: ",")),
            URLQueryItem(name: "mode", value: mode.rawValue)
        ])
        try ResearchFeedValidator.validate(response, requestedMode: mode, requestedSymbols: Set(symbols))
        return response
    }

    private func get<T: Decodable>(path: String, query: [URLQueryItem] = []) async throws -> T {
        let url = baseURL.appendingPathComponent(path)
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw ResearchAPIError.invalidServer }
        if !query.isEmpty { components.queryItems = query }
        guard let requestURL = components.url else { throw ResearchAPIError.invalidServer }
        var request = URLRequest(url: requestURL, timeoutInterval: 25)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: throw ResearchAPIError.offline
            case .timedOut: throw ResearchAPIError.timedOut
            default: throw error
            }
        }
        guard let http = response as? HTTPURLResponse else { throw ResearchAPIError.invalidResponse }
        guard (200...299).contains(http.statusCode) else { throw ResearchAPIError.serverStatus(http.statusCode) }
        guard data.count <= 5_000_000 else { throw ResearchAPIError.invalidResponse }
        do { return try ResearchJSON.decoder.decode(T.self, from: data) }
        catch { throw ResearchAPIError.invalidResponse }
    }
}

/// A duplicate symbol is also a duplicate Identifiable ID in the native list.
/// Distinct share classes may legitimately have the same CIK.
enum ResearchCompanyValidator {
    static func validSymbol(_ symbol: String) -> Bool {
        symbol.range(of: #"\A[A-Z][A-Z0-9.\-]{0,14}\z"#, options: .regularExpression) != nil
    }

    static func validate(_ companies: [ResearchCompany]) throws {
        guard Set(companies.map(\.symbol)).count == companies.count,
              companies.allSatisfy({
                  validSymbol($0.symbol) && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  $0.cik.range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil
              }) else { throw ResearchAPIError.invalidResponse }
    }
}

/// v1 semantic checks shared by the network client and the native fixture check.
enum ResearchFeedValidator {
    static func validate(_ response: ResearchFeedResponse, requestedMode mode: FeedMode, requestedSymbols: Set<String>? = nil) throws {
        guard response.mode == mode else { throw ResearchAPIError.mismatchedMode }
        guard let generated = timestamp(response.generatedAt),
              response.warnings.allSatisfy(nonempty),
              response.items.allSatisfy({ $0.isDemo == (mode == .demo) && (requestedSymbols?.contains($0.symbol) ?? true) }),
              Set(response.items.map(\.id)).count == response.items.count,
              response.items.allSatisfy({ validBrief($0, generated: generated) }) else { throw ResearchAPIError.invalidResponse }
    }

    static func validBrief(_ brief: ResearchBrief) -> Bool {
        validBrief(brief, generated: nil)
    }

    private static func nonempty(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func validBrief(_ brief: ResearchBrief, generated: Date?) -> Bool {
        guard [brief.id, brief.companyName, brief.title, brief.summary].allSatisfy(nonempty),
              ResearchCompanyValidator.validSymbol(brief.symbol),
              ["metadata_only", "source_excerpt", "illustrative"].contains(brief.coverage),
              ["filing", "earnings", "company_update"].contains(brief.kind),
              (brief.coverage == "illustrative") == brief.isDemo,
              brief.coverage != "metadata_only" || (brief.bullCase.isEmpty && brief.bearCase.isEmpty && brief.analysis.isEmpty && brief.comparisons.isEmpty),
              brief.analysis.count <= 8, brief.analysis.allSatisfy({ $0.text.unicodeScalars.count <= 2_000 }),
              let retrieved = timestamp(brief.retrievedAt), generated.map({ retrieved <= $0 }) ?? true,
              publication(brief.publishedAt, noLaterThan: retrieved),
              brief.watchNext.allSatisfy(nonempty), !brief.sources.isEmpty else { return false }
        if let filing = brief.filingUrl, !safeHTTPS(filing, officialSEC: !brief.isDemo) { return false }
        let ids = Set(brief.sources.map(\.id))
        guard ids.count == brief.sources.count, ids.allSatisfy(nonempty) else { return false }
        let factsValid = brief.facts.allSatisfy { $0.type == "fact" }
        let interpretationsValid = (brief.bullCase + brief.bearCase + brief.analysis).allSatisfy { $0.type == "interpretation" }
        let claimsValid = (brief.facts + brief.bullCase + brief.bearCase + brief.analysis).allSatisfy {
            nonempty($0.text) && !$0.evidenceIds.isEmpty && Set($0.evidenceIds).count == $0.evidenceIds.count && $0.evidenceIds.allSatisfy(ids.contains)
        }
        let linksValid = brief.sources.allSatisfy {
            guard nonempty($0.title), nonempty($0.excerpt), safeHTTPS($0.url, officialSEC: false),
                  let sourceRetrieved = timestamp($0.retrievedAt),
                  generated.map({ sourceRetrieved <= $0 }) ?? true else { return false }
            return publication($0.publishedAt, noLaterThan: sourceRetrieved)
        }
        return factsValid && interpretationsValid && claimsValid && linksValid && validComparisons(brief)
    }

    private static func validComparisons(_ brief: ResearchBrief) -> Bool {
        guard brief.comparisons.count <= 3, Set(brief.comparisons.map { Data($0.id.utf8) }).count == brief.comparisons.count else { return false }
        if brief.comparisons.isEmpty { return true }
        // This bounded slice follows the server's curated issuer universe; a
        // matching-looking URL alone cannot attach another issuer to a ticker.
        guard let issuer = ResearchCompany.initial.first(where: { $0.symbol == brief.symbol })?.cik else { return false }
        let sources = Dictionary(uniqueKeysWithValues: brief.sources.map { ($0.id, $0) })
        var figures: [Data: Data] = [:]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        func matches(_ value: String, _ pattern: String) -> Bool {
            value.range(of: pattern, options: .regularExpression) != nil
        }
        func bounded(_ value: String) -> Bool { nonempty(value) && value.unicodeScalars.count <= 300 }
        func number(_ value: String, result: Bool = false) -> Decimal? {
            let pattern = result ? #"\A-?(?:0|[1-9][0-9]{0,13})\.[0-9]{2}\z"# : #"\A-?(?:0|[1-9][0-9]{0,13})(?:\.[0-9]{1,4})?\z"#
            guard matches(value, pattern), let parsed = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")),
                  !(value.hasPrefix("-") && parsed == 0) else { return nil }
            return parsed
        }
        func sourceIssuer(_ value: String) -> UInt64? {
            let pattern = #"\Ahttps://www\.sec\.gov/Archives/edgar/data/([1-9][0-9]{0,9})/[0-9]{18}/[A-Za-z0-9][A-Za-z0-9_.-]{0,199}\z"#
            guard !value.contains(".."), let expression = try? NSRegularExpression(pattern: pattern),
                  let found = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
                  let range = Range(found.range(at: 1), in: value) else { return nil }
            return UInt64(value[range])
        }
        func quotedValue(_ value: String, occursIn citations: [ResearchComparisonCitation]) -> Bool {
            guard let expected = number(value), let expression = try? NSRegularExpression(pattern: #"(?<!\w)(?:[$€£])?[-+]?\d[\d,]*(?:\.\d+)?(?:%|\b)"#) else { return false }
            return citations.contains { citation in
                expression.matches(in: citation.quote, range: NSRange(citation.quote.startIndex..., in: citation.quote)).contains { match in
                    guard let range = Range(match.range, in: citation.quote) else { return false }
                    var token = String(citation.quote[range]).replacingOccurrences(of: ",", with: "")
                    if token.first.map({ "$€£".contains($0) }) == true { token.removeFirst() }
                    if token.hasSuffix("%") { token.removeLast() }
                    // Python Decimal accepts Unicode decimal digits from the
                    // exact source token. Foundation Decimal expects ASCII;
                    // normalize the parsed token only, never the cited quote.
                    token = token.map { character in character.wholeNumberValue.map(String.init) ?? String(character) }.joined()
                    return Decimal(string: token, locale: Locale(identifier: "en_US_POSIX")) == expected
                }
            }
        }
        func validFigure(_ figure: ResearchComparisonFigure) -> Bool {
            guard [figure.id, figure.metric, figure.definition, figure.fiscalPeriod, figure.scope].allSatisfy(bounded),
                  figure.entity == issuer, UInt64(figure.entity).map({ $0 > 0 }) == true,
                  number(figure.value) != nil, ["1", "1000", "1000000", "1000000000"].contains(figure.scale),
                  ["currency", "count"].contains(figure.unit),
                  figure.unit == "currency" ? (figure.currency.map { matches($0, #"\A[A-Z]{3}\z"#) } ?? false) : figure.currency == nil,
                  ["GAAP", "non-GAAP", "IFRS", "not_applicable"].contains(figure.accountingBasis), figure.factKind == "actual",
                  let start = calendarDate(figure.periodStart), let end = calendarDate(figure.periodEnd), end >= start,
                  let duration = utcCalendar.dateComponents([.day], from: start, to: end).day,
                  (figure.periodType == "quarter" && (70...105).contains(duration)) || (figure.periodType == "year" && (350...380).contains(duration)),
                  (1...4).contains(figure.citations.count), Set(figure.citations).count == figure.citations.count else { return false }
            for citation in figure.citations {
                guard bounded(citation.evidenceId), nonempty(citation.quote), citation.quote.unicodeScalars.count <= 12_000,
                      let source = sources[citation.evidenceId], source.excerpt.range(of: citation.quote, options: .literal) != nil,
                      sourceIssuer(source.url) == UInt64(issuer),
                      let sourceDay = calendarDate(source.publishedAt) ?? timestamp(source.publishedAt).map({ utcCalendar.startOfDay(for: $0) }), end <= sourceDay else { return false }
            }
            guard quotedValue(figure.value, occursIn: figure.citations) else { return false }
            guard let content = try? encoder.encode(figure) else { return false }
            let identity = Data(figure.id.utf8)
            if let previous = figures[identity], previous != content { return false }
            figures[identity] = content
            return true
        }
        for comparison in brief.comparisons {
            let previous = comparison.previous, current = comparison.current
            guard bounded(comparison.id), comparison.kind == "relative_percent", comparison.comparisonBasis == "year_over_year",
                  comparison.resultUnit == "percent_change", comparison.formula == "(current - previous) / previous * 100", comparison.rounding == "half_even_2dp",
                  let supplied = number(comparison.result, result: true), !previous.id.utf8.elementsEqual(current.id.utf8),
                  validFigure(previous), validFigure(current),
                  let before = number(previous.value), before > 0, let after = number(current.value),
                  let pstart = calendarDate(previous.periodStart), let pend = calendarDate(previous.periodEnd),
                  let cstart = calendarDate(current.periodStart), let cend = calendarDate(current.periodEnd), cstart > pend,
                  let pdays = utcCalendar.dateComponents([.day], from: pstart, to: pend).day,
                  let cdays = utcCalendar.dateComponents([.day], from: cstart, to: cend).day,
                  abs(pdays - cdays) <= 7,
                  let yearDays = utcCalendar.dateComponents([.day], from: pend, to: cend).day, (350...380).contains(yearDays) else { return false }
            let pIdentity = [previous.entity, previous.metric, previous.definition, previous.unit, previous.currency ?? "", previous.scale, previous.periodType, previous.fiscalPeriod, previous.accountingBasis, previous.scope, previous.factKind]
            let cIdentity = [current.entity, current.metric, current.definition, current.unit, current.currency ?? "", current.scale, current.periodType, current.fiscalPeriod, current.accountingBasis, current.scope, current.factKind]
            guard zip(pIdentity, cIdentity).allSatisfy({ $0.utf8.elementsEqual($1.utf8) }) else { return false }
            // Bounded input precision leaves ample Decimal headroom. Never use
            // Double for figures, division, display results or saved values.
            var numerator = (after - before) * 100
            var denominator = before
            var quotient = Decimal()
            let calculation = NSDecimalDivide(&quotient, &numerator, &denominator, .plain)
            guard calculation == .noError || calculation == .lossOfPrecision else { return false }
            var rounded = Decimal()
            NSDecimalRound(&rounded, &quotient, 2, .bankers)
            guard rounded == supplied else { return false }
        }
        return true
    }

    private static func safeHTTPS(_ value: String, officialSEC: Bool) -> Bool {
        // Foundation may percent-escape raw spaces while parsing a URL. Check
        // the wire string first, and never allow embedded login credentials.
        guard value.hasPrefix("https://"),
              !value.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              let url = URL(string: value), url.scheme == "https", let host = url.host?.lowercased(), !host.isEmpty,
              !host.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              url.user == nil, url.password == nil,
              url.port.map({ (1...65535).contains($0) }) ?? true else { return false }
        if officialSEC {
            let authority = value.dropFirst("https://".count).prefix(while: { !"/?#".contains($0) })
            return !authority.contains("%") && ["sec.gov", "www.sec.gov", "data.sec.gov"].contains(host) && (url.port == nil || url.port == 443)
        }
        return true
    }

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private static func calendarDate(_ value: String) -> Date? {
        guard value.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#, options: .regularExpression) != nil else { return nil }
        let pieces = value.split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 3, pieces[0] >= 1,
              let date = utcCalendar.date(from: DateComponents(year: pieces[0], month: pieces[1], day: pieces[2])) else { return nil }
        let checked = utcCalendar.dateComponents([.year, .month, .day], from: date)
        guard checked.year == pieces[0], checked.month == pieces[1], checked.day == pieces[2] else { return nil }
        return date
    }

    private static func timestamp(_ value: String) -> Date? {
        guard value.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:Z|[+\-][0-9]{2}:[0-9]{2})\z"#, options: .regularExpression) != nil,
              let day = calendarDate(String(value.prefix(10))) else { return nil }
        let time = value.dropFirst(11).prefix(8).split(separator: ":").compactMap { Int($0) }
        guard time.count == 3, time[0] < 24, time[1] < 60, time[2] < 60 else { return nil }
        let suffix = value.dropFirst(19)
        let fraction = suffix.prefix(while: { $0 != "Z" && $0 != "+" && $0 != "-" })
        let seconds = fraction.isEmpty ? 0 : (Double("0" + String(fraction.prefix(17))) ?? 0)
        var offset = 0
        if !value.hasSuffix("Z") {
            let zone = value.suffix(6)
            let hours = Int(zone.dropFirst().prefix(2))!, minutes = Int(zone.suffix(2))!
            guard hours < 24, minutes < 60 else { return nil }
            offset = (hours * 3600 + minutes * 60) * (zone.first == "+" ? 1 : -1)
        }
        return day.addingTimeInterval(Double(time[0] * 3600 + time[1] * 60 + time[2] - offset) + seconds)
    }

    private static func publication(_ value: String, noLaterThan retrieved: Date) -> Bool {
        if let day = calendarDate(value) { return day <= utcCalendar.startOfDay(for: retrieved) }
        return timestamp(value).map({ $0 <= retrieved }) ?? false
    }
}
