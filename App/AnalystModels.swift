//
//  AnalystModels.swift
//  Kea
//
//  Decoded analyst side reads: `AnalystTrace` (analyst-trace-v1, how one call was built),
//  `AnalystNewsScan` (multi-source news events for a company) and `AnalystLenses` (strategy lenses
//  that re-rank covered companies). Served by `owner/v1/analyst-trace`, `-news` and `-lenses`.
//  Design: docs/design/analyst.md
//

import Foundation

/// analyst-trace-v1: everything that went into one call, for the owner as developer.
/// Every field is optional; older runs carry less.
struct AnalystTrace: Decodable, Equatable {
    struct Step: Decodable, Equatable, Identifiable {
        let name: String
        let model: String?
        let seconds: Double?
        let costUsd: Double?
        let detail: String?
        var id: String { name + (model ?? "") }
    }
    struct Driver: Decodable, Equatable, Identifiable {
        let name: String
        let measure: String?
        let historyTest: String?
        let verdict: String?
        var id: String { name }
    }
    struct Role: Decodable, Equatable, Identifiable {
        let role: String
        let summary: String?
        let label: String?
        let impliedReturn: Double?
        let text: String?
        var id: String { role }
    }
    struct Run: Decodable, Equatable, Identifiable {
        let run: String
        let impliedReturn: Double?
        let conviction: String?
        let roles: [Role]?
        var id: String { run }
    }
    struct Case: Decodable, Equatable, Identifiable {
        let name: String
        let weight: Double?
        let earningsGrowth: Double?
        let returnOnNewInvestment: Double?
        let advantageYears: Double?
        let impliedReturn: Double?
        var id: String { name }
    }
    struct Check: Decodable, Equatable, Identifiable {
        let check: String
        let passed: Bool?
        var id: String { check }
    }
    struct Calculation: Decodable, Equatable {
        let cases: [Case]?
        let weightedImpliedReturn: Double?
        let requiredReturn: Double?
        let gap: Double?
        let rank: Int?
        let rankedAmong: Int?
        let label: String?
        let conviction: String?
        let convictionChecks: [Check]?
    }
    struct Dropped: Decodable, Equatable, Identifiable {
        let what: String
        let why: String?
        var id: String { what + (why ?? "") }
    }
    struct Checks: Decodable, Equatable {
        let quotesChecked: Int?
        let figuresChecked: Int?
        let citations: Int?
        let dropped: [Dropped]?
    }
    struct News: Decodable, Equatable {
        let searches: Int?
        let pagesRead: Int?
        let claims: Int?
        let events: Int?
        let corroborated: Int?
    }

    let ticker: String
    let company: String?
    let writtenOn: String?
    let costUsd: Double?
    let seconds: Double?
    let steps: [Step]?
    let drivers: [Driver]?
    let runs: [Run]?
    let calculation: Calculation?
    let checks: Checks?
    let news: News?
}

/// analyst-news-v1: one company's news scan. Code fans out many searches, reads the pages,
/// keeps only quotes found word for word, groups claims into events and counts how many
/// independent publishers report each one.
struct AnalystNewsScan: Decodable, Equatable {
    struct Claim: Decodable, Equatable, Identifiable {
        let text: String
        let quote: String?
        let url: String?
        let publisher: String?
        var id: String { (url ?? "") + text }
    }
    struct Event: Decodable, Equatable, Identifiable {
        let headline: String
        let date: String?
        let publishers: [String]?
        let corroborated: Bool?
        let claims: [Claim]?
        var id: String { headline + (date ?? "") }
        var publisherCount: Int { publishers?.count ?? 0 }
    }
    let ticker: String
    let status: String?
    let scannedAt: String?
    let costUsd: Double?
    let searches: Int?
    let pagesRead: Int?
    let events: [Event]?
    let error: String?
    var isRunning: Bool { status == "running" }
}


/// analyst-lenses-v1: fixed, published rule sets that re-rank the covered companies by a style.
struct AnalystLenses: Decodable, Equatable {
    struct Call: Decodable, Equatable {
        let label: String?
        let impliedAnnualReturn: Double?
        let requiredReturn: Double?
    }
    struct Company: Decodable, Equatable, Identifiable {
        let ticker: String
        let company: String?
        let cik: String?
        let passes: Bool
        let reason: String?
        let figures: [String: Double]?
        let call: Call?
        var id: String { ticker }
    }
    struct Lens: Decodable, Equatable, Identifiable {
        let key: String
        let title: String
        let rule: String?
        let companies: [Company]?
        var id: String { key }
        var passing: [Company] { (companies ?? []).filter(\.passes) }
        var nearMisses: [Company] { (companies ?? []).filter { !$0.passes } }
    }
    let generatedAt: String?
    let lenses: [Lens]
}
