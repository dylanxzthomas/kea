import Foundation

enum FeedMode: String, Codable, CaseIterable {
    case demo, live
    var label: String { self == .demo ? "Sample research" : "Connected feed" }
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
}

struct ResearchClaim: Codable, Hashable {
    var text: String
    var evidenceIds: [String]
    var type: String
}

struct ResearchEvidence: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var url: String
    var publishedAt: String
    var retrievedAt: String
    var excerpt: String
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

    var kindLabel: String {
        switch kind {
        case "filing": "Filing"
        case "earnings": "Earnings"
        default: "Company update"
        }
    }

    var coverageLabel: String {
        switch coverage {
        case "metadata_only": "Filing metadata only"
        case "source_excerpt": "Based on source excerpts"
        default: "Fictional example"
        }
    }

    var coverageExplanation: String {
        switch coverage {
        case "metadata_only": "This update identifies a filing and its publication details. The underlying document has not been analyzed; this is not a company-performance assessment."
        case "source_excerpt": "This brief covers the cited excerpts, not the full filing or all available company information. Interpretations may be incomplete."
        default: "This is an original fictional scenario that demonstrates the reading experience. It is not a report about this company's actual performance."
        }
    }
}

struct ResearchFeedResponse: Codable {
    var mode: FeedMode
    var generatedAt: String
    var items: [ResearchBrief]
    var warnings: [String]
}

struct ResearchCompaniesResponse: Codable { var companies: [ResearchCompany] }

enum ResearchDate {
    static func display(_ string: String) -> String {
        let parser = ISO8601DateFormatter()
        if let date = parser.date(from: string) {
            return date.formatted(date: .abbreviated, time: .omitted)
        }
        parser.formatOptions = [.withFullDate]
        if let date = parser.date(from: String(string.prefix(10))) {
            return date.formatted(date: .abbreviated, time: .omitted)
        }
        return string
    }
}

enum ResearchSamples {
    static func feed(symbols: Set<String>) -> [ResearchBrief] {
        ResearchCompany.initial.filter { symbols.contains($0.symbol) }.map { company in
            let source = ResearchEvidence(
                id: "E1", title: "Fictional management note — sample content",
                url: "https://example.com/fictional-research",
                publishedAt: "2026-11-18", retrievedAt: "2026-11-18T12:00:00Z",
                excerpt: "Fictional illustration: Assume an issuer described stronger customer demand while warning that capacity spending could rise. No actual company statement or financial result is represented."
            )
            return ResearchBrief(
                id: "sample-\(company.symbol)-1", symbol: company.symbol, companyName: company.name,
                title: "Demand, investment, and the questions between them",
                publishedAt: source.publishedAt, retrievedAt: source.retrievedAt, kind: "company_update",
                summary: "An example of a short, sourced research brief: start with what was said, separate competing interpretations, then decide what you want to investigate.",
                facts: [.init(text: "The fictional source describes stronger demand and possible increases in capacity spending. These are sample inputs, not actual company disclosures.", evidenceIds: ["E1"], type: "fact")],
                bullCase: [.init(text: "Illustrative interpretation: if stronger demand persists, additional capacity could support future growth. The sample does not establish that it will.", evidenceIds: ["E1"], type: "interpretation")],
                bearCase: [.init(text: "Illustrative interpretation: higher spending could pressure cash flow before new capacity produces a return. No actual financial outcome is forecast.", evidenceIds: ["E1"], type: "interpretation")],
                watchNext: ["Compare actual demand disclosures with capacity commitments.", "Check the full source before drawing a conclusion."],
                sources: [source], coverage: "illustrative", isDemo: true
            )
        }
    }
}
