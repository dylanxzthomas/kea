import Foundation

// MARK: - API v1 wire models
// These mirror docs/API-CONTRACT.md and contracts/research-v1.schema.json exactly.
// Presentation helpers below are derived, never encoded back to the wire.

enum FeedMode: String, Codable, CaseIterable {
    case demo, live
    var label: String { self == .demo ? "Fictional samples" : "Connected research" }
}

struct ResearchCompany: Codable, Identifiable, Hashable {
    var symbol: String
    var name: String
    var cik: String
    var id: String { symbol }

    static let initial: [Self] = [
        .init(symbol: "NVDA", name: "NVIDIA", cik: "0001045810"),
        .init(symbol: "MSFT", name: "Microsoft", cik: "0000789019"),
        .init(symbol: "COST", name: "Costco", cik: "0000909832"),
        .init(symbol: "AAPL", name: "Apple", cik: "0000320193")
    ]

    /// Official SEC EDGAR filing index for this issuer. This is an original-document
    /// route, not evidence that the app has fetched or analyzed any filing.
    var edgarURL: URL? {
        URL(string: "https://www.sec.gov/cgi-bin/browse-edgar?action=getcompany&CIK=\(cik)&type=&dateb=&owner=include&count=40")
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

enum ResearchCoverage: String {
    case metadataOnly = "metadata_only"
    case sourceExcerpt = "source_excerpt"
    case illustrative
}

enum ResearchKind: String, CaseIterable {
    case filing, earnings, companyUpdate = "company_update"
}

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

    private enum CodingKeys: String, CodingKey {
        case id, symbol, companyName, title, publishedAt, retrievedAt, kind, summary
        case facts, bullCase, bearCase, watchNext, sources, coverage, isDemo, filingUrl, analysis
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
        case .companyUpdate: "building.2"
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

    /// Claims that cite a given evidence ID, in reading order.
    func claims(citing evidenceID: String) -> [(section: String, claim: ResearchClaim)] {
        let groups: [(String, [ResearchClaim])] = [("What the source says", facts), ("Our analysis", analysis), ("Constructive reading", bullCase), ("Cautious reading", bearCase)]
        return groups.flatMap { name, claims in claims.filter { $0.evidenceIds.contains(evidenceID) }.map { (name, $0) } }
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
