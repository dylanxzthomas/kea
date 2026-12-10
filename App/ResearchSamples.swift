//
//  ResearchSamples.swift
//  Kea
//
//  Fictional sample briefs for Sample mode (`ResearchSamples`), placed under real tickers only to
//  demonstrate the reading flow, plus `ResearchNumber` formatting helpers. Everything is bundled in code.
//  Design: docs/design/ios-app.md
//

import Foundation

/// Original fictional learning material for Sample mode. Every brief is `is_demo = true`,
/// `coverage = illustrative`, and describes an *imaginary* company placed under a real
/// ticker only so the reading flow can be explored. Nothing here is a statement about the
/// listed company, and no real document is cited.
enum ResearchSamples {
    static let retrieved = "2026-11-18T12:00:00Z"

    static func feed(symbols: Set<String>, companies: [ResearchCompany] = ResearchCompany.initial) -> [ResearchBrief] {
        let known = companies.filter { symbols.contains($0.symbol) }
        return known.flatMap { briefs(for: $0) }
            .sorted { ($0.publishedAt, $0.id) > ($1.publishedAt, $1.id) }
    }

    static func briefs(for company: ResearchCompany) -> [ResearchBrief] {
        [marginBrief(company), capacityBrief(company), filingNoticeBrief(company)]
    }

    private static func fictionalURL(_ company: ResearchCompany, _ slug: String) -> String {
        "https://example.invalid/fictional/\(company.symbol.lowercased())/\(slug)"
    }

    private static func marginBrief(_ c: ResearchCompany) -> ResearchBrief {
        let release = ResearchEvidence(
            id: "E1", title: "Fictional quarterly release — invented text",
            url: fictionalURL(c, "release"), publishedAt: "2026-11-14", retrievedAt: retrieved,
            excerpt: "FICTIONAL: Revenue for the quarter was 112 (in millions of an imaginary currency), compared with 100 in the same quarter a year earlier. Operating income was 19, compared with 20."
        )
        let commentary = ResearchEvidence(
            id: "E2", title: "Fictional management commentary — invented text",
            url: fictionalURL(c, "commentary"), publishedAt: "2026-11-14", retrievedAt: retrieved,
            excerpt: "FICTIONAL: Management said higher component costs and an expanded sales team weighed on margins, and that it expects some of those costs to continue next quarter."
        )
        return ResearchBrief(
            id: "sample:\(c.symbol):margin-v1", symbol: c.symbol, companyName: c.name,
            title: "Revenue grew 12%. Operating margin fell three points.",
            publishedAt: "2026-11-14", retrievedAt: retrieved, kind: "earnings",
            summary: "Fictional scenario. An imaginary company grew quarterly revenue while keeping less of each sale as operating profit. The question is whether the extra costs are temporary.",
            facts: [
                .init(text: "Revenue was 112 versus 100 a year earlier — 12% growth (fictional figures).", evidenceIds: ["E1"], type: "fact"),
                .init(text: "Operating income was 19 versus 20, so operating margin moved from 20.0% to 17.0% (fictional figures).", evidenceIds: ["E1"], type: "fact"),
                .init(text: "Management attributed the margin change to component costs and a larger sales team (fictional statement).", evidenceIds: ["E2"], type: "fact")
            ],
            bullCase: [
                .init(text: "If the sales-team expansion is an up-front investment, revenue growth could continue while that cost stays flat — the margin dip would then be temporary. The sample does not establish this.", evidenceIds: ["E1", "E2"], type: "interpretation")
            ],
            bearCase: [
                .init(text: "Management expects some cost pressure to continue. If component costs are structural, growth may be less valuable than the revenue line suggests.", evidenceIds: ["E2"], type: "interpretation")
            ],
            watchNext: [
                "Does next quarter's commentary separate one-time costs from recurring ones?",
                "Is the sales-team expansion followed by faster revenue growth, or only higher expense?"
            ],
            sources: [release, commentary], coverage: "illustrative", isDemo: true
        )
    }

    private static func capacityBrief(_ c: ResearchCompany) -> ResearchBrief {
        let note = ResearchEvidence(
            id: "E1", title: "Fictional capital-plan note — invented text",
            url: fictionalURL(c, "capital-plan"), publishedAt: "2026-11-06", retrievedAt: retrieved,
            excerpt: "FICTIONAL: The imaginary company plans to raise capital spending next year to add capacity. It did not disclose expected returns or a timeline for the new capacity."
        )
        return ResearchBrief(
            id: "sample:\(c.symbol):capacity-v1", symbol: c.symbol, companyName: c.name,
            title: "A bigger capital plan, without a timeline",
            publishedAt: "2026-11-06", retrievedAt: retrieved, kind: "company_update",
            summary: "Fictional scenario. Spending will rise to add capacity, but the source gives no return or timing — so only the cautious reading is supported here.",
            facts: [
                .init(text: "The company plans higher capital spending next year to add capacity (fictional statement).", evidenceIds: ["E1"], type: "fact"),
                .init(text: "No expected return or completion timeline was disclosed (fictional).", evidenceIds: ["E1"], type: "fact")
            ],
            bullCase: [],
            bearCase: [
                .init(text: "Without a disclosed timeline, cash spent on capacity could precede any revenue benefit by an unknown period.", evidenceIds: ["E1"], type: "interpretation")
            ],
            watchNext: ["Look for a disclosed timeline or utilization target in the next update."],
            sources: [note], coverage: "illustrative", isDemo: true
        )
    }

    private static func filingNoticeBrief(_ c: ResearchCompany) -> ResearchBrief {
        let form = ResearchEvidence(
            id: "E1", title: "Fictional filing index entry",
            url: fictionalURL(c, "filing-index"), publishedAt: "2026-10-29", retrievedAt: retrieved,
            excerpt: "FICTIONAL: Form 8-K"
        )
        return ResearchBrief(
            id: "sample:\(c.symbol):notice-v1", symbol: c.symbol, companyName: c.name,
            title: "A filing appeared. Nothing in it has been read yet.",
            publishedAt: "2026-10-29", retrievedAt: retrieved, kind: "filing",
            summary: "Fictional scenario showing how a filing notice looks: the app knows a document exists, not what it says.",
            facts: [.init(text: "A fictional filing index lists a Form 8-K.", evidenceIds: ["E1"], type: "fact")],
            bullCase: [], bearCase: [],
            watchNext: ["Open the original document before drawing any conclusion."],
            sources: [form], coverage: "illustrative", isDemo: true
        )
    }
}

// MARK: - Planned company coverage (fictional demonstration)

/// Demonstrates where a sourced company overview and financial evidence will appear once the
/// planned `/v2/companies/{symbol}/overview` resource exists. Uses "Segment A/B" and an
/// imaginary currency so it cannot be mistaken for the listed company's business.
struct SampleCompanyProfile {
    struct Segment: Identifiable { var id: String { name }; var name: String; var description: String; var share: Decimal }
    struct Metric: Identifiable {
        var id: String
        var name: String
        var definition: String
        var unit: String
        var basis: String
        var current: Decimal
        var prior: Decimal
        var currentPeriod: String
        var priorPeriod: String
        var formula: String
        var inputs: [(label: String, value: String)]
        var isPercent: Bool

        /// Percentage change computed in code (never improvised in prose). nil if prior is zero.
        var change: Decimal? {
            guard prior != 0 else { return nil }
            return (current - prior) / prior * 100
        }
        var pointChange: Decimal { current - prior }
    }

    enum Comparison: String, CaseIterable, Identifiable {
        case quarter = "Quarter vs. year-ago quarter"
        case year = "Year vs. prior year"
        var id: String { rawValue }
    }

    var businessSummary: String
    var segments: [Segment]
    var questions: [String]

    static let shared = SampleCompanyProfile(
        businessSummary: "FICTIONAL. An imaginary company sells two product lines to business customers. In a connected release, this section will summarize the business from its annual report, with each statement linked to the passage it came from.",
        segments: [
            .init(name: "Segment A", description: "Fictional hardware line", share: 64),
            .init(name: "Segment B", description: "Fictional services line", share: 36)
        ],
        questions: [
            "Are the cost increases one-time or recurring?",
            "How much of growth depends on the newest product line?",
            "When will added capacity be in service?"
        ]
    )

    static func metrics(_ comparison: Comparison, symbol: String = "") -> [Metric] {
        switch comparison {
        case .quarter:
            let revenue: Decimal = 112, priorRevenue: Decimal = 100, opInc: Decimal = 19, priorOpInc: Decimal = 20
            return [
                Metric(id: "revenue", name: "Revenue", definition: "Total sales recognized in the period.", unit: "Millions, imaginary currency", basis: "Reported (fictional)", current: revenue, prior: priorRevenue, currentPeriod: "Q3 FY-X", priorPeriod: "Q3 FY-X−1", formula: "Change = (current − prior) ÷ prior", inputs: [("Current", "112"), ("Prior", "100")], isPercent: false),
                Metric(id: "operating-income", name: "Operating income", definition: "Revenue minus operating costs, before interest and taxes.", unit: "Millions, imaginary currency", basis: "Reported (fictional)", current: opInc, prior: priorOpInc, currentPeriod: "Q3 FY-X", priorPeriod: "Q3 FY-X−1", formula: "Change = (current − prior) ÷ prior", inputs: [("Current", "19"), ("Prior", "20")], isPercent: false),
                Metric(id: "operating-margin", name: "Operating margin", definition: "Operating income as a share of revenue.", unit: "Percent of revenue", basis: "Calculated in app from fictional inputs", current: opInc / revenue * 100, prior: priorOpInc / priorRevenue * 100, currentPeriod: "Q3 FY-X", priorPeriod: "Q3 FY-X−1", formula: "Margin = operating income ÷ revenue × 100", inputs: [("Operating income", "19 / 20"), ("Revenue", "112 / 100")], isPercent: true)
            ]
        case .year:
            // Authored annual examples give the sample screener a mix of growth and profitability.
            let examples: [String: (Decimal, Decimal, Decimal, Decimal)] = [
                "NVDA": (560, 400, 120, 81), "TSM": (345, 300, 68, 53),
                "GOOG": (425, 400, 60, 57), "ANT": (68, 50, -8, -11),
                "COST": (360, 375, 14, 17), "MSFT": (515, 450, 91, 87)
            ]
            let (revenue, priorRevenue, opInc, priorOpInc) = examples[symbol] ?? (418, 380, 79, 74)
            return [
                Metric(id: "revenue", name: "Revenue", definition: "Total sales recognized in the period.", unit: "Millions, imaginary currency", basis: "Reported (fictional)", current: revenue, prior: priorRevenue, currentPeriod: "FY-X", priorPeriod: "FY-X−1", formula: "Change = (current − prior) ÷ prior", inputs: [("Current", "\(revenue)"), ("Prior", "\(priorRevenue)")], isPercent: false),
                Metric(id: "operating-income", name: "Operating income", definition: "Revenue minus operating costs, before interest and taxes.", unit: "Millions, imaginary currency", basis: "Reported (fictional)", current: opInc, prior: priorOpInc, currentPeriod: "FY-X", priorPeriod: "FY-X−1", formula: "Change = (current − prior) ÷ prior", inputs: [("Current", "\(opInc)"), ("Prior", "\(priorOpInc)")], isPercent: false),
                Metric(id: "operating-margin", name: "Operating margin", definition: "Operating income as a share of revenue.", unit: "Percent of revenue", basis: "Calculated in app from fictional inputs", current: opInc / revenue * 100, prior: priorOpInc / priorRevenue * 100, currentPeriod: "FY-X", priorPeriod: "FY-X−1", formula: "Margin = operating income ÷ revenue × 100", inputs: [("Operating income", "\(opInc) / \(priorOpInc)"), ("Revenue", "\(revenue) / \(priorRevenue)")], isPercent: true)
            ]
        }
    }
}

/// Fixed-precision and signed number formatting for sample text.
enum ResearchNumber {
    static func format(_ value: Decimal, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }
    static func signed(_ value: Decimal, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).sign(strategy: .always()))
    }
}
