//
//  ResearchModels.swift
//  Kea
//
//  Wire models for the public research feed API v1 (`ResearchCompany`, `ResearchBrief`, claims,
//  evidence, comparisons, feed and company responses), the shared snake_case `ResearchJSON.decoder`, and
//  `ResearchDate` parsing/display helpers. Mirrors docs/API-CONTRACT.md and
//  contracts/research-v1.schema.json. Used across the app, including by owner-server code.
//  Design: docs/design/ios-app.md
//

import Foundation

/// CSV field helpers for comparison export. Values starting with = + - @ get a leading quote so
/// spreadsheets do not treat them as formulas.
enum ComparisonCSVValue {
    static func field(_ value: String) -> String {
        let first = value.trimmingCharacters(in: .whitespacesAndNewlines).first
        let safe = first.map { "=+-@".contains($0) } == true ? "'" + value : value
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func number(_ amount: Decimal?) -> String {
        amount.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
    }
}

// MARK: - API v1 wire models
// These mirror docs/API-CONTRACT.md and contracts/research-v1.schema.json exactly.
// Presentation helpers below are derived, never encoded back to the wire.

/// Which feed the reader chose: fictional samples (`demo`) or a connected server (`live`).
enum FeedMode: String, Codable, CaseIterable {
    case demo, live
    var label: String { self == .demo ? "Fictional samples" : "Connected research" }
}

/// A company in the directory: ticker, name and SEC CIK. `initial` is the bundled default directory.
struct ResearchCompany: Codable, Identifiable, Hashable {
    var symbol: String
    var name: String
    var cik: String
    var id: String { symbol }

    static let initial: [Self] = [
        .init(symbol: "NVDA", name: "NVIDIA", cik: "0001045810"),
        .init(symbol: "ANT", name: "Anthropic, PBC", cik: "0002130357"),
        .init(symbol: "TSM", name: "Taiwan Semiconductor Manufacturing Company Limited", cik: "0001046179"),
        .init(symbol: "GOOG", name: "Alphabet Class C", cik: "0001652044"),
        .init(symbol: "MSFT", name: "Microsoft", cik: "0000789019"),
        .init(symbol: "COST", name: "Costco", cik: "0000909832"),
        .init(symbol: "AAPL", name: "Apple", cik: "0000320193"),
        .init(symbol: "AMZN", name: "Amazon", cik: "0001018724"),
        .init(symbol: "GOOGL", name: "Alphabet", cik: "0001652044"),
        .init(symbol: "META", name: "Meta Platforms", cik: "0001326801"),
        .init(symbol: "TSLA", name: "Tesla", cik: "0001318605"),
        .init(symbol: "AMD", name: "Advanced Micro Devices", cik: "0000002488"),
        .init(symbol: "AVGO", name: "Broadcom", cik: "0001730168")
    ]

    func matchesDirectoryQuery(_ search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || [symbol, name, displayName].contains { $0.localizedCaseInsensitiveContains(query) }
    }

    /// A short, recognizable name for headings and pickers. The registered name stays in `name`
    /// (About, accessibility). Share classes stay distinct (Alphabet Class A and Class C).
    var displayName: String {
        switch (cik, symbol) {
        case ("0001046179", _): return "TSMC"
        case ("0001652044", "GOOGL"): return "Alphabet Class A"
        case ("0001652044", "GOOG"): return "Alphabet Class C"
        default: break
        }
        var short = name
        for suffix in [", PBC", ", Inc.", " Inc.", ", Inc", " Inc", " Corporation", " Corp.", " Limited", " Ltd."] where short.hasSuffix(suffix) {
            short = String(short.dropLast(suffix.count))
            break
        }
        return short.isEmpty ? name : short
    }

    /// Official SEC EDGAR filing index for this issuer. This is an original-document
    /// route, not evidence that the app has fetched or analyzed any filing.
    var edgarURL: URL? {
        URL(string: "https://www.sec.gov/cgi-bin/browse-edgar?action=getcompany&CIK=\(cik)&type=&dateb=&owner=include&count=40")
    }

    /// Verified publisher destinations for the first five companies, keyed by issuer so aliases
    /// open the same materials. Kea does not fetch or ingest documents through this link.
    var investorRelationsURL: URL? {
        let address: String
        switch cik {
        case "0001045810": address = "https://investor.nvidia.com/financial-info/quarterly-results/default.aspx"
        case "0002130357": address = "https://investor.anthropic.com/overview/default.aspx"
        case "0000320193": address = "https://investor.apple.com/investor-relations/default.aspx"
        case "0001046179": address = "https://investor.tsmc.com/english/financial-reports"
        case "0001652044": address = "https://abc.xyz/investor/"
        default: return nil
        }
        return URL(string: address)
    }
}

struct ResearchClaim: Codable, Hashable {
    var text: String
    var evidenceIds: [String]
    var type: String

    var isFact: Bool { type == "fact" }
}

struct ResearchEvidence: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var url: String
    var publishedAt: String
    var retrievedAt: String
    var excerpt: String

    var host: String? { URL(string: url)?.host?.lowercased() }

    /// Short owner label derived from the URL host; never inferred beyond it.
    var ownerLabel: String {
        guard let host else { return "Unknown source" }
        if host == "sec.gov" || host.hasSuffix(".sec.gov") { return "U.S. SEC · \(host)" }
        if host.hasSuffix(".invalid") || host == "example.com" { return "No real source" }
        return host
    }
}

// Selected comparisons retain exact decimal strings and source identities. They are
// calculated from reviewed figures, never reconstructed from AI prose or Double.
struct ResearchComparisonCitation: Codable, Hashable {
    var evidenceId: String
    var quote: String

    private enum CodingKeys: String, CodingKey { case evidenceId, quote }
    init(from decoder: Decoder) throws {
        try comparisonFields(decoder, ["evidenceId", "quote"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        evidenceId = try values.decode(String.self, forKey: .evidenceId)
        quote = try values.decode(String.self, forKey: .quote)
    }
}

struct ResearchComparisonFigure: Codable, Hashable {
    var id: String
    var entity: String
    var metric: String
    var definition: String
    var value: String
    var unit: String
    var currency: String?
    var scale: String
    var periodStart: String
    var periodEnd: String
    var periodType: String
    var fiscalPeriod: String
    var accountingBasis: String
    var scope: String
    var factKind: String
    var citations: [ResearchComparisonCitation]

    private enum CodingKeys: String, CodingKey {
        case id, entity, metric, definition, value, unit, currency, scale
        case periodStart, periodEnd, periodType, fiscalPeriod, accountingBasis, scope, factKind, citations
    }
    init(from decoder: Decoder) throws {
        try comparisonFields(decoder, ["id", "entity", "metric", "definition", "value", "unit", "currency", "scale", "periodStart", "periodEnd", "periodType", "fiscalPeriod", "accountingBasis", "scope", "factKind", "citations"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        entity = try values.decode(String.self, forKey: .entity)
        metric = try values.decode(String.self, forKey: .metric)
        definition = try values.decode(String.self, forKey: .definition)
        value = try values.decode(String.self, forKey: .value)
        unit = try values.decode(String.self, forKey: .unit)
        currency = try values.decodeIfPresent(String.self, forKey: .currency)
        scale = try values.decode(String.self, forKey: .scale)
        periodStart = try values.decode(String.self, forKey: .periodStart)
        periodEnd = try values.decode(String.self, forKey: .periodEnd)
        periodType = try values.decode(String.self, forKey: .periodType)
        fiscalPeriod = try values.decode(String.self, forKey: .fiscalPeriod)
        accountingBasis = try values.decode(String.self, forKey: .accountingBasis)
        scope = try values.decode(String.self, forKey: .scope)
        factKind = try values.decode(String.self, forKey: .factKind)
        citations = try values.decode([ResearchComparisonCitation].self, forKey: .citations)
    }

    // Synthesized Optional encoding omits nil. This field is required and must
    // remain explicit null for count figures in local saved/exported snapshots.
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id); try values.encode(entity, forKey: .entity)
        try values.encode(metric, forKey: .metric); try values.encode(definition, forKey: .definition)
        try values.encode(value, forKey: .value); try values.encode(unit, forKey: .unit)
        try values.encode(currency, forKey: .currency); try values.encode(scale, forKey: .scale)
        try values.encode(periodStart, forKey: .periodStart); try values.encode(periodEnd, forKey: .periodEnd)
        try values.encode(periodType, forKey: .periodType); try values.encode(fiscalPeriod, forKey: .fiscalPeriod)
        try values.encode(accountingBasis, forKey: .accountingBasis); try values.encode(scope, forKey: .scope)
        try values.encode(factKind, forKey: .factKind); try values.encode(citations, forKey: .citations)
    }

    var scaleLabel: String {
        let amount = ["1": "", "1000": "thousands", "1000000": "millions", "1000000000": "billions"][scale] ?? "× \(scale)"
        return [currency ?? "count", amount].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

struct ResearchComparison: Codable, Identifiable, Hashable {
    var id: String
    var kind: String
    var comparisonBasis: String
    var result: String
    var resultUnit: String
    var formula: String
    var rounding: String
    var previous: ResearchComparisonFigure
    var current: ResearchComparisonFigure

    private enum CodingKeys: String, CodingKey {
        case id, kind, comparisonBasis, result, resultUnit, formula, rounding, previous, current
    }
    init(from decoder: Decoder) throws {
        try comparisonFields(decoder, ["id", "kind", "comparisonBasis", "result", "resultUnit", "formula", "rounding", "previous", "current"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        kind = try values.decode(String.self, forKey: .kind)
        comparisonBasis = try values.decode(String.self, forKey: .comparisonBasis)
        result = try values.decode(String.self, forKey: .result)
        resultUnit = try values.decode(String.self, forKey: .resultUnit)
        formula = try values.decode(String.self, forKey: .formula)
        rounding = try values.decode(String.self, forKey: .rounding)
        previous = try values.decode(ResearchComparisonFigure.self, forKey: .previous)
        current = try values.decode(ResearchComparisonFigure.self, forKey: .current)
    }

    var evidenceIds: [String] {
        var seen = Set<String>()
        return (previous.citations + current.citations).map(\.evidenceId).filter { seen.insert($0).inserted }
    }
    var signedResult: String { result == "0.00" || result.hasPrefix("-") ? result : "+" + result }
    var explanation: String {
        "Calculated \(current.metric): \(signedResult)% year over year. \(previous.value) \(previous.scaleLabel), \(previous.periodStart)–\(previous.periodEnd), to \(current.value) \(current.scaleLabel), \(current.periodStart)–\(current.periodEnd). \(current.accountingBasis)."
    }
}

private struct ComparisonCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

private func comparisonFields(_ decoder: Decoder, _ names: Set<String>) throws {
    let container = try decoder.container(keyedBy: ComparisonCodingKey.self)
    guard Set(container.allKeys.map(\.stringValue)) == names else {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "A complete supported comparison object is required."))
    }
}

enum ResearchCoverage: String {
    case metadataOnly = "metadata_only"
    case sourceExcerpt = "source_excerpt"
    case illustrative
}

enum ResearchKind: String, CaseIterable {
    case filing, earnings, companyUpdate = "company_update"
}

/// One reviewed research brief from the feed, with its claims, evidence and optional comparison.
struct ResearchBrief: Codable, Identifiable, Hashable {
    var id: String
    var symbol: String
    var companyName: String
    var title: String
    var publishedAt: String
    var retrievedAt: String
    var kind: String
    var summary: String
    var facts: [ResearchClaim]
    var bullCase: [ResearchClaim]
    var bearCase: [ResearchClaim]
    var watchNext: [String]
    var sources: [ResearchEvidence]
    var coverage: String
    var isDemo: Bool
    /// Optional in v1 (schema: officialSECURL for live filings). Supplemental; it is not
    /// proof that the document was fetched.
    var filingUrl: String?
    /// Optional additive v1 field. Legacy payloads/snapshots retain an empty analysis;
    /// reviewed interpretations are never inferred from constructive/cautious groups.
    var analysis: [ResearchClaim] = []
    /// Optional additive v1 data; absent on legacy saved versions and metadata.
    var comparisons: [ResearchComparison] = []

    private enum CodingKeys: String, CodingKey {
        case id, symbol, companyName, title, publishedAt, retrievedAt, kind, summary
        case facts, bullCase, bearCase, watchNext, sources, coverage, isDemo, filingUrl, analysis, comparisons
    }

    var coverageValue: ResearchCoverage? { ResearchCoverage(rawValue: coverage) }
    var kindValue: ResearchKind { ResearchKind(rawValue: kind) ?? .companyUpdate }
    var isMetadataOnly: Bool { coverageValue == .metadataOnly }

    var kindLabel: String {
        switch kindValue {
        case .filing: isMetadataOnly ? "Filing notice" : "Filing"
        case .earnings: "Earnings"
        case .companyUpdate: "Company update"
        }
    }

    var kindSymbol: String {
        switch kindValue {
        case .filing: "doc.text"
        case .earnings: "chart.bar.doc.horizontal"
        case .companyUpdate: "doc.text"
        }
    }

    var coverageLabel: String {
        switch coverageValue {
        case .metadataOnly: "Filing metadata only"
        case .sourceExcerpt: "Source excerpts"
        case .illustrative, .none: "Fictional sample"
        }
    }

    var coverageSymbol: String {
        switch coverageValue {
        case .metadataOnly: "tag"
        case .sourceExcerpt: "text.quote"
        case .illustrative, .none: "flask"
        }
    }

    var coverageExplanation: String {
        switch coverageValue {
        case .metadataOnly: "This identifies a filing and its publication details. The document itself has not been analyzed, so this is not an assessment of company performance."
        case .sourceExcerpt: "This brief covers the cited excerpts only — not the full filing or everything known about the company. Interpretations may be incomplete."
        case .illustrative, .none: "An original fictional scenario that demonstrates the reading experience. It is not a report about this company's actual performance, and no real document is cited."
        }
    }

    var filingURL: URL? {
        guard let filingUrl, let url = URL(string: filingUrl), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    func evidence(_ id: String) -> ResearchEvidence? { sources.first { $0.id == id } }

    /// Labels are local to this immutable brief, like references in a paper.
    /// Durable content-bound IDs remain untouched in citations and snapshots.
    var evidenceLabels: [String: String] {
        Dictionary(sources.enumerated().map { ($0.element.id, "E\($0.offset + 1)") }, uniquingKeysWith: { first, _ in first })
    }

    func evidenceLabel(_ id: String) -> String { evidenceLabels[id] ?? "Source" }

    /// Claims that cite a given evidence ID, in reading order.
    func claims(citing evidenceID: String) -> [(section: String, claim: ResearchClaim, comparisonID: String?)] {
        let groups: [(String, [ResearchClaim])] = [("What the source says", facts), ("Our analysis", analysis), ("Constructive reading", bullCase), ("Cautious reading", bearCase)]
        let citedClaims = groups.flatMap { name, claims in claims.filter { $0.evidenceIds.contains(evidenceID) }.map { (name, $0, nil as String?) } }
        let citedCalculations = comparisons.filter { $0.evidenceIds.contains(evidenceID) }.map {
            ("Financial comparison · Calculated", ResearchClaim(text: $0.explanation, evidenceIds: $0.evidenceIds, type: "calculation"), Optional($0.id))
        }
        return citedClaims + citedCalculations
    }
}

extension ResearchBrief {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        symbol = try values.decode(String.self, forKey: .symbol)
        companyName = try values.decode(String.self, forKey: .companyName)
        title = try values.decode(String.self, forKey: .title)
        publishedAt = try values.decode(String.self, forKey: .publishedAt)
        retrievedAt = try values.decode(String.self, forKey: .retrievedAt)
        kind = try values.decode(String.self, forKey: .kind)
        summary = try values.decode(String.self, forKey: .summary)
        facts = try values.decode([ResearchClaim].self, forKey: .facts)
        bullCase = try values.decode([ResearchClaim].self, forKey: .bullCase)
        bearCase = try values.decode([ResearchClaim].self, forKey: .bearCase)
        watchNext = try values.decode([String].self, forKey: .watchNext)
        sources = try values.decode([ResearchEvidence].self, forKey: .sources)
        coverage = try values.decode(String.self, forKey: .coverage)
        isDemo = try values.decode(Bool.self, forKey: .isDemo)
        filingUrl = try values.decodeIfPresent(String.self, forKey: .filingUrl)
        // Absence is legacy; explicit null or an incompatible shape is invalid.
        analysis = values.contains(.analysis) ? try values.decode([ResearchClaim].self, forKey: .analysis) : []
        comparisons = values.contains(.comparisons) ? try values.decode([ResearchComparison].self, forKey: .comparisons) : []
    }
}

struct ResearchFeedResponse: Codable {
    var mode: FeedMode
    var generatedAt: String
    var items: [ResearchBrief]
    var warnings: [String]
}

struct ResearchCompaniesResponse: Codable { var companies: [ResearchCompany] }

/// Contract fixtures in contracts/fixtures are wrapped: `{fixture_description, payload}`.
/// The wrapper is never a feed response itself; callers must unwrap and keep the
/// description attached so synthetic content stays labeled.
struct ResearchFixtureEnvelope: Codable {
    var fixtureDescription: String
    var payload: ResearchFeedResponse
}

/// The decoder used for every server response in the app (snake_case keys to camelCase).
enum ResearchJSON {
    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}

// MARK: - Dates

enum ResearchDate {
    static func parse(_ string: String) -> Date? {
        let full = ISO8601DateFormatter()
        if let date = full.date(from: string) { return date }
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = full.date(from: string) { return date }
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        // A date-only publication value is a calendar day; parsing it as UTC midnight would
        // display the previous day west of Greenwich.
        day.timeZone = .current
        return day.date(from: String(string.prefix(10)))
    }

    static func display(_ string: String) -> String {
        guard let date = parse(string) else { return string }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    static func displayWithTime(_ string: String) -> String {
        guard let date = parse(string) else { return string }
        // Date-only values have no meaningful time.
        if string.count <= 10 { return date.formatted(date: .abbreviated, time: .omitted) }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    /// Keep calendar-only source dates as dates; actual instants carry their display zone.
    static func displayWithTimeZone(_ string: String, timeZone: TimeZone = .current,
                                    locale: Locale = .current) -> String {
        guard string.count > 10 else { return display(string) }
        guard let date = parse(string) else { return string }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let zone = timeZone.abbreviation(for: date) ?? timeZone.identifier
        return "\(formatter.string(from: date)) \(zone)"
    }

    /// "Today", "Yesterday", "3 days ago", "Nov 1" — for scanning, always paired with an absolute date for VoiceOver.
    static func age(_ string: String, now: Date = .now) -> String {
        guard let date = parse(string) else { return string }
        return age(date, now: now)
    }

    static func age(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<0: return date.formatted(date: .abbreviated, time: .omitted)
        case 0: return "Today"
        case 1: return "Yesterday"
        case 2..<14: return "\(days) days ago"
        default:
            if calendar.isDate(date, equalTo: now, toGranularity: .year) {
                return date.formatted(.dateTime.month(.abbreviated).day())
            }
            return date.formatted(date: .abbreviated, time: .omitted)
        }
    }
}
